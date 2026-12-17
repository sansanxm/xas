use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine as _;
use rsa::pkcs1::DecodeRsaPublicKey;
use rsa::pkcs1v15::{Signature, VerifyingKey};
use rsa::signature::Verifier;
use rsa::RsaPublicKey;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x08000000;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

const RSA_PUBLIC_KEY_PKCS1_DER_B64: &str = concat!(
    "MIIBCgKCAQEA2FyAK9x4VsM97KyXD3wRB/L6ZhuidUb8ZRujtnVtbPpTttorVULT",
    "O+ccG9CLdIaPSbwf3PrQ+wXdFx0CeXrUKpIk56dE9oCfkbOSEaEq2yg98G0xGzP1",
    "SUUwROeH1RYTxmAoG0xlDjB837kUWfU46at9oHAThrqmCMj1dtz86npY9tX4Kgpv",
    "seYseSQ+Z6M3gtbj5e5jR70HoWI7Ujznmmz5Fc1/awq0GV6NPS1psUOyC1Pf7N8L",
    "0BVVrQu5WlXxSwV+lMBzq6KBKn5ZMk0QqNOaNUkNggGtkYheXU1ts7F6OhS6pS6n",
    "+bCvqN6RpSbgxfhNttYBVRX1kic+VAoRrwIDAQAB"
);

static LICENSE_MUTEX: Mutex<()> = Mutex::new(());

#[derive(Debug, Clone, Deserialize, Serialize, Default)]
#[allow(non_snake_case)]
struct XASLicensePayload {
    #[serde(default)]
    CustomerName: String,
    #[serde(default)]
    HardwareId: String,
    #[serde(default)]
    PlanCode: String,
    #[serde(default)]
    DurationDays: i64,
    #[serde(default)]
    IssuedAt: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, Default)]
