import Foundation
import Security
import CryptoKit
import AppKit

public struct XASLicensePayload: Codable {
    public var CustomerName: String = ""
    public var HardwareId: String = "ANY"
    public var PlanCode: String = "PERPETUAL" // "MONTH", "YEAR", "PERPETUAL"
    public var DurationDays: Int = 0          // 30 = 1 tháng, 365 = 1 năm, 0 = Vĩnh viễn
    public var IssuedAt: String = ""
}

public struct StoredXASLicense: Codable {
    public var LicenseKey: String = ""
    public var ActivatedAtEpochSec: Int64 = 0
    public var MaxObservedEpochSec: Int64 = 0
    public var ActivationLedger: [String: Int64] = [:] // KeyHash -> first ActivatedAtEpochSec
    public var GuardHash: String = ""
}

public struct XASLicenseEvaluation: Sendable {
    public var isActivated: Bool
    public var statusTitle: String
    public var statusDetail: String
    public var customerName: String
    public var planDisplayName: String
    public var expiresDisplay: String
    public var hardwareId: String
    public var errorMessage: String
}

public final class LicenseManager: @unchecked Sendable {
    public static let shared = LicenseManager()
    public static let freeMaxRow1Tracks: Int = 3

    // Owner & Payment Contact Info (Xiao System)
    public static let ownerName = "Xiao System"
    public static let ownerPhone = "0971986343"
    public static let ownerEmail = "seosanxm@gmail.com"

    // RSA-2048 Public Key ONLY (PKCS#1 DER, Base64). Private key NEVER included in client app.
    private static let rsaPublicKeyDerB64 =
        "MIIBCgKCAQEA2FyAK9x4VsM97KyXD3wRB/L6ZhuidUb8ZRujtnVtbPpTttorVULTO+ccG9CLdIaPSbwf3PrQ+wXdFx0CeXrUKpIk56dE9oCfkbOSEaEq2yg98G0xGzP1SUUwROeH1RYTxmAoG0xlDjB837kUWfU46at9oHAThrqmCMj1dtz86npY9tX4KgpvseYseSQ+Z6M3gtbj5e5jR70HoWI7Ujznmmz5Fc1/awq0GV6NPS1psUOyC1Pf7N8L0BVVrQu5WlXxSwV+lMBzq6KBKn5ZMk0QqNOaNUkNggGtkYheXU1ts7F6OhS6pS6n+bCvqN6RpSbgxfhNttYBVRX1kic+VAoRrwIDAQAB"

    private let cachedHardwareId: String
    private let licenseFileURL: URL
    private let lock = NSLock()

    private init() {
        self.cachedHardwareId = LicenseManager.computeMacHardwareId()
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiao.audiostage.native", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.licenseFileURL = appSupport.appendingPathComponent("license.json")
    }

    public func getHardwareId() -> String {
        cachedHardwareId
    }

    public func loadCurrentEvaluation() -> XASLicenseEvaluation {
        lock.lock()
        defer { lock.unlock() }
        let stored = readStoredFile()
        return evaluateInternal(rawKey: stored.LicenseKey, stored: stored, isActivatingNewKey: false, persistClockUpdate: true)
    }

    public func getStoredKey() -> String {
        lock.lock()
        defer { lock.unlock() }
        return readStoredFile().LicenseKey
    }

    public func activate(licenseKey: String) -> (ok: Bool, message: String, evaluation: XASLicenseEvaluation) {
        lock.lock()
        defer { lock.unlock() }

        let cleaned = LicenseManager.cleanKeyString(licenseKey)
        var stored = readStoredFile()
        guard !cleaned.isEmpty else {
            let cur = evaluateInternal(rawKey: stored.LicenseKey, stored: stored, isActivatingNewKey: false, persistClockUpdate: false)
            return (false, "Vui lòng dán Mã kích hoạt bản quyền (XAS1...).", cur)
        }

        // First validate key signature, HWID, anti-rollback, and whether this key had previously expired on this machine
        let checkEval = evaluateInternal(rawKey: cleaned, stored: stored, isActivatingNewKey: true, persistClockUpdate: false)
        if !checkEval.isActivated {
            return (false, checkEval.errorMessage.isEmpty ? "Mã kích hoạt không hợp lệ." : checkEval.errorMessage, checkEval)
        }

        let nowSec = Int64(Date().timeIntervalSince1970)
        let kHash = LicenseManager.keyFingerprint(cleaned)
        let firstActivationEpoch = stored.ActivationLedger[kHash] ?? nowSec

        stored.LicenseKey = cleaned
        stored.ActivatedAtEpochSec = firstActivationEpoch
        stored.ActivationLedger[kHash] = firstActivationEpoch
        if nowSec > stored.MaxObservedEpochSec {
            stored.MaxObservedEpochSec = nowSec
        }
        stored.GuardHash = computeGuardHash(for: stored)
        writeStoredFile(stored)

        let finalEval = evaluateInternal(rawKey: cleaned, stored: stored, isActivatingNewKey: false, persistClockUpdate: false)
        return (true, "Kích hoạt bản quyền thành công cho: \(finalEval.customerName)!", finalEval)
    }

