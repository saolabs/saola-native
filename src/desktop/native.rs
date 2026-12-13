//! `App.Native.*` trên desktop. Lời gọi nào cũng trả `{ ok, error, ... }`, không ném lỗi,
//! để script `.sao` xử lý giống nhau trên mọi nền tảng.

use std::collections::BTreeMap;
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};

use super::app::Ctx;
use super::js;
use super::powershell;
use super::ui;

/// Tiến trình đang giữ một việc dài (ghi âm, giữ sáng). Đóng stdin là chúng tự thoát, kể cả khi app chết
/// (riêng `arecord` không đọc stdin nên có trần thời lượng).
static HELD: Mutex<BTreeMap<&str, (Child, String)>> = Mutex::new(BTreeMap::new());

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
            let files: Vec<Value> = files
                .iter()
                .map(|(name, size)| {
                    let image = [".jpg", ".jpeg", ".png", ".gif", ".webp"].iter().any(|ext| name.to_lowercase().ends_with(ext));
                    json!({ "name": name, "size": size, "audio": name.ends_with(".m4a") || name.ends_with(".wav"), "image": image, "path": dir.join(name).to_string_lossy() })
                })
                .collect();
            Ok(json!({ "files": files }))
        }
        "copy" if cfg!(windows) => powershell::run(powershell::COPY, &[("SAOLA_TEXT", text(0))]).map(|_| Value::Null),
        "copy" => ui::set_clipboard(text(0)).map(|()| Value::Null),
        "paste" if cfg!(windows) => powershell::run(powershell::PASTE, &[]).map(|text| json!({ "text": text })),
        "paste" => ui::clipboard().map(|text| json!({ "text": text })),
        "pickImage" => import(dir, ui::pick_file(true)?),
        "pickFile" => import(dir, ui::pick_file(false)?),
        "openUrl" => open_url(text(0)),
        "speak" => speak(text(0)),
        "status" => status(),
        "startRecording" => start_recording(dir),
        "stopRecording" => stop_recording(),
        "playAudio" => play_audio(&file(dir, text(0))?),
        "keepAwake" => keep_awake(!matches!(text(0), "" | "false" | "0")),
        "capture" => capture(dir),
        "location" => location(),
        "authenticate" => authenticate(text(0)),
        "motion" => motion(Path::new("/sys/bus/iio/devices")),
        "pickContact" => Err("Danh bạ chưa hỗ trợ trên desktop.".into()),
        "torch" => Err("Máy này không có đèn pin.".into()),
        "vibrate" => Err("Máy này không rung được.".into()),
        "share" => Err("Desktop không có bảng chia sẻ.".into()),
        _ => Err(format!("`{name}` chưa có trên nền tảng này.")),
    }
}

fn stamp(prefix: &str, extension: &str) -> String {
    let seconds = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or_default();
    format!("{prefix}-{seconds}.{extension}")
}

/// Chạy `command` rồi giữ nó lại dưới tên `key`. `ready` = đợi script in một dòng báo đã bắt đầu.
fn hold(key: &'static str, mut command: Command, note: String, ready: bool) -> Result<(), String> {
    let missing = format!("Cần lệnh {}.", command.get_program().to_string_lossy());
    command.stdin(Stdio::piped()).stdout(if ready { Stdio::piped() } else { Stdio::null() });
    let mut child = command.spawn().map_err(|_| missing)?;
    if ready {
        let mut line = String::new();
        if let Some(out) = child.stdout.take() {
            let _ = BufReader::new(out).read_line(&mut line);
        }
        if !line.contains("ready") {
            let _ = child.kill();
            let _ = child.wait();
            return Err("Máy này không thực hiện được (thiếu thiết bị hoặc chưa được phép).".into());
        }
    } else {
        std::thread::sleep(Duration::from_millis(300));
    }
    if child.try_wait().map_err(|e| e.to_string())?.is_some() {
        return Err("Máy này không thực hiện được (thiếu thiết bị hoặc chưa được phép).".into());
    }
    HELD.lock().unwrap().insert(key, (child, note));
    Ok(())
}

/// Đóng stdin của tiến trình đang giữ rồi đợi nó xong. `interrupt` cho lệnh không đọc stdin.
fn release(key: &str, interrupt: bool) -> Option<String> {
    let (mut child, note) = HELD.lock().unwrap().remove(key)?;
    drop(child.stdin.take());
    if interrupt {
        // SIGINT để arecord ghi nốt phần đầu tệp WAV
        let _ = Command::new("kill").args(["-INT", &child.id().to_string()]).status();
    }
    let _ = child.wait();
    Some(note)
}

