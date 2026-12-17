mod audio_device;
mod demucs_service;
mod license_service;
mod updater_service;
mod youtube_service;

use audio_device::{get_audio_output_devices, set_audio_output_device};
use demucs_service::{
  check_vocal_separation_cache, separate_vocals, save_temp_audio_file, read_binary_file,
  get_default_vocal_dir, open_directory, choose_vocal_folder
};
use license_service::{get_license_status, activate_license_key, deactivate_license_key};
use updater_service::{fetch_github_manifest, open_external_url, download_and_launch_windows_update};
use youtube_service::import_youtube_audio;

#[tauri::command]
fn exit_app(app_handle: tauri::AppHandle) {
  app_handle.exit(0);
}

#[tauri::command]
async fn is_fullscreen(window: tauri::Window) -> Result<bool, String> {
  window.is_fullscreen().map_err(|e| e.to_string())
}

#[tauri::command]
async fn set_fullscreen(window: tauri::Window, fullscreen: bool) -> Result<(), String> {
  window.set_fullscreen(fullscreen).map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
  tauri::Builder::default()
    .invoke_handler(tauri::generate_handler![
      get_audio_output_devices,
      set_audio_output_device,
      separate_vocals,
      check_vocal_separation_cache,
      save_temp_audio_file,
      read_binary_file,
      get_default_vocal_dir,
      open_directory,
      choose_vocal_folder,
      fetch_github_manifest,
      open_external_url,
      download_and_launch_windows_update,
      get_license_status,
      activate_license_key,
      deactivate_license_key,
      import_youtube_audio,
      exit_app,
      is_fullscreen,
      set_fullscreen,
    ])
    .setup(|app| {
      if cfg!(debug_assertions) {
        app.handle().plugin(
          tauri_plugin_log::Builder::default()
            .level(log::LevelFilter::Info)
            .build(),
        )?;
      }
      Ok(())
    })
    .run(tauri::generate_context!())
    .expect("error while building tauri application");
}