    public func deactivate() -> XASLicenseEvaluation {
        lock.lock()
        defer { lock.unlock() }
        var stored = readStoredFile()
        stored.LicenseKey = ""
        stored.ActivatedAtEpochSec = 0
        let nowSec = Int64(Date().timeIntervalSince1970)
        if nowSec > stored.MaxObservedEpochSec {
            stored.MaxObservedEpochSec = nowSec
        }
        stored.GuardHash = computeGuardHash(for: stored)
        writeStoredFile(stored)
        return evaluateInternal(rawKey: "", stored: stored, isActivatingNewKey: false, persistClockUpdate: false)
    }

    // MARK: - Internal Verification

    private func evaluateInternal(
        rawKey: String,
        stored: StoredXASLicense,
        isActivatingNewKey: Bool,
        persistClockUpdate: Bool
    ) -> XASLicenseEvaluation {
        let hwid = cachedHardwareId
        let cleaned = LicenseManager.cleanKeyString(rawKey)

        let freeDefault = XASLicenseEvaluation(
            isActivated: false,
            statusTitle: "Bản Miễn phí (Tối đa 3 bài ở Hàng 1)",
            statusDetail: "Dùng miễn phí tối đa 3 bài nhạc ở Hàng 1. Kích hoạt bản quyền để mở khóa toàn bộ 4 hàng phím tắt (40 bài/set).",
            customerName: "",
            planDisplayName: "Miễn phí",
            expiresDisplay: "Giới hạn 3 bài (Hàng 1)",
            hardwareId: hwid,
            errorMessage: ""
        )

        guard !cleaned.isEmpty else {
            return freeDefault
        }

        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == "XAS1" else {
            var r = freeDefault
            r.errorMessage = "Định dạng mã bản quyền không đúng chuẩn XAS1."
            return r
        }

        let payloadB64Url = parts[1]
        let sigB64Url = parts[2]

        guard let payloadData = LicenseManager.base64UrlDecode(payloadB64Url),
              let sigData = LicenseManager.base64UrlDecode(sigB64Url) else {
            var r = freeDefault
            r.errorMessage = "Mã kích hoạt bị thiếu ký tự hoặc hỏng dữ liệu Base64."
            return r
        }

        let signedBytes = Data(payloadB64Url.utf8)
        guard LicenseManager.verifyRsaSignature(message: signedBytes, signature: sigData) else {
            var r = freeDefault
            r.errorMessage = "Chữ ký số RSA-2048 không hợp lệ (mã đã bị chỉnh sửa hoặc không do Xiao System cấp)."
            return r
        }

        guard let payload = try? JSONDecoder().decode(XASLicensePayload.self, from: payloadData) else {
            var r = freeDefault
            r.errorMessage = "Không đọc được thông tin gói bản quyền."
            return r
        }

        let targetHw = payload.HardwareId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if targetHw != "ANY" && targetHw != hwid.uppercased() {
            var r = freeDefault
            r.errorMessage = "Mã bản quyền này được cấp riêng cho máy [\(targetHw)], không khớp với mã máy hiện tại [\(hwid)]."
            return r
        }

        let days = max(0, payload.DurationDays)
        let isPerpetual = days == 0 || payload.PlanCode.uppercased() == "PERPETUAL"
        let nowSec = Int64(Date().timeIntervalSince1970)

        // Integrity check if stored clock/ledger data already exists
        if stored.MaxObservedEpochSec > 0 || stored.ActivatedAtEpochSec > 0 || !stored.ActivationLedger.isEmpty {
            let expectedGuard = computeGuardHash(for: stored)
            if stored.GuardHash != expectedGuard {
                var r = freeDefault
                r.statusTitle = "Tạm khóa bản quyền (Lỗi toàn vẹn dữ liệu)"
                r.errorMessage = "Dữ liệu bản quyền bị chỉnh sửa trái phép. Vui lòng kích hoạt lại."
                return r
            }
            if nowSec + 43200 < stored.MaxObservedEpochSec {
                var r = freeDefault
                r.statusTitle = "Tạm khóa bản quyền (Sai lệch đồng hồ)"
                r.errorMessage = "Phát hiện đồng hồ hệ thống bị lùi về quá khứ. Vui lòng chỉnh lại đúng ngày giờ hiện tại."
                return r
            }
        }

        var expiresDisplay = "Vĩnh viễn"
        if !isPerpetual {
            let kHash = LicenseManager.keyFingerprint(cleaned)
            let activatedEpoch: Int64
            if let existing = stored.ActivationLedger[kHash], existing > 0 {
                activatedEpoch = existing
            } else if !isActivatingNewKey && stored.ActivatedAtEpochSec > 0 {
                activatedEpoch = stored.ActivatedAtEpochSec
            } else {
                activatedEpoch = nowSec
            }

            let expiresEpoch = activatedEpoch + Int64(days) * 86400
            if nowSec >= expiresEpoch {
                let expDateStr = LicenseManager.formatDateTime(epochSec: expiresEpoch)
                var r = freeDefault
                r.statusTitle = "Đã hết hạn (\(expDateStr)) — Giới hạn 3 bài"
                r.statusDetail = "Gói bản quyền \(days) ngày của \(payload.CustomerName) đã hết hạn vào \(expDateStr)."
                r.errorMessage = "Mã bản quyền đã hết hạn vào \(expDateStr). Vui lòng liên hệ Xiao System để gia hạn."
                return r
            }

            if persistClockUpdate && (nowSec > stored.MaxObservedEpochSec || stored.ActivationLedger[kHash] == nil) {
                var updated = stored
                if updated.ActivationLedger[kHash] == nil {
                    updated.ActivationLedger[kHash] = activatedEpoch
                }
                if updated.ActivatedAtEpochSec == 0 {
                    updated.ActivatedAtEpochSec = activatedEpoch
                }
                if nowSec > updated.MaxObservedEpochSec {
                    updated.MaxObservedEpochSec = nowSec
                }
                updated.GuardHash = computeGuardHash(for: updated)
                writeStoredFile(updated)
            }

            let remainingSec = max(0, expiresEpoch - nowSec)
            let remDays = remainingSec / 86400
            let remHours = (remainingSec % 86400) / 3600
            let expStr = LicenseManager.formatDateTime(epochSec: expiresEpoch)
            expiresDisplay = "Còn \(remDays) ngày \(remHours) giờ (đến \(expStr))"
        }

        let planLabel: String
        switch payload.PlanCode.uppercased() {
        case "MONTH": planLabel = "Gói 1 Tháng (30 ngày)"
        case "YEAR":  planLabel = "Gói 1 Năm (365 ngày)"
        default:      planLabel = "Gói Vĩnh viễn (Pro)"
        }

        let cust = payload.CustomerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Khách hàng Pro"
            : payload.CustomerName.trimmingCharacters(in: .whitespacesAndNewlines)

        return XASLicenseEvaluation(
            isActivated: true,
            statusTitle: "Bản quyền Pro • \(cust)",
            statusDetail: "\(planLabel) • Thời hạn: \(expiresDisplay)",
            customerName: cust,
            planDisplayName: planLabel,
            expiresDisplay: expiresDisplay,
            hardwareId: hwid,
            errorMessage: ""
        )
    }