fn start_recording(dir: &Path) -> Result<Value, String> {
    if HELD.lock().unwrap().contains_key("record") {
        return Err("Đang ghi âm rồi.".into());
    }
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let name = stamp("ghi-am", "wav");
    let path = dir.join(&name);
    if cfg!(windows) {
        let path = path.to_string_lossy();
        hold("record", powershell::command(powershell::RECORD, &[("SAOLA_PATH", &path)]), name.clone(), true)?;
    } else if cfg!(target_os = "linux") {
        let mut command = Command::new("arecord");
        // ponytail: trần 1 giờ, để không ghi mãi nếu app tắt giữa chừng
        command.args(["-q", "-f", "cd", "-d", "3600"]).arg(&path);
        hold("record", command, name.clone(), false)?;
    } else {
        return Err("Ghi âm trên macOS cần bản SwiftUI.".into());
    }
    Ok(json!({ "name": name }))
}

fn stop_recording() -> Result<Value, String> {
    let name = release("record", cfg!(target_os = "linux")).ok_or("Chưa ghi âm.")?;
    Ok(json!({ "name": name }))
}

fn play_audio(path: &Path) -> Result<Value, String> {
    if !path.is_file() {
        return Err("Không có tệp này.".into());
    }
    // `aplay` và SoundPlayer chỉ hiểu WAV; đưa tệp nén vào `aplay` sẽ ra nhiễu rất to
    if !cfg!(target_os = "macos") && !path.extension().is_some_and(|e| e.eq_ignore_ascii_case("wav")) {
        return Err("Máy này chỉ phát được tệp WAV.".into());
    }
    let mut command = if cfg!(windows) {
        powershell::command(powershell::PLAY, &[("SAOLA_PATH", &path.to_string_lossy())])
    } else {
        let mut command = Command::new(if cfg!(target_os = "macos") { "afplay" } else { "aplay" });
        command.arg(path);
        command
    };
    let program = command.get_program().to_string_lossy().into_owned();
    let mut child = command.stdin(Stdio::null()).spawn().map_err(|_| format!("Cần lệnh {program} để phát âm thanh."))?;
    std::thread::spawn(move || child.wait());
    Ok(Value::Null)
}

fn keep_awake(on: bool) -> Result<Value, String> {
    release("awake", false);
    if !on {
        return Ok(Value::Null);
    }
    if cfg!(windows) {
        hold("awake", powershell::command(powershell::KEEP_AWAKE, &[]), String::new(), true)?;
    } else {
        // `cat` sống tới khi stdin đóng, giữ khoá của lệnh bọc ngoài đúng chừng ấy
        let (program, args): (&str, &[&str]) = if cfg!(target_os = "macos") {
            ("caffeinate", &["-d", "cat"])
        } else {
            ("systemd-inhibit", &["--what=idle", "--why=Ứng dụng giữ màn hình sáng", "cat"])
        };
        let mut command = Command::new(program);
        command.args(args);
        hold("awake", command, String::new(), false)?;
    }
    Ok(Value::Null)
}

fn capture(dir: &Path) -> Result<Value, String> {
    if !cfg!(target_os = "linux") {
        return Err("Chụp ảnh chưa hỗ trợ trên hệ này.".into());
    }
    if !Path::new("/dev/video0").exists() {
        return Err("Máy này không có camera.".into());
    }
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let name = stamp("anh", "jpg");
    let path = dir.join(&name);
    let status = Command::new("ffmpeg")
        .args(["-nostdin", "-loglevel", "error", "-f", "v4l2", "-i", "/dev/video0", "-frames:v", "1", "-y"])
        .arg(&path)
        .status()
        .map_err(|_| "Cần lệnh ffmpeg để chụp ảnh.".to_string())?;
    if !status.success() {
        return Err("Không chụp được ảnh.".into());
    }
    Ok(json!({ "name": name, "path": path.to_string_lossy() }))
}

fn location() -> Result<Value, String> {
    if !cfg!(windows) {
        return Err("Vị trí chưa hỗ trợ trên hệ này.".into());
    }
    let out = powershell::run(powershell::LOCATION, &[]).map_err(|_| "Chưa xác định được vị trí.".to_string())?;
    let values: Vec<f64> = out.split(';').filter_map(|v| v.trim().parse().ok()).collect();
    match values[..] {
        [latitude, longitude, accuracy] => Ok(json!({ "latitude": latitude, "longitude": longitude, "accuracy": accuracy })),
        _ => Err("Chưa xác định được vị trí.".into()),
    }
}

