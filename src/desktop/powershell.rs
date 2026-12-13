//! Phần Windows của `App.Native`, qua PowerShell có sẵn trong hệ (không thêm thư viện).
//! Dữ liệu từ script đi bằng biến môi trường, không ghép vào câu lệnh.

use std::process::{Command, Stdio};

/// Chọn một tệp; in ra đường dẫn, hoặc không in gì khi người dùng hủy.
#[cfg_attr(not(windows), allow(dead_code))] // chỉ winui.rs dùng
pub(super) const PICK: &str = "
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = $env:SAOLA_FILTER
if ($dialog.ShowDialog() -eq 'OK') { $dialog.FileName }
";

pub(super) const COPY: &str = "Set-Clipboard -Value $env:SAOLA_TEXT";

pub(super) const PASTE: &str = "Get-Clipboard -Raw";

pub(super) const NOTIFY: &str = "
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Information
$icon.Visible = $true
$body = if ($env:SAOLA_BODY) { $env:SAOLA_BODY } else { ' ' }
$icon.ShowBalloonTip(5000, $env:SAOLA_TITLE, $body, 'Info')
Start-Sleep -Seconds 6
$icon.Dispose()
";

pub(super) const SPEAK: &str = "
Add-Type -AssemblyName System.Speech
(New-Object System.Speech.Synthesis.SpeechSynthesizer).Speak($env:SAOLA_TEXT)
";

pub(super) const PLAY: &str = "(New-Object System.Media.SoundPlayer $env:SAOLA_PATH).PlaySync()";

/// `pin;đang_sạc;có_mạng`
pub(super) const STATUS: &str = "
$battery = Get-CimInstance Win32_Battery | Select-Object -First 1
$level = if ($battery) { $battery.EstimatedChargeRemaining } else { -1 }
$charging = if ($battery -and $battery.BatteryStatus -ne 1) { 1 } else { 0 }
$online = if ([System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) { 1 } else { 0 }
'{0};{1};{2}' -f $level, $charging, $online
";

/// `vĩ_độ;kinh_độ;sai_số`
pub(super) const LOCATION: &str = "
Add-Type -AssemblyName System.Device
$watcher = New-Object System.Device.Location.GeoCoordinateWatcher
$watcher.Start()
for ($i = 0; $i -lt 150 -and $watcher.Status -ne 'Ready' -and $watcher.Permission -ne 'Denied'; $i++) { Start-Sleep -Milliseconds 100 }
$spot = $watcher.Position.Location
if ($spot.IsUnknown) { exit 2 }
$culture = [System.Globalization.CultureInfo]::InvariantCulture
'{0};{1};{2}' -f $spot.Latitude.ToString($culture), $spot.Longitude.ToString($culture), [math]::Round($spot.HorizontalAccuracy)
";

/// Windows Hello; in `Verified` khi đúng người.
pub(super) const AUTHENTICATE: &str = "
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
$null = [Windows.Security.Credentials.UI.UserConsentVerifier,Windows.Security.Credentials.UI,ContentType=WindowsRuntime]
$operation = [Windows.Security.Credentials.UI.UserConsentVerifier]::RequestVerificationAsync($env:SAOLA_TEXT)
$task = $asTask.MakeGenericMethod([Windows.Security.Credentials.UI.UserConsentVerificationResult]).Invoke($null, @($operation))
$task.Wait()
$task.Result
";

/// Giữ sáng tới khi stdin đóng: trạng thái này gắn với luồng đang gọi nên tiến trình phải còn sống.
pub(super) const KEEP_AWAKE: &str = "
Add-Type -Namespace Saola -Name Power -MemberDefinition '[DllImport(\"kernel32.dll\")] public static extern uint SetThreadExecutionState(uint flags);'
$null = [Saola.Power]::SetThreadExecutionState(2147483651)
'ready'
$null = [Console]::In.ReadLine()
";

/// Ghi âm tới khi stdin đóng rồi lưu vào `SAOLA_PATH`.
pub(super) const RECORD: &str = "
Add-Type -Namespace Saola -Name Mci -MemberDefinition '[DllImport(\"winmm.dll\", CharSet=CharSet.Unicode)] public static extern int mciSendString(string command, System.Text.StringBuilder buffer, int size, System.IntPtr hwnd);'
function mci($command) {
    $code = [Saola.Mci]::mciSendString($command, $null, 0, [IntPtr]::Zero)
    if ($code -ne 0) { throw \"MCI $code\" }
}
mci 'open new type waveaudio alias saola'
mci 'record saola'
'ready'
$null = [Console]::In.ReadLine()
mci ('save saola \"' + $env:SAOLA_PATH + '\"')
mci 'close saola'
";

/// `-EncodedCommand` nhận base64 của UTF-16LE: khỏi phải lo dấu nháy qua dòng lệnh.
fn encode(script: &str) -> String {
    const TABLE: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let bytes: Vec<u8> = script.encode_utf16().flat_map(u16::to_le_bytes).collect();
    let mut out = String::with_capacity(bytes.len() * 4 / 3 + 4);
    for chunk in bytes.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (i, b)| n | u32::from(*b) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() { TABLE[(n >> (18 - 6 * i) & 63) as usize] as char } else { '=' });
        }
    }
    out
}

pub(super) fn command(script: &str, env: &[(&str, &str)]) -> Command {
    let script = format!("[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)\n$ErrorActionPreference = 'Stop'\n{script}");
    let mut command = Command::new("powershell");
    command.args(["-NoProfile", "-NonInteractive", "-STA", "-EncodedCommand", &encode(&script)]).envs(env.iter().copied());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW: không nháy cửa sổ đen
    }
    command
}

/// Chạy tới hết và trả những gì script in ra.
pub(super) fn run(script: &str, env: &[(&str, &str)]) -> Result<String, String> {
    let output = command(script, env).stdin(Stdio::null()).output().map_err(|e| format!("Không chạy được PowerShell: {e}"))?;
    if !output.status.success() {
        return Err("Windows không thực hiện được việc này.".into());
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim_end_matches(['\r', '\n']).to_string())
}

#[cfg(test)]
mod tests {
    use super::encode;

    #[test]
    fn encodes_like_powershell_expects() {
        // [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('dir'))
        assert_eq!(encode("dir"), "ZABpAHIA");
        assert_eq!(encode("a"), "YQA=");
        assert_eq!(encode("ab"), "YQBiAA==");
    }
}