    // MARK: - Storage & Guard

    private func computeGuardHash(for s: StoredXASLicense) -> String {
        let ledgerPart = s.ActivationLedger
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")
        let raw = "XAS_CLOCK_GUARD_V1|\(cachedHardwareId)|\(s.LicenseKey)|\(s.ActivatedAtEpochSec)|\(s.MaxObservedEpochSec)|\(ledgerPart)"
        return LicenseManager.sha256Hex(raw)
    }

    private func readStoredFile() -> StoredXASLicense {
        guard let data = try? Data(contentsOf: licenseFileURL),
              let parsed = try? JSONDecoder().decode(StoredXASLicense.self, from: data) else {
            return StoredXASLicense()
        }
        return parsed
    }

    private func writeStoredFile(_ s: StoredXASLicense) {
        if let data = try? JSONEncoder().encode(s) {
            try? data.write(to: licenseFileURL, options: .atomic)
        }
    }

    // MARK: - Crypto & Helpers

    public static func cleanKeyString(_ raw: String) -> String {
        raw.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) && scalar != "\"" && scalar != "'"
        }.map(String.init).joined()
    }

    private static func keyFingerprint(_ cleanedKey: String) -> String {
        String(sha256Hex(cleanedKey).prefix(16))
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func base64UrlDecode(_ str: String) -> Data? {
        var b64 = str.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: b64)
    }

    private static func verifyRsaSignature(message: Data, signature: Data) -> Bool {
        guard let keyData = Data(base64Encoded: rsaPublicKeyDerB64) else { return false }
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: 2048
        ]
        var err: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(keyData as CFData, attrs as CFDictionary, &err) else {
            return false
        }
        return SecKeyVerifySignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            message as CFData,
            signature as CFData,
            &err
        )
    }

    private static func computeMacHardwareId() -> String {
        let out = runIoRegOutput()
        var uuid = ""
        var serial = ""
        for line in out.components(separatedBy: .newlines) {
            if line.contains("\"IOPlatformUUID\"") {
                uuid = line.split(separator: "\"").last.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } else if line.contains("\"IOPlatformSerialNumber\"") {
                serial = line.split(separator: "\"").last.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        }
        if uuid.isEmpty && serial.isEmpty {
            uuid = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        }
        let digest = sha256Hex("XAS_HW_V1|MAC|\(uuid.uppercased())|\(serial.uppercased())").uppercased()
        let c = Array(digest)
        return "XAS-\(String(c[0..<4]))-\(String(c[4..<8]))-\(String(c[8..<12]))"
    }

    private static func runIoRegOutput() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-rd1", "-c", "IOPlatformExpertDevice"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private static func formatDateTime(epochSec: Int64) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.dateFormat = "dd/MM/yyyy HH:mm"
        return df.string(from: Date(timeIntervalSince1970: TimeInterval(epochSec)))
    }
}