fn authenticate(reason: &str) -> Result<Value, String> {
    let verified = if cfg!(windows) {
        powershell::run(powershell::AUTHENTICATE, &[("SAOLA_TEXT", reason)])? == "Verified"
    } else if cfg!(target_os = "linux") {
        // ponytail: fprintd không có hộp thoại riêng, lý do đi bằng thông báo; cần hộp thoại thì dùng polkit
        let _ = notify(reason, "Đặt ngón tay lên cảm biến vân tay.", 0.0);
        Command::new("fprintd-verify").status().map_err(|_| "Cần lệnh fprintd-verify (gói fprintd).".to_string())?.success()
    } else {
        return Err("Xác thực trên macOS cần bản SwiftUI.".into());
    };
    if verified { Ok(Value::Null) } else { Err("Không xác thực được.".into()) }
}

/// Cảm biến gia tốc của Linux (IIO): `raw * scale` ra m/s².
fn motion(devices: &Path) -> Result<Value, String> {
    let number = |path: PathBuf| fs::read_to_string(path).ok()?.trim().parse::<f64>().ok();
    fs::read_dir(devices)
        .into_iter()
        .flatten()
        .flatten()
        .find_map(|entry| {
            let dir = entry.path();
            let scale = number(dir.join("in_accel_scale"))?;
            let axis = |a: &str| Some((number(dir.join(format!("in_accel_{a}_raw")))? * scale * 100.0).round() / 100.0);
            Some(json!({ "x": axis("x")?, "y": axis("y")?, "z": axis("z")? }))
        })
        .ok_or_else(|| "Máy này không có cảm biến gia tốc.".into())
}

/// Chép tệp người dùng chọn vào thư mục của app.
fn import(dir: &Path, source: PathBuf) -> Result<Value, String> {
    let name = source.file_name().and_then(|n| n.to_str()).ok_or("Tên tệp không hợp lệ.")?;
    let target = file(dir, name)?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    if source != target {
        fs::copy(&source, &target).map_err(|e| e.to_string())?;
    }
    Ok(json!({ "name": name, "path": target.to_string_lossy() }))
}

/// Chỉ các scheme vô hại: `xdg-open`/`open` mở được cả tệp và chương trình.
fn open_url(url: &str) -> Result<Value, String> {
    let lower = url.to_lowercase();
    if !["http://", "https://", "mailto:", "tel:"].iter().any(|scheme| lower.starts_with(scheme)) {
        return Err("Chỉ mở được liên kết http, https, mailto, tel.".into());
    }
    // Windows: không đi qua `cmd` vì `&` trong địa chỉ sẽ thành lệnh
    let (program, first): (&str, &[&str]) = if cfg!(windows) {
        ("rundll32", &["url.dll,FileProtocolHandler"])
    } else if cfg!(target_os = "macos") {
        ("open", &[])
    } else {
        ("xdg-open", &[])
    };
    let status = Command::new(program).args(first).arg(url).status().map_err(|_| format!("Cần lệnh {program} để mở liên kết."))?;
    if status.success() { Ok(Value::Null) } else { Err("Máy này không mở được liên kết đó.".into()) }
}

fn speak(text: &str) -> Result<Value, String> {
    let mut command = if cfg!(windows) {
        powershell::command(powershell::SPEAK, &[("SAOLA_TEXT", text)])
    } else {
        let mut command = Command::new(if cfg!(target_os = "macos") { "say" } else { "spd-say" });
        command.arg("--").arg(text);
        command
    };
    let program = command.get_program().to_string_lossy().into_owned();
    let mut child = command.stdin(Stdio::null()).spawn().map_err(|_| format!("Cần lệnh {program} để đọc chữ."))?;
    std::thread::spawn(move || child.wait());
    Ok(Value::Null)
}

