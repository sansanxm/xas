use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::process::Command;
#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x08000000;

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct SeparationResult {
    pub success: bool,
    pub instrumental_path: Option<String>,
    pub vocals_path: Option<String>,
    pub cached: bool,
    pub error: Option<String>,
}

fn get_default_cache_dir() -> PathBuf {
    if let Some(home) = dirs::home_dir() {
        let dir = home.join("Library/Application Support/com.xiao.audiostage/vocal_separation_cache");
        let _ = std::fs::create_dir_all(&dir);
        dir
    } else {
        let dir = PathBuf::from("/tmp/xiao_audio_stage_cache");
        let _ = std::fs::create_dir_all(&dir);
        dir
    }
}

fn resolve_target_dir(custom_dir: Option<String>) -> PathBuf {
    if let Some(ref path_str) = custom_dir {
        let trimmed = path_str.trim();
        if !trimmed.is_empty() {
            let p = PathBuf::from(trimmed);
            if p.exists() || std::fs::create_dir_all(&p).is_ok() {
                return p;
            }
        }
    }
    get_default_cache_dir()
}

fn find_python_worker() -> Option<PathBuf> {
    // 1. Check workspace engine_env
    let local_worker = PathBuf::from("/Volumes/MAC DATA/Study App/development/sound/Soundux/engine_env/bin/python3");
    if local_worker.exists() {
        return Some(local_worker);
    }
    // 2. Check relative to current exe
    if let Ok(exe_path) = std::env::current_exe() {
        if let Some(dir) = exe_path.parent() {
            let candidate = dir.join("../Resources/engine_env/bin/python3");
            if candidate.exists() {
                return Some(candidate);
            }
        }
    }
    None
}

fn find_worker_script() -> Option<PathBuf> {
    let script = PathBuf::from("/Volumes/MAC DATA/Study App/development/sound/Soundux/engine_env/separate_worker.py");
    if script.exists() {
        return Some(script);
    }
    if let Ok(exe_path) = std::env::current_exe() {
        if let Some(dir) = exe_path.parent() {
            let candidate = dir.join("../Resources/engine_env/separate_worker.py");
            if candidate.exists() {
                return Some(candidate);
            }
        }
    }
    None
}

