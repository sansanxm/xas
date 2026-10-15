use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct SeparationResult {
    pub success: bool,
    pub instrumental_path: Option<String>,
    pub vocals_path: Option<String>,
    pub cached: bool,
    pub error: Option<String>,
}

fn get_app_cache_dir() -> PathBuf {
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
pub async fn separate_vocals(audio_path: String) -> Result<SeparationResult, String> {
    let input_path = Path::new(&audio_path);
    if !input_path.exists() {
        return Err(format!("Input audio file not found: {}", audio_path));
    }

    let cache_dir = get_app_cache_dir();
    let file_stem = input_path.file_stem().and_then(|s| s.to_str()).unwrap_or("track");
    let instrumental_cached = cache_dir.join(format!("{}_instrumental.wav", file_stem));
    let vocals_cached = cache_dir.join(format!("{}_vocals.wav", file_stem));

    // Instant return if already separated and cached!
    if instrumental_cached.exists() {
        if let Ok(meta) = instrumental_cached.metadata() {
            if meta.len() > 1000 {
                return Ok(SeparationResult {
                    success: true,
                    instrumental_path: Some(instrumental_cached.to_string_lossy().to_string()),
                    vocals_path: if vocals_cached.exists() {
                        Some(vocals_cached.to_string_lossy().to_string())
                    } else {
                        None
                    },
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
    let cache_dir_clone = cache_dir.clone();
    
    let res = tokio::task::spawn_blocking(move || {
        let mut cmd = Command::new(&python_bin);
        cmd.arg(&script_path)
           .arg(&audio_path_clone)
           .arg(&cache_dir_clone)
           .arg("htdemucs");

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

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            let stdout = String::from_utf8_lossy(&output.stdout);
            return Err(format!("Demucs worker failed: {} | {}", stderr, stdout));
        }

        let stdout = String::from_utf8_lossy(&output.stdout);
        // Find last JSON line from stdout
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

        // Fallback: check if files exist in cache dir
        if instrumental_cached.exists() {
            Ok(SeparationResult {
                success: true,
                instrumental_path: Some(instrumental_cached.to_string_lossy().to_string()),
                vocals_path: if vocals_cached.exists() {
                    Some(vocals_cached.to_string_lossy().to_string())
                } else {
                    None
                },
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
pub fn check_vocal_separation_cache(audio_path: String) -> Option<String> {
    let input_path = Path::new(&audio_path);
    let cache_dir = get_app_cache_dir();
    let file_stem = input_path.file_stem().and_then(|s| s.to_str()).unwrap_or("track");
    let instrumental_cached = cache_dir.join(format!("{}_instrumental.wav", file_stem));

    if instrumental_cached.exists() {
        if let Ok(meta) = instrumental_cached.metadata() {
            if meta.len() > 1000 {
                return Some(instrumental_cached.to_string_lossy().to_string());
            }
        }
    }
    None
}

#[tauri::command]
pub fn save_temp_audio_file(filename: String, data: Vec<u8>) -> Result<String, String> {
    let cache_dir = get_app_cache_dir();
    let file_path = cache_dir.join(&filename);
    std::fs::write(&file_path, data)
        .map_err(|e| format!("Failed to write temp audio file: {}", e))?;
    Ok(file_path.to_string_lossy().to_string())
}

#[tauri::command]
pub fn read_binary_file(file_path: String) -> Result<Vec<u8>, String> {
    std::fs::read(&file_path)
        .map_err(|e| format!("Failed to read binary file {}: {}", file_path, e))
}