/// `battery: -1` là máy không có pin.
fn status() -> Result<Value, String> {
    let (online, level, charging) = if cfg!(windows) {
        let out = powershell::run(powershell::STATUS, &[])?;
        let v: Vec<i64> = out.split(';').filter_map(|v| v.trim().parse().ok()).collect();
        let [level, charging, online] = v[..] else { return Err("Không đọc được trạng thái.".into()) };
        (online == 1, level, charging == 1)
    } else if cfg!(target_os = "macos") {
        let online = Command::new("route").args(["-n", "get", "default"]).output().is_ok_and(|o| o.status.success());
        let battery = Command::new("pmset").args(["-g", "batt"]).output().map_err(|e| e.to_string())?;
        let battery = String::from_utf8_lossy(&battery.stdout);
        (online, percent(&battery).unwrap_or(-1), battery.contains("'AC Power'") && battery.contains('%'))
    } else {
        let read = |path: PathBuf| fs::read_to_string(path).unwrap_or_default().trim().to_string();
        let entries = |dir: &str| fs::read_dir(dir).into_iter().flatten().flatten().map(|e| e.path()).collect::<Vec<_>>();
        let online = entries("/sys/class/net").into_iter().any(|p| !p.ends_with("lo") && read(p.join("operstate")) == "up");
        let battery = entries("/sys/class/power_supply").into_iter().find(|p| read(p.join("type")) == "Battery");
        let level = battery.as_ref().and_then(|p| read(p.join("capacity")).parse::<i64>().ok()).unwrap_or(-1);
        (online, level, battery.is_some_and(|p| matches!(read(p.join("status")).as_str(), "Charging" | "Full")))
    };
    Ok(json!({ "network": if online { "connected" } else { "none" }, "battery": level, "charging": charging }))
}

/// Số đứng ngay trước dấu `%` đầu tiên.
fn percent(text: &str) -> Option<i64> {
    let head = text.split_once('%')?.0;
    head[head.trim_end_matches(|c: char| c.is_ascii_digit()).len()..].parse().ok()
}

/// Linux qua `notify-send` (libnotify): hiện được cả khi app chưa cài tệp `.desktop`, khác với `GNotification`.
fn notify(title: &str, body: &str, seconds: f64) -> Result<Value, String> {
    let mut command = if cfg!(windows) {
        powershell::command(powershell::NOTIFY, &[("SAOLA_TITLE", title), ("SAOLA_BODY", body)])
    } else if cfg!(target_os = "macos") {
        let mut command = Command::new("osascript");
        // tiêu đề và nội dung là tham số của script, không ghép vào mã AppleScript
        command.args(["-e", "on run argv", "-e", "display notification (item 2 of argv) with title (item 1 of argv)", "-e", "end run", "--"]);
        command.args([title, body]);
        command
    } else {
        Command::new("notify-send")
            .arg("--version")
            .output()
            .map_err(|_| "Cần lệnh notify-send (gói libnotify) để hiện thông báo.".to_string())?;
        let mut command = Command::new("notify-send");
        command.args(["--", title, body]);
        command
    };
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs_f64(seconds.clamp(0.0, 86_400.0)));
        match command.stdin(Stdio::null()).status() {
            Ok(status) if status.success() => {}
            other => eprintln!("saola: gửi thông báo thất bại: {other:?}"),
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
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "/bin/sh", ""] {
            assert_eq!(run("openUrl", &[bad])["ok"], json!(false), "{bad}");
        }
        for call in ["stopRecording", "playAudio"] {
            assert_eq!(run(call, &["khong-co.wav"])["ok"], json!(false), "{call}");
        }
        assert_eq!(run("deleteFile", &["a.txt"])["ok"], json!(true));
        assert_eq!(run("readFile", &["a.txt"])["ok"], json!(false));
        assert_eq!(run("bay", &[])["ok"], json!(false));
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn reads_the_battery_and_the_sensor() {
        assert_eq!(percent("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t87%; charging;"), Some(87));
        assert_eq!(percent("Now drawing from 'AC Power'"), None);
        let root = std::env::temp_dir().join(format!("saola-iio-{}", std::process::id()));
        let device = root.join("iio:device0");
        fs::create_dir_all(&device).unwrap();
        for (name, value) in [("in_accel_scale", "0.01"), ("in_accel_x_raw", "0"), ("in_accel_y_raw", "-5"), ("in_accel_z_raw", "981")] {
            fs::write(device.join(name), value).unwrap();
        }
        assert_eq!(motion(&root).unwrap(), json!({ "x": 0.0, "y": -0.05, "z": 9.81 }));
        fs::remove_dir_all(&root).unwrap();
        assert!(motion(&root).is_err());
    }

    /// Chạy lệnh thật của hệ đang test; nơi thiếu công cụ thì chỉ cần trả lỗi có câu chữ.
    #[test]
    fn device_calls_answer_on_this_machine() {
        let status = reply(status());
        assert_eq!(status["ok"], json!(true), "{status}");
        for result in [reply(keep_awake(true)), reply(keep_awake(false))] {
            println!("keepAwake: {result}");
            assert!(result["ok"] == json!(true) || result["error"] != json!(""));
        }
        println!("status: {status}");
    }
}