#[tauri::command]
pub async fn separate_vocals(audio_path: String, custom_dir: Option<String>) -> Result<SeparationResult, String> {
    let input_path = Path::new(&audio_path);
    if !input_path.exists() {
        return Err(format!("Input audio file not found: {}", audio_path));
    }

    let target_dir = resolve_target_dir(custom_dir);
    let file_stem = input_path.file_stem().and_then(|s| s.to_str()).unwrap_or("track");
    let instrumental_primary = target_dir.join(format!("{}_Instrument.wav", file_stem));
    let vocals_primary = target_dir.join(format!("{}_Vocal.wav", file_stem));
    let instrumental_legacy = target_dir.join(format!("{}_instrumental.wav", file_stem));
    let vocals_legacy = target_dir.join(format!("{}_vocals.wav", file_stem));

    let inst_found = if instrumental_primary.exists() {
        Some(instrumental_primary.clone())
    } else if instrumental_legacy.exists() {
        Some(instrumental_legacy.clone())
    } else {
        None
    };

    // Instant return if already separated and cached!
    if let Some(inst_path) = inst_found {
        if let Ok(meta) = inst_path.metadata() {
            if meta.len() > 1000 {
                let voc_found = if vocals_primary.exists() {
                    Some(vocals_primary.to_string_lossy().to_string())
                } else if vocals_legacy.exists() {
                    Some(vocals_legacy.to_string_lossy().to_string())
                } else {
                    None
                };

                return Ok(SeparationResult {
                    success: true,
                    instrumental_path: Some(inst_path.to_string_lossy().to_string()),
                    vocals_path: voc_found,
                    cached: true,
                    error: None,
                });
            }
        }
    }

    let python_bin = match find_python_worker() {
        Some(p) => p,
        None => return Err("Python AI engine (engine_env) not found on system".to_string()),
    };

    let script_path = match find_worker_script() {
        Some(s) => s,
        None => return Err("separate_worker.py script not found".to_string()),
    };

    // Run separation in background thread
    let audio_path_clone = audio_path.clone();
    let target_dir_clone = target_dir.clone();
    
    let res = tokio::task::spawn_blocking(move || {
        let mut cmd = Command::new(&python_bin);
        cmd.arg(&script_path)
           .arg(&audio_path_clone)
           .arg(&target_dir_clone)
           .arg("htdemucs")
           .env("PYTHONWARNINGS", "ignore");
        #[cfg(target_os = "windows")]
        cmd.creation_flags(CREATE_NO_WINDOW);

        // Add static ffmpeg bin if present
        let ffmpeg_dir = PathBuf::from("/Volumes/MAC DATA/Study App/development/sound/Soundux/bin");
        if ffmpeg_dir.exists() {
            if let Ok(path) = std::env::var("PATH") {
                cmd.env("PATH", format!("{}:{}", ffmpeg_dir.to_string_lossy(), path));
            }
        }

        let output = match cmd.output() {
            Ok(o) => o,
            Err(e) => return Err(format!("Failed to execute Python AI worker: {}", e)),
        };

        let stdout = String::from_utf8_lossy(&output.stdout);
        // Find last JSON line from stdout first
        let mut last_json = None;
        for line in stdout.lines().rev() {
            let trimmed = line.trim();
            if trimmed.starts_with('{') && trimmed.ends_with('}') {
                if let Ok(parsed) = serde_json::from_str::<serde_json::Value>(trimmed) {
                    last_json = Some(parsed);
                    break;
                }
            }
        }

        if let Some(json_val) = last_json {
            if json_val.get("success").and_then(|v| v.as_bool()).unwrap_or(false) {
                let inst = json_val.get("instrumental_path").and_then(|v| v.as_str()).map(|s| s.to_string());
                let voc = json_val.get("vocals_path").and_then(|v| v.as_str()).map(|s| s.to_string());
                return Ok(SeparationResult {
                    success: true,
                    instrumental_path: inst,
                    vocals_path: voc,
                    cached: false,
                    error: None,
                });
            } else if let Some(err) = json_val.get("error").and_then(|v| v.as_str()) {
                return Err(err.to_string());
            }
        }

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            let clean_err: String = stderr
                .lines()
                .filter(|l| !l.contains("UserWarning") && !l.contains("warnings.warn"))
                .collect::<Vec<_>>()
                .join("\n")
                .trim()
                .to_string();
            return Err(format!("Demucs worker failed: {}", if clean_err.is_empty() { stderr.to_string() } else { clean_err }));
        }

        // Fallback: check if files exist in target dir
        let inst_fallback = if instrumental_primary.exists() {
            Some(instrumental_primary)
        } else if instrumental_legacy.exists() {
            Some(instrumental_legacy)
        } else {
            None
        };

        if let Some(inst_p) = inst_fallback {
            let voc_p = if vocals_primary.exists() {
                Some(vocals_primary.to_string_lossy().to_string())
            } else if vocals_legacy.exists() {
                Some(vocals_legacy.to_string_lossy().to_string())
            } else {
                None
            };

            Ok(SeparationResult {
                success: true,
                instrumental_path: Some(inst_p.to_string_lossy().to_string()),
                vocals_path: voc_p,
                cached: false,
                error: None,
            })
        } else {
            Err("No instrumental file output produced by AI engine".to_string())
        }
    })
    .await
    .map_err(|e| format!("Task execution error: {}", e))?;

    res
}

#[tauri::command]
pub fn check_vocal_separation_cache(audio_path: String, custom_dir: Option<String>) -> Option<String> {
    let input_path = Path::new(&audio_path);
    let target_dir = resolve_target_dir(custom_dir);
    let file_stem = input_path.file_stem().and_then(|s| s.to_str()).unwrap_or("track");
    let primary = target_dir.join(format!("{}_Instrument.wav", file_stem));
    let legacy = target_dir.join(format!("{}_instrumental.wav", file_stem));

    let inst_path = if primary.exists() {
        Some(primary)
    } else if legacy.exists() {
        Some(legacy)
    } else {
        None
    };

    if let Some(p) = inst_path {
        if let Ok(meta) = p.metadata() {
            if meta.len() > 1000 {
                return Some(p.to_string_lossy().to_string());
            }
        }
    }
    None
}

