use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x08000000;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct YouTubeTrackResult {
    pub video_id: String,
    pub title: String,
    pub file_path: String,
    pub source_url: String,
}

fn app_data_root() -> PathBuf {
    let base = dirs::data_dir()
        .or_else(dirs::home_dir)
        .unwrap_or_else(|| PathBuf::from("."));
    let dir = base.join("XiaoAudioStage");
    let _ = fs::create_dir_all(&dir);
    dir
}

fn bin_dir() -> PathBuf {
    let dir = app_data_root().join("bin");
    let _ = fs::create_dir_all(&dir);
    dir
}

fn youtube_cache_dir() -> PathBuf {
    let dir = app_data_root().join("youtube_cache");
    let _ = fs::create_dir_all(&dir);
    dir
}

fn is_valid_video_id(s: &str) -> bool {
    let len = s.len();
    (8..=16).contains(&len)
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

pub fn extract_video_id(raw_url: &str) -> Option<String> {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return None;
    }
    let lower = trimmed.to_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return None;
    }

    let without_scheme = trimmed.split("://").nth(1)?;
    let (host_port, rest) = match without_scheme.find('/') {
        Some(idx) => (&without_scheme[..idx], &without_scheme[idx + 1..]),
        None => (without_scheme, ""),
    };
    let host = host_port.split(':').next().unwrap_or("").to_lowercase();
    let allowed = matches!(
        host.as_str(),
        "youtube.com" | "www.youtube.com" | "m.youtube.com" | "music.youtube.com" | "youtu.be" | "www.youtu.be"
    );
    if !allowed {
        return None;
    }

    let (path, query) = match rest.find('?') {
        Some(idx) => (&rest[..idx], &rest[idx + 1..]),
        None => (rest, ""),
    };

    if host.contains("youtu.be") {
        let seg = path.split('/').find(|s| !s.is_empty())?;
        let clean = seg.split('#').next().unwrap_or(seg);
        return if is_valid_video_id(clean) {
            Some(clean.to_string())
        } else {
            None
        };
    }

    for pair in query.split('&') {
        if let Some(val) = pair.strip_prefix("v=") {
            let clean = val.split('#').next().unwrap_or(val);
            if is_valid_video_id(clean) {
                return Some(clean.to_string());
            }
        }
    }

    let segs: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
    if segs.len() >= 2 && matches!(segs[0], "shorts" | "live" | "embed" | "v") {
        let clean = segs[1].split('#').next().unwrap_or(segs[1]);
        if is_valid_video_id(clean) {
            return Some(clean.to_string());
        }
    }

    None
}

fn find_yt_dlp() -> Option<PathBuf> {
    let exe_name = if cfg!(target_os = "windows") {
        "yt-dlp.exe"
    } else {
        "yt-dlp"
    };
    let local = bin_dir().join(exe_name);
    if local.exists() {
        return Some(local);
    }

    #[cfg(not(target_os = "windows"))]
    {
        for p in ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp", "/usr/bin/yt-dlp"] {
            let pb = PathBuf::from(p);
            if pb.exists() {
                return Some(pb);
            }
        }
    }

    if let Ok(path_env) = std::env::var("PATH") {
        for dir in std::env::split_paths(&path_env) {
            let candidate = dir.join(exe_name);
            if candidate.exists() {
                return Some(candidate);
            }
        }
    }

    None
}

fn ensure_yt_dlp_blocking() -> Result<PathBuf, String> {
    if let Some(existing) = find_yt_dlp() {
        return Ok(existing);
    }

    let dir = bin_dir();
    #[cfg(target_os = "windows")]
    {
        let target = dir.join("yt-dlp.exe");
        let tmp = dir.join("yt-dlp.exe.tmp");
        let url = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe";
        let ps = format!(
            "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $ProgressPreference = 'SilentlyContinue'; Invoke-WebRequest -Uri '{}' -OutFile '{}' -UseBasicParsing -TimeoutSec 120",
            url,
            tmp.to_string_lossy().replace('\'', "''")
        );
        let mut cmd = Command::new("powershell");
        cmd.args(["-NoProfile", "-NonInteractive", "-Command", &ps]);
        cmd.creation_flags(CREATE_NO_WINDOW);
        let out = cmd
            .output()
            .map_err(|e| format!("Không thể chạy PowerShell tải yt-dlp: {}", e))?;
        if !out.status.success() {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "Tải yt-dlp.exe thất bại: {}",
                String::from_utf8_lossy(&out.stderr)
            ));
        }
        let len = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0);
        if len < 5_000_000 {
            let _ = fs::remove_file(&tmp);
            return Err("Tệp yt-dlp.exe tải về không đủ dung lượng.".to_string());
        }
        let _ = fs::remove_file(&target);
        fs::rename(&tmp, &target).map_err(|e| format!("Lỗi lưu yt-dlp.exe: {}", e))?;
        return Ok(target);
    }

    #[cfg(not(target_os = "windows"))]
    {
        let target = dir.join("yt-dlp");
        let tmp = dir.join("yt-dlp.tmp");
        let url = if cfg!(target_os = "macos") {
            "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos"
        } else {
            "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp"
        };
        let out = Command::new("curl")
            .args(["-fsSL", "--max-time", "120", url, "-o"])
            .arg(&tmp)
            .output()
            .map_err(|e| format!("Lỗi tải yt-dlp: {}", e))?;
        if !out.status.success() {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "Tải yt-dlp thất bại: {}",
                String::from_utf8_lossy(&out.stderr)
            ));
        }
        let len = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0);
        if len < 5_000_000 {
            let _ = fs::remove_file(&tmp);
            return Err("Tệp yt-dlp tải về bị lỗi dung lượng.".to_string());
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o755));
        }
        let _ = fs::remove_file(&target);
        fs::rename(&tmp, &target).map_err(|e| format!("Lỗi lưu yt-dlp: {}", e))?;
        return Ok(target);
    }
}

