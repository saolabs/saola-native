//! `App.Native.*` trên desktop. Lời gọi nào cũng trả `{ ok, error, ... }`, không ném lỗi,
//! để script `.sao` xử lý giống nhau trên mọi nền tảng.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use serde_json::{Value, json};

use super::app::Ctx;
use super::js;
use super::ui;

impl Ctx {
    pub fn native(&self, name: &str, args: Vec<Value>) -> Result<Value, Value> {
        let args: Vec<String> = args.iter().map(js::text).collect();
        let id = self.app().id;
        Ok(reply(self.waiting(|| call(name, &args, &data_dir(id)))))
    }
}

fn reply(result: Result<Value, String>) -> Value {
    match result {
        Ok(extra) => {
            let mut out = json!({ "ok": true, "error": "" });
            if let (Some(out), Value::Object(extra)) = (out.as_object_mut(), extra) {
                out.extend(extra);
            }
            out
        }
        Err(error) => json!({ "ok": false, "error": error }),
    }
}

fn call(name: &str, args: &[String], dir: &Path) -> Result<Value, String> {
    let text = |i: usize| args.get(i).map(String::as_str).unwrap_or_default();
    let io = |e: std::io::Error| e.to_string();
    match name {
        "info" => Ok(json!({ "platform": platform(), "version": os_version(), "model": std::env::consts::ARCH })),
        "notify" => notify(text(0), text(1), text(2).parse().unwrap_or(0.0)),
        "writeFile" => {
            let path = file(dir, text(0))?;
            fs::create_dir_all(dir).map_err(io)?;
            fs::write(path, text(1)).map_err(io)?;
            Ok(Value::Null)
        }
        "readFile" => Ok(json!({ "text": fs::read_to_string(file(dir, text(0))?).map_err(io)? })),
        "deleteFile" => {
            fs::remove_file(file(dir, text(0))?).map_err(io)?;
            Ok(Value::Null)
        }
        "listFiles" => {
            fs::create_dir_all(dir).map_err(io)?;
            let mut files: Vec<(String, u64)> = fs::read_dir(dir)
                .map_err(io)?
                .flatten()
                .filter_map(|e| Some((e.file_name().into_string().ok()?, e.metadata().ok()?.len())))
                .collect();
            files.sort();
            let files: Vec<Value> = files.iter().map(|(name, size)| json!({ "name": name, "size": size, "audio": name.ends_with(".m4a") })).collect();
            Ok(json!({ "files": files }))
        }
        "copy" => ui::set_clipboard(text(0)).map(|()| Value::Null),
        "paste" => ui::clipboard().map(|text| json!({ "text": text })),
        "startRecording" | "stopRecording" | "playAudio" => Err("Ghi âm chưa hỗ trợ trên desktop.".into()),
        "vibrate" => Err("Máy này không rung được.".into()),
        "share" => Err("Chia sẻ chưa hỗ trợ trên desktop.".into()),
        _ => Err(format!("`{name}` chưa có trên nền tảng này.")),
    }
}

/// Qua `notify-send` (libnotify): hiện được cả khi app chưa cài tệp `.desktop`, khác với `GNotification`.
fn notify(title: &str, body: &str, seconds: f64) -> Result<Value, String> {
    let missing = || "Cần lệnh notify-send (gói libnotify) để hiện thông báo.".to_string();
    Command::new("notify-send").arg("--version").output().map_err(|_| missing())?;
    let (title, body) = (title.to_string(), body.to_string());
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs_f64(seconds.clamp(0.0, 86_400.0)));
        match Command::new("notify-send").arg("--").arg(title).arg(body).status() {
            Ok(status) if status.success() => {}
            other => eprintln!("saola: notify-send thất bại: {other:?}"),
        }
    });
    Ok(Value::Null)
}

fn platform() -> &'static str {
    match std::env::consts::OS {
        "linux" => "Linux",
        "macos" => "macOS",
        "windows" => "Windows",
        other => other,
    }
}

/// Số phiên bản bản phân phối Linux; hệ khác để trống.
fn os_version() -> String {
    fs::read_to_string("/etc/os-release")
        .ok()
        .and_then(|text| text.lines().find_map(|l| l.strip_prefix("VERSION_ID=").map(|v| v.trim_matches('"').to_string())))
        .unwrap_or_default()
}

fn data_dir(id: &str) -> PathBuf {
    let var = |name: &str| std::env::var_os(name).map(PathBuf::from).filter(|p| p.is_absolute());
    let base = if cfg!(windows) {
        var("APPDATA")
    } else if cfg!(target_os = "macos") {
        var("HOME").map(|h| h.join("Library/Application Support"))
    } else {
        var("XDG_DATA_HOME").or_else(|| var("HOME").map(|h| h.join(".local/share")))
    };
    base.unwrap_or_else(std::env::temp_dir).join(id).join("files")
}

/// Chỉ nhận tên tệp trơn: không cho đi ra ngoài thư mục của app.
fn file(dir: &Path, name: &str) -> Result<PathBuf, String> {
    if name.is_empty() || name == "." || name == ".." || name.contains(['/', '\\', ':']) {
        return Err("Tên tệp không hợp lệ.".into());
    }
    Ok(dir.join(name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn files_stay_in_the_app_folder() {
        let dir = std::env::temp_dir().join(format!("saola-native-test-{}", std::process::id()));
        let run = |name: &str, args: &[&str]| reply(call(name, &args.iter().map(|a| a.to_string()).collect::<Vec<_>>(), &dir));
        assert_eq!(run("writeFile", &["a.txt", "xin chào"])["ok"], json!(true));
        assert_eq!(run("readFile", &["a.txt"])["text"], json!("xin chào"));
        assert_eq!(run("listFiles", &[])["files"][0]["name"], json!("a.txt"));
        for bad in ["", "..", "../a.txt", "/etc/passwd", "a\\b"] {
            assert_eq!(run("writeFile", &[bad, "x"])["ok"], json!(false), "{bad}");
        }
        assert_eq!(run("deleteFile", &["a.txt"])["ok"], json!(true));
        assert_eq!(run("readFile", &["a.txt"])["ok"], json!(false));
        assert_eq!(run("bay", &[])["ok"], json!(false));
        let _ = fs::remove_dir_all(dir);
    }
}