#[tauri::command]
pub fn save_temp_audio_file(filename: String, data: Vec<u8>) -> Result<String, String> {
    let default_dir = get_default_cache_dir();
    let file_path = default_dir.join(&filename);
    std::fs::write(&file_path, data)
        .map_err(|e| format!("Failed to write temp audio file: {}", e))?;
    Ok(file_path.to_string_lossy().to_string())
}

#[tauri::command]
pub fn read_binary_file(file_path: String) -> Result<Vec<u8>, String> {
    std::fs::read(&file_path)
        .map_err(|e| format!("Failed to read binary file {}: {}", file_path, e))
}

#[tauri::command]
pub fn get_default_vocal_dir() -> String {
    get_default_cache_dir().to_string_lossy().to_string()
}

#[tauri::command]
pub fn open_directory(path: String) -> Result<(), String> {
    let p = Path::new(&path);
    if !p.exists() {
        let _ = std::fs::create_dir_all(p);
    }
    
    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg(&path)
            .spawn()
            .map_err(|e| format!("Failed to open folder: {}", e))?;
    }

    #[cfg(target_os = "windows")]
    {
        Command::new("explorer")
            .arg(&path)
            .spawn()
            .map_err(|e| format!("Failed to open folder: {}", e))?;
    }

    #[cfg(target_os = "linux")]
    {
        Command::new("xdg-open")
            .arg(&path)
            .spawn()
            .map_err(|e| format!("Failed to open folder: {}", e))?;
    }

    Ok(())
}

#[tauri::command]
pub async fn choose_vocal_folder() -> Result<Option<String>, String> {
    tokio::task::spawn_blocking(|| {
        #[cfg(target_os = "macos")]
        {
            let script = r#"tell application "System Events"
                activate
            end tell
            set chosenFolder to choose folder with prompt "Chọn thư mục lưu nhạc đã tách lời (Instrument & Vocal):"
            return POSIX path of chosenFolder"#;
            
            let output = Command::new("osascript")
                .arg("-e")
                .arg(script)
                .output();

            match output {
                Ok(out) => {
                    if out.status.success() {
                        let res = String::from_utf8_lossy(&out.stdout).trim().to_string();
                        // Remove trailing slash if present
                        let clean = res.trim_end_matches('/').to_string();
                        if !clean.is_empty() {
                            return Ok(Some(clean));
                        }
                    }
                    Ok(None)
                }
                Err(e) => Err(format!("Failed to run folder picker: {}", e)),
            }
        }

        #[cfg(target_os = "windows")]
        {
            let script = r#"
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
$dialog.Description = "Chọn thư mục lưu nhạc đã tách lời (Instrument & Vocal)"
$dialog.ShowNewFolderButton = $true
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    Write-Output $dialog.SelectedPath
}
"#;
            let mut cmd = Command::new("powershell");
            cmd.args(["-NoProfile", "-NonInteractive", "-Command", script]);
            cmd.creation_flags(CREATE_NO_WINDOW);
            let output = cmd.output();

            match output {
                Ok(out) => {
                    if out.status.success() {
                        let res = String::from_utf8_lossy(&out.stdout).trim().to_string();
                        let clean = res.trim_end_matches(['\\', '/']).to_string();
                        if !clean.is_empty() {
                            return Ok(Some(clean));
                        }
                    }
                    Ok(None)
                }
                Err(e) => Err(format!("Failed to run PowerShell folder picker: {}", e)),
            }
        }

        #[cfg(not(any(target_os = "macos", target_os = "windows")))]
        {
            Ok(None)
        }
    })
    .await
    .map_err(|e| format!("Picker task error: {}", e))?
}
