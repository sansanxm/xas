use std::process::Command;
#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x08000000;

#[tauri::command]
pub async fn fetch_github_manifest(url: String) -> Result<String, String> {
    tokio::task::spawn_blocking(move || {
        #[cfg(target_os = "windows")]
        {
            let ps = format!(
                r#"[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $ProgressPreference = 'SilentlyContinue'; (Invoke-WebRequest -Uri '{}' -UseBasicParsing -Headers @{{'Cache-Control'='no-cache'; 'User-Agent'='XiaoAudioStage-Win'}} -TimeoutSec 12).Content"#,
                url.replace('\'', "''")
            );
            let mut cmd = Command::new("powershell");
            cmd.args(["-NoProfile", "-NonInteractive", "-Command", &ps]);
            cmd.creation_flags(CREATE_NO_WINDOW);
            let out = cmd
                .output()
                .map_err(|e| format!("PowerShell error: {}", e))?;

            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !text.is_empty() {
                    return Ok(text);
                }
            }
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            Err(if err.is_empty() { "HTTP request failed".to_string() } else { err })
        }

        #[cfg(not(target_os = "windows"))]
        {
            let out = Command::new("curl")
                .args(["-fsSL", "--max-time", "12", "-H", "Cache-Control: no-cache", &url])
                .output()
                .map_err(|e| format!("curl error: {}", e))?;

            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !text.is_empty() {
                    return Ok(text);
                }
            }
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            Err(if err.is_empty() { "HTTP request failed".to_string() } else { err })
        }
    })
    .await
    .map_err(|e| format!("Task join error: {}", e))?
}

#[tauri::command]
pub fn open_external_url(url: String) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        let mut cmd = Command::new("cmd");
        cmd.args(["/C", "start", "", &url]);
        cmd.creation_flags(CREATE_NO_WINDOW);
        cmd.spawn()
            .map_err(|e| format!("Failed to open URL: {}", e))?;
    }
    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg(&url)
            .spawn()
            .map_err(|e| format!("Failed to open URL: {}", e))?;
    }
    #[cfg(target_os = "linux")]
    {
        Command::new("xdg-open")
            .arg(&url)
            .spawn()
            .map_err(|e| format!("Failed to open URL: {}", e))?;
    }
    Ok(())
}

#[tauri::command]
pub async fn download_and_launch_windows_update(
    app_handle: tauri::AppHandle,
    url: String,
    expected_sha256: String,
) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        let clean_url = url.trim().to_string();
        let clean_sha = expected_sha256.trim().to_lowercase();

        let installer_path = tokio::task::spawn_blocking(move || -> Result<String, String> {
            let ps = format!(
                r#"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'
$dest = Join-Path $env:TEMP ('XiaoAudioStage_Setup_' + [guid]::NewGuid().ToString('N') + '.exe')
Invoke-WebRequest -Uri '{}' -OutFile $dest -UseBasicParsing -TimeoutSec 120
if (-not (Test-Path $dest) -or (Get-Item $dest).Length -lt 4096) {{
    throw "Tệp cài đặt tải về bị rỗng hoặc lỗi."
}}
$bytes = [System.IO.File]::ReadAllBytes($dest)
if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {{
    Remove-Item $dest -Force -ErrorAction SilentlyContinue
    throw "Tệp tải về không phải bộ cài Windows (.exe) hợp lệ."
}}
$exp = '{}'
if ($exp -ne '') {{
    $actual = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $exp) {{
        Remove-Item $dest -Force -ErrorAction SilentlyContinue
        throw "Mã kiểm tra toàn vẹn SHA-256 không khớp."
    }}
}}
Write-Output $dest
"#,
                clean_url.replace('\'', "''"),
                clean_sha.replace('\'', "''")
            );

            let mut cmd = Command::new("powershell");
            cmd.args(["-NoProfile", "-NonInteractive", "-Command", &ps]);
            cmd.creation_flags(CREATE_NO_WINDOW);
            let out = cmd
                .output()
                .map_err(|e| format!("PowerShell download error: {}", e))?;

            if !out.status.success() {
                let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
                return Err(if err.is_empty() { "Download failed".to_string() } else { err });
            }
            let path = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if path.is_empty() {
                return Err("Installer path empty".to_string());
            }
            Ok(path)
        })
        .await
        .map_err(|e| format!("Update task error: {}", e))??;

        Command::new(&installer_path)
            .spawn()
            .map_err(|e| format!("Failed to start installer: {}", e))?;

        app_handle.exit(0);
        Ok(())
    }

    #[cfg(not(target_os = "windows"))]
    {
        let _ = (app_handle, expected_sha256);
        open_external_url(url)
    }
}