fn fetch_oembed_title(canonical_url: &str) -> Option<String> {
    let oembed_url = format!(
        "https://www.youtube.com/oembed?url={}&format=json",
        canonical_url
    );
    #[cfg(target_os = "windows")]
    let raw = {
        let ps = format!(
            "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $ProgressPreference = 'SilentlyContinue'; (Invoke-WebRequest -Uri '{}' -UseBasicParsing -TimeoutSec 6).Content",
            oembed_url.replace('\'', "''")
        );
        let mut cmd = Command::new("powershell");
        cmd.args(["-NoProfile", "-NonInteractive", "-Command", &ps]);
        cmd.creation_flags(CREATE_NO_WINDOW);
        let out = cmd.output().ok()?;
        if !out.status.success() {
            return None;
        }
        String::from_utf8_lossy(&out.stdout).to_string()
    };

    #[cfg(not(target_os = "windows"))]
    let raw = {
        let out = Command::new("curl")
            .args(["-fsSL", "--max-time", "6", &oembed_url])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        String::from_utf8_lossy(&out.stdout).to_string()
    };

    let json: serde_json::Value = serde_json::from_str(&raw).ok()?;
    json.get("title")
        .and_then(|v| v.as_str())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn find_cached_track(cache: &Path, video_id: &str) -> Option<PathBuf> {
    for ext in ["m4a", "mp4", "webm", "opus", "mp3"] {
        let p = cache.join(format!("{}.{}", video_id, ext));
        if let Ok(meta) = fs::metadata(&p) {
            if meta.len() > 8192 {
                return Some(p);
            }
        }
    }
    None
}

fn clean_yt_dlp_error(stderr: &str) -> String {
    for line in stderr.lines().rev() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("ERROR:") {
            return rest.trim().to_string();
        }
    }
    stderr
        .lines()
        .rev()
        .map(str::trim)
        .find(|s| !s.is_empty())
        .unwrap_or("Không thể tải âm thanh từ YouTube.")
        .to_string()
}

#[tauri::command]
pub async fn import_youtube_audio(url: String) -> Result<YouTubeTrackResult, String> {
    tokio::task::spawn_blocking(move || {
        let video_id = extract_video_id(&url)
            .ok_or_else(|| format!("Link YouTube không hợp lệ: {}", url))?;
        let canonical = format!("https://www.youtube.com/watch?v={}", video_id);
        let cache = youtube_cache_dir();

        // 1. Instant Cache Hit Check
        if let Some(cached_path) = find_cached_track(&cache, &video_id) {
            let title = fetch_oembed_title(&canonical)
                .unwrap_or_else(|| format!("YouTube Audio ({})", video_id));
            return Ok(YouTubeTrackResult {
                video_id,
                title,
                file_path: cached_path.to_string_lossy().to_string(),
                source_url: canonical,
            });
        }

        // 2. Ensure yt-dlp binary
        let yt_dlp = ensure_yt_dlp_blocking()?;
        let output_tpl = cache.join("%(id)s.%(ext)s").to_string_lossy().to_string();

        let mut cmd = Command::new(&yt_dlp);
        cmd.args([
            "--no-playlist",
            "--no-warnings",
            "--no-part",
            "--socket-timeout",
            "20",
            "-f",
            "140/bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio[ext=mp4]/bestaudio",
            "--print",
            "after_move:filepath",
            "--print",
            "title",
            "-o",
            &output_tpl,
            &canonical,
        ]);
        #[cfg(target_os = "windows")]
        cmd.creation_flags(CREATE_NO_WINDOW);

        let out = cmd
            .output()
            .map_err(|e| format!("Không thể chạy yt-dlp: {}", e))?;

        if !out.status.success() {
            return Err(clean_yt_dlp_error(&String::from_utf8_lossy(&out.stderr)));
        }

        let stdout = String::from_utf8_lossy(&out.stdout);
        let mut downloaded_path: Option<PathBuf> = None;
        let mut title: Option<String> = None;
        for line in stdout.lines().map(str::trim).filter(|l| !l.is_empty()) {
            let p = PathBuf::from(line);
            if p.exists() {
                downloaded_path = Some(p);
            } else if title.is_none() {
                title = Some(line.to_string());
            }
        }

        let final_path = downloaded_path
            .or_else(|| find_cached_track(&cache, &video_id))
            .ok_or_else(|| "Không tìm thấy tệp âm thanh sau khi tải từ YouTube.".to_string())?;

        let resolved_title = title
            .or_else(|| fetch_oembed_title(&canonical))
            .unwrap_or_else(|| format!("YouTube Audio ({})", video_id));

        Ok(YouTubeTrackResult {
            video_id,
            title: resolved_title,
            file_path: final_path.to_string_lossy().to_string(),
            source_url: canonical,
        })
    })
    .await
    .map_err(|e| format!("Task join error: {}", e))?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_standard_and_short_youtube_urls() {
        assert_eq!(
            extract_video_id("https://www.youtube.com/watch?v=jNQXAC9IVRw&list=PL123"),
            Some("jNQXAC9IVRw".to_string())
        );
        assert_eq!(
            extract_video_id("https://youtu.be/dQw4w9WgXcQ?si=abc"),
            Some("dQw4w9WgXcQ".to_string())
        );
        assert_eq!(
            extract_video_id("https://youtube.com/shorts/abcdefghijk"),
            Some("abcdefghijk".to_string())
        );
        assert_eq!(extract_video_id("https://vimeo.com/12345"), None);
    }
}