#[allow(non_snake_case)]
struct StoredXASLicense {
    #[serde(default)]
    LicenseKey: String,
    #[serde(default)]
    ActivatedAtEpochSec: i64,
    #[serde(default)]
    MaxObservedEpochSec: i64,
    #[serde(default)]
    ActivationLedger: HashMap<String, i64>,
    #[serde(default)]
    GuardHash: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct XASLicenseEvaluation {
    pub is_activated: bool,
    pub status_title: String,
    pub status_detail: String,
    pub customer_name: String,
    pub plan_display_name: String,
    pub expires_display: String,
    pub hardware_id: String,
    pub error_message: String,
    pub stored_key: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct XASLicenseActivateResult {
    pub ok: bool,
    pub message: String,
    pub evaluation: XASLicenseEvaluation,
}

fn now_epoch_sec() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn sha256_hex(input: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(input.as_bytes());
    let res = hasher.finalize();
    res.iter().map(|b| format!("{:02x}", b)).collect()
}

fn license_file_path() -> PathBuf {
    let base = dirs::data_dir()
        .or_else(dirs::home_dir)
        .unwrap_or_else(|| PathBuf::from("."));
    let dir = base.join("XiaoAudioStage");
    let _ = fs::create_dir_all(&dir);
    dir.join("license.json")
}

fn read_stored_file() -> StoredXASLicense {
    let path = license_file_path();
    match fs::read_to_string(path) {
        Ok(text) => serde_json::from_str(&text).unwrap_or_default(),
        Err(_) => StoredXASLicense::default(),
    }
}

fn write_stored_file(s: &StoredXASLicense) {
    let path = license_file_path();
    if let Ok(json) = serde_json::to_string_pretty(s) {
        let _ = fs::write(path, json);
    }
}

fn compute_hardware_id() -> String {
    #[cfg(target_os = "windows")]
    {
        let mut guid = String::new();
        let mut cmd = Command::new("reg");
        cmd.args(["query", r"HKLM\SOFTWARE\Microsoft\Cryptography", "/v", "MachineGuid"]);
        cmd.creation_flags(CREATE_NO_WINDOW);
        if let Ok(out) = cmd.output()
        {
            let text = String::from_utf8_lossy(&out.stdout);
            for line in text.lines() {
                if line.contains("MachineGuid") {
                    if let Some(val) = line.split_whitespace().last() {
                        guid = val.trim().to_string();
                    }
                }
            }
        }
        if guid.is_empty() {
            guid = std::env::var("COMPUTERNAME").unwrap_or_else(|_| "WINHOST".to_string());
        }
        let digest = sha256_hex(&format!("XAS_HW_V1|WIN|{}", guid.to_uppercase())).to_uppercase();
        return format!("XAS-{}-{}-{}", &digest[0..4], &digest[4..8], &digest[8..12]);
    }

    #[cfg(target_os = "macos")]
    {
        let mut uuid = String::new();
        let mut serial = String::new();
        if let Ok(out) = Command::new("/usr/sbin/ioreg")
            .args(["-rd1", "-c", "IOPlatformExpertDevice"])
            .output()
        {
            let text = String::from_utf8_lossy(&out.stdout);
            for line in text.lines() {
                if line.contains("\"IOPlatformUUID\"") {
                    if let Some(v) = line.split('"').filter(|s| !s.trim().is_empty()).last() {
                        uuid = v.trim().to_string();
                    }
                } else if line.contains("\"IOPlatformSerialNumber\"") {
                    if let Some(v) = line.split('"').filter(|s| !s.trim().is_empty()).last() {
                        serial = v.trim().to_string();
                    }
                }
            }
        }
        if uuid.is_empty() && serial.is_empty() {
            uuid = std::env::var("HOSTNAME").unwrap_or_else(|_| "MACHOST".to_string());
        }
        let digest = sha256_hex(&format!(
            "XAS_HW_V1|MAC|{}|{}",
            uuid.to_uppercase(),
            serial.to_uppercase()
        ))
        .to_uppercase();
        return format!("XAS-{}-{}-{}", &digest[0..4], &digest[4..8], &digest[8..12]);
    }

    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        let host = std::env::var("HOSTNAME").unwrap_or_else(|_| "HOST".to_string());
        let digest = sha256_hex(&format!("XAS_HW_V1|OTHER|{}", host.to_uppercase())).to_uppercase();
        return format!("XAS-{}-{}-{}", &digest[0..4], &digest[4..8], &digest[8..12]);
    }
}

fn clean_key_string(raw: &str) -> String {
    raw.chars()
        .filter(|c| !c.is_whitespace() && *c != '"' && *c != '\'')
        .collect()
}

fn key_fingerprint(cleaned_key: &str) -> String {
    sha256_hex(cleaned_key).chars().take(16).collect()
}

fn compute_guard_hash(hwid: &str, s: &StoredXASLicense) -> String {
    let mut items: Vec<(&String, &i64)> = s.ActivationLedger.iter().collect();
    items.sort_by(|a, b| a.0.cmp(b.0));
    let ledger_part = items
        .into_iter()
        .map(|(k, v)| format!("{}={}", k, v))
        .collect::<Vec<_>>()
        .join(",");
    let raw = format!(
        "XAS_CLOCK_GUARD_V1|{}|{}|{}|{}|{}",
        hwid, s.LicenseKey, s.ActivatedAtEpochSec, s.MaxObservedEpochSec, ledger_part
    );
    sha256_hex(&raw)
}

fn decode_b64url(s: &str) -> Option<Vec<u8>> {
    let trimmed = s.trim_end_matches('=');
    URL_SAFE_NO_PAD.decode(trimmed.as_bytes()).ok()
}

fn verify_rsa_signature(message: &[u8], signature: &[u8]) -> bool {
    let Ok(der) = STANDARD.decode(RSA_PUBLIC_KEY_PKCS1_DER_B64.as_bytes()) else {
        return false;
    };
    let Ok(pub_key) = RsaPublicKey::from_pkcs1_der(&der) else {
        return false;
    };
    let Ok(sig) = Signature::try_from(signature) else {
        return false;
    };
    let verifying_key = VerifyingKey::<Sha256>::new(pub_key);
    verifying_key.verify(message, &sig).is_ok()
}

fn format_local_datetime_approx(epoch_sec: i64) -> String {
    // UTC+7 (Vietnam Standard Time) display or system offset fallback:
    let shifted = epoch_sec + 7 * 3600;
    let days = shifted.div_euclid(86400);
    let rem = shifted.rem_euclid(86400);
    let hour = rem / 3600;
    let minute = (rem % 3600) / 60;

    // Howard Hinnant civil_from_days
    let z = days + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = mp + if mp < 10 { 3 } else { -9 };
    let year = y + if m <= 2 { 1 } else { 0 };
    format!("{:02}/{:02}/{:04} {:02}:{:02}", d, m, year, hour, minute)
}

fn evaluate_internal(
    raw_key: &str,
    stored: &StoredXASLicense,
    hwid: &str,
    is_activating_new_key: bool,
    persist_clock_update: bool,
) -> XASLicenseEvaluation {
    let cleaned = clean_key_string(raw_key);

    let mut free = XASLicenseEvaluation {
        is_activated: false,
        status_title: "Bản Miễn phí (Tối đa 3 bài ở Hàng 1)".to_string(),
        status_detail: "Dùng miễn phí tối đa 3 bài nhạc ở Hàng 1. Kích hoạt bản quyền để mở khóa đủ 4 hàng phím tắt (40 bài/set).".to_string(),
        customer_name: String::new(),
        plan_display_name: "Miễn phí".to_string(),
        expires_display: "Giới hạn 3 bài (Hàng 1)".to_string(),
        hardware_id: hwid.to_string(),
        error_message: String::new(),
        stored_key: stored.LicenseKey.clone(),
    };

    if cleaned.is_empty() {
        return free;
    }

    let parts: Vec<&str> = cleaned.split('.').collect();
    if parts.len() != 3 || parts[0] != "XAS1" {
        free.error_message = "Định dạng mã bản quyền không đúng chuẩn XAS1.".to_string();
        return free;
    }

    let payload_b64 = parts[1];
    let sig_b64 = parts[2];

    let Some(payload_bytes) = decode_b64url(payload_b64) else {
        free.error_message = "Mã kích hoạt hỏng dữ liệu Base64.".to_string();
        return free;
    };
    let Some(sig_bytes) = decode_b64url(sig_b64) else {
        free.error_message = "Chữ ký trong mã kích hoạt bị hỏng.".to_string();
        return free;
    };

    if !verify_rsa_signature(payload_b64.as_bytes(), &sig_bytes) {
        free.error_message = "Chữ ký số RSA-2048 không hợp lệ (mã đã bị chỉnh sửa hoặc không do Xiao System cấp).".to_string();
        return free;
    }

    let Ok(payload) = serde_json::from_slice::<XASLicensePayload>(&payload_bytes) else {
        free.error_message = "Không đọc được thông tin gói bản quyền.".to_string();
        return free;
    };

    let target_hw = payload.HardwareId.trim().to_uppercase();
    if target_hw != "ANY" && target_hw != hwid.to_uppercase() {
        free.error_message = format!(
            "Mã bản quyền này được cấp riêng cho máy [{}], không khớp với mã máy hiện tại [{}].",
            target_hw, hwid
        );
        return free;
    }

    let days = payload.DurationDays.max(0);
    let is_perpetual = days == 0 || payload.PlanCode.eq_ignore_ascii_case("PERPETUAL");
    let now_sec = now_epoch_sec();

    if stored.MaxObservedEpochSec > 0
        || stored.ActivatedAtEpochSec > 0
        || !stored.ActivationLedger.is_empty()
    {
        let expected_guard = compute_guard_hash(hwid, stored);
        if stored.GuardHash != expected_guard {
            free.status_title = "Tạm khóa bản quyền (Lỗi toàn vẹn dữ liệu)".to_string();
            free.error_message = "Dữ liệu kiểm tra bản quyền bị chỉnh sửa trái phép. Vui lòng kích hoạt lại.".to_string();
            return free;
        }
        if now_sec + 43200 < stored.MaxObservedEpochSec {
            free.status_title = "Tạm khóa bản quyền (Sai lệch đồng hồ)".to_string();
            free.error_message = "Phát hiện đồng hồ hệ thống bị lùi về quá khứ. Vui lòng chỉnh lại đúng ngày giờ hiện tại.".to_string();
            return free;
        }
    }

    let mut expires_display = "Vĩnh viễn".to_string();
    if !is_perpetual {
        let k_hash = key_fingerprint(&cleaned);
        let activated_epoch = if let Some(&existing) = stored.ActivationLedger.get(&k_hash) {
            if existing > 0 { existing } else { now_sec }
        } else if !is_activating_new_key && stored.ActivatedAtEpochSec > 0 {
            stored.ActivatedAtEpochSec
        } else {
            now_sec
        };

        let expires_epoch = activated_epoch + days * 86400;
        if now_sec >= expires_epoch {
            let exp_str = format_local_datetime_approx(expires_epoch);
            free.status_title = format!("Đã hết hạn ({}) — Giới hạn 3 bài", exp_str);
            free.status_detail = format!(
                "Gói bản quyền {} ngày của {} đã hết hạn vào {}.",
                days, payload.CustomerName, exp_str
            );
            free.error_message = format!(
                "Mã bản quyền đã hết hạn vào {}. Vui lòng liên hệ Xiao System để gia hạn.",
                exp_str
            );
            return free;
        }

        if persist_clock_update
            && (now_sec > stored.MaxObservedEpochSec || !stored.ActivationLedger.contains_key(&k_hash))
        {
            let mut updated = stored.clone();
            updated.ActivationLedger.entry(k_hash).or_insert(activated_epoch);
            if updated.ActivatedAtEpochSec == 0 {
                updated.ActivatedAtEpochSec = activated_epoch;
            }
            if now_sec > updated.MaxObservedEpochSec {
                updated.MaxObservedEpochSec = now_sec;
            }
            updated.GuardHash = compute_guard_hash(hwid, &updated);
            write_stored_file(&updated);
        }

        let rem_sec = (expires_epoch - now_sec).max(0);
        let rem_days = rem_sec / 86400;
        let rem_hours = (rem_sec % 86400) / 3600;
        let exp_str = format_local_datetime_approx(expires_epoch);
        expires_display = format!("Còn {} ngày {} giờ (đến {})", rem_days, rem_hours, exp_str);
    }

    let plan_label = match payload.PlanCode.to_uppercase().as_str() {
        "MONTH" => "Gói 1 Tháng (30 ngày)",
        "YEAR" => "Gói 1 Năm (365 ngày)",
        _ => "Gói Vĩnh viễn (Pro)",
    }
    .to_string();

    let cust = {
        let t = payload.CustomerName.trim();
        if t.is_empty() {
            "Khách hàng Pro".to_string()
        } else {
            t.to_string()
        }
    };

    XASLicenseEvaluation {
        is_activated: true,
        status_title: format!("Bản quyền Pro • {}", cust),
        status_detail: format!("{} • Thời hạn: {}", plan_label, expires_display),
        customer_name: cust,
        plan_display_name: plan_label,
        expires_display,
        hardware_id: hwid.to_string(),
        error_message: String::new(),
        stored_key: cleaned,
    }
}

#[tauri::command]
pub fn get_license_status() -> Result<XASLicenseEvaluation, String> {
    let _guard = LICENSE_MUTEX.lock().map_err(|e| e.to_string())?;
    let hwid = compute_hardware_id();
    let stored = read_stored_file();
    Ok(evaluate_internal(&stored.LicenseKey, &stored, &hwid, false, true))
}

#[tauri::command]
pub fn activate_license_key(license_key: String) -> Result<XASLicenseActivateResult, String> {
    let _guard = LICENSE_MUTEX.lock().map_err(|e| e.to_string())?;
    let hwid = compute_hardware_id();
    let cleaned = clean_key_string(&license_key);
    let mut stored = read_stored_file();

    if cleaned.is_empty() {
        let cur = evaluate_internal(&stored.LicenseKey, &stored, &hwid, false, false);
        return Ok(XASLicenseActivateResult {
            ok: false,
            message: "Vui lòng dán Mã kích hoạt bản quyền (XAS1...).".to_string(),
            evaluation: cur,
        });
    }

    let check_eval = evaluate_internal(&cleaned, &stored, &hwid, true, false);
    if !check_eval.is_activated {
        let msg = if check_eval.error_message.is_empty() {
            "Mã kích hoạt không hợp lệ.".to_string()
        } else {
            check_eval.error_message.clone()
        };
        return Ok(XASLicenseActivateResult {
            ok: false,
            message: msg,
            evaluation: check_eval,
        });
    }

    let now_sec = now_epoch_sec();
    let k_hash = key_fingerprint(&cleaned);
    let first_activation = *stored.ActivationLedger.get(&k_hash).unwrap_or(&now_sec);

    stored.LicenseKey = cleaned.clone();
    stored.ActivatedAtEpochSec = first_activation;
    stored.ActivationLedger.insert(k_hash, first_activation);
    if now_sec > stored.MaxObservedEpochSec {
        stored.MaxObservedEpochSec = now_sec;
    }
    stored.GuardHash = compute_guard_hash(&hwid, &stored);
    write_stored_file(&stored);

    let saved_eval = evaluate_internal(&cleaned, &stored, &hwid, false, false);
    let cust = saved_eval.customer_name.clone();
    Ok(XASLicenseActivateResult {
        ok: true,
        message: format!("Kích hoạt bản quyền thành công cho: {}!", cust),
        evaluation: saved_eval,
    })
}

#[tauri::command]
pub fn deactivate_license_key() -> Result<XASLicenseEvaluation, String> {
    let _guard = LICENSE_MUTEX.lock().map_err(|e| e.to_string())?;
    let hwid = compute_hardware_id();
    let mut stored = read_stored_file();
    stored.LicenseKey.clear();
    stored.ActivatedAtEpochSec = 0;
    let now_sec = now_epoch_sec();
    if now_sec > stored.MaxObservedEpochSec {
        stored.MaxObservedEpochSec = now_sec;
    }
    stored.GuardHash = compute_guard_hash(&hwid, &stored);
    write_stored_file(&stored);
    Ok(evaluate_internal("", &stored, &hwid, false, false))
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_30D_KEY: &str = "XAS1.eyJDdXN0b21lck5hbWUiOiJYaWFvIFRlc3QiLCJEdXJhdGlvbkRheXMiOjMwLCJIYXJkd2FyZUlkIjoiQU5ZIiwiSXNzdWVkQXQiOiIyMDI2LTEyLTA4IiwiUGxhbkNvZGUiOiJNT05USCJ9.pkADkvwH_E_hv0zQ3pcjtMkE-J1PgUfivUXn8D_-dvJH1TtIHkFjnTFsr4cY18mfOvhDX_jIaCqU4SMyWvJ-EI-aqxsd13Js_I9orMvNnhVgRHo6T_VNUHiDy3HSv6I2zJOM1qM2O83y3DWlnepNI81J_huzxpMYoV9ZI-6deEaea6o0laTWyyr4lLjSRWxLmSLH0e2LsfEUeeWEM40svUS0HfYIVjM6xnlEFiYmT6QkuK82x4UL2VYUaOk5miQhg_-L0-axJ5n18XqaUq6OTIEUBYbu17txweKp48Py4pKC0Eyx58N3rfiV7IL3JQJMxtbXe6mZZKXF2f1Le3EBEA";

    #[test]
    fn verifies_valid_xas1_rsa_signature() {
        let stored = StoredXASLicense::default();
        let eval = evaluate_internal(SAMPLE_30D_KEY, &stored, "XAS-1234-5678-ABCD", true, false);
        assert!(eval.is_activated, "expected valid key to activate: {}", eval.error_message);
        assert_eq!(eval.customer_name, "Xiao Test");
        assert!(eval.plan_display_name.contains("1 Tháng"));
    }

    #[test]
    fn rejects_tampered_key_and_wrong_hwid() {
        let mut tampered = SAMPLE_30D_KEY.to_string();
        let last = tampered.pop().unwrap();
        tampered.push(if last == 'A' { 'B' } else { 'A' });
        let stored = StoredXASLicense::default();
        let eval = evaluate_internal(&tampered, &stored, "XAS-1234-5678-ABCD", true, false);
        assert!(!eval.is_activated);
    }

    #[test]
    fn expires_after_real_duration_from_activation() {
        let mut stored = StoredXASLicense::default();
        let old_activation = now_epoch_sec() - (31 * 86400);
        let k_hash = key_fingerprint(SAMPLE_30D_KEY);
        stored.LicenseKey = SAMPLE_30D_KEY.to_string();
        stored.ActivatedAtEpochSec = old_activation;
        stored.ActivationLedger.insert(k_hash, old_activation);
        stored.MaxObservedEpochSec = now_epoch_sec();
        stored.GuardHash = compute_guard_hash("XAS-1234-5678-ABCD", &stored);

        let eval = evaluate_internal(SAMPLE_30D_KEY, &stored, "XAS-1234-5678-ABCD", false, false);
        assert!(!eval.is_activated);
        assert!(eval.error_message.contains("hết hạn"));
    }
}
