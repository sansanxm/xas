import Foundation
import CryptoKit
import AppKit

struct UpdateManifest: Codable, Sendable {
    var version: String = ""
    var release_date: String = ""
    var notes: String = ""
    var mac_zip_url: String = ""
    var mac_sha256: String = ""
    var win_setup_url: String = ""
    var win_sha256: String = ""
    var release_page_url: String = ""

    enum CodingKeys: String, CodingKey {
        case version, release_date, notes
        case mac_zip_url, mac_sha256
        case win_setup_url, win_sha256
        case release_page_url
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        release_date = try c.decodeIfPresent(String.self, forKey: .release_date) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        mac_zip_url = try c.decodeIfPresent(String.self, forKey: .mac_zip_url) ?? ""
        mac_sha256 = try c.decodeIfPresent(String.self, forKey: .mac_sha256) ?? ""
        win_setup_url = try c.decodeIfPresent(String.self, forKey: .win_setup_url) ?? ""
        win_sha256 = try c.decodeIfPresent(String.self, forKey: .win_sha256) ?? ""
        release_page_url = try c.decodeIfPresent(String.self, forKey: .release_page_url) ?? ""
    }
}

enum UpdateError: LocalizedError {
    case invalidURL
    case network(String)
    case manifestNotFound
    case invalidManifest
    case downloadFailed(String)
    case invalidZipFile
    case sha256Mismatch
    case notRunningFromAppBundle

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Đường dẫn cập nhật không hợp lệ."
        case .network(let msg):
            return "Không thể kết nối GitHub: \(msg)"
        case .manifestNotFound:
            return "Chưa tìm thấy bản phát hành nào trên GitHub (sansanxm/xas)."
        case .invalidManifest:
            return "Tệp version.json trên GitHub chưa đúng định dạng."
        case .downloadFailed(let msg):
            return "Lỗi tải gói cập nhật: \(msg)"
        case .invalidZipFile:
            return "Tệp tải về không phải gói nén macOS (.zip) hợp lệ."
        case .sha256Mismatch:
            return "Mã kiểm tra toàn vẹn SHA-256 không khớp (gói tải về có thể bị lỗi)."
        case .notRunningFromAppBundle:
            return "Chỉ hỗ trợ tự cập nhật khi đang chạy từ tệp Xiao Audio Stage.app."
        }
    }
}

private final class ZipDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onProgress: (@Sendable (Double) -> Void)?
    var continuation: CheckedContinuation<URL, Error>?

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress?(p)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
            continuation?.resume(throwing: UpdateError.downloadFailed("HTTP \(http.statusCode)"))
            continuation = nil
            return
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("xas_dl_\(UUID().uuidString).zip")
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            continuation?.resume(returning: dest)
        } catch {
            continuation?.resume(throwing: UpdateError.downloadFailed(error.localizedDescription))
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            continuation?.resume(throwing: UpdateError.downloadFailed(error.localizedDescription))
            continuation = nil
        }
    }
}

enum UpdateManager {
    static let repoSlug = "sansanxm/xas"
    static let defaultManifestUrl = "https://raw.githubusercontent.com/\(repoSlug)/main/version.json"
    static let releasesApiUrl = "https://api.github.com/repos/\(repoSlug)/releases/latest"
    static let releasesPageUrl = "https://github.com/\(repoSlug)/releases"

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "2.0.0"
    }

    static func compareVersions(_ vA: String, _ vB: String) -> Int {
        let a = parseVersionParts(vA)
        let b = parseVersionParts(vB)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let pa = i < a.count ? a[i] : 0
            let pb = i < b.count ? b[i] : 0
            if pa != pb { return pa > pb ? 1 : -1 }
        }
        return 0
    }

    static func isNewerThanCurrent(_ remoteVersion: String) -> Bool {
        let trimmed = remoteVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return compareVersions(trimmed, currentVersion) > 0
    }

    private static func parseVersionParts(_ raw: String) -> [Int] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s.split(separator: ".").map { max(0, Int($0.trimmingCharacters(in: .whitespaces)) ?? 0) }
    }

    static func fetchManifest() async throws -> UpdateManifest {
        let bust = "\(defaultManifestUrl)?t=\(Int(Date().timeIntervalSince1970))"
        guard let url = URL(string: bust) else { throw UpdateError.invalidURL }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        req.setValue("XiaoAudioStage/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        var cachedManifest: UpdateManifest? = nil
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
                if !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cachedManifest = manifest
                    if isNewerThanCurrent(manifest.version) {
                        return manifest
                    }
                }
            }
        } catch {
            // Fall through to GitHub Releases API fallback
        }

        if let apiManifest = try? await fetchFromGitHubReleasesAPI() {
            if let cm = cachedManifest, compareVersions(cm.version, apiManifest.version) >= 0 {
                return cm
            }
            return apiManifest
        }
        if let cm = cachedManifest {
            return cm
        }
        return try await fetchFromGitHubReleasesAPI()
    }

    private static func fetchFromGitHubReleasesAPI() async throws -> UpdateManifest {
        guard let url = URL(string: releasesApiUrl) else { throw UpdateError.invalidURL }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        req.setValue("XiaoAudioStage/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw UpdateError.network(error.localizedDescription)
        }

        if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
            throw UpdateError.manifestNotFound
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw UpdateError.invalidManifest
        }

        var manifest = UpdateManifest()
        manifest.version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        manifest.notes = (json["body"] as? String) ?? ""
        manifest.release_page_url = (json["html_url"] as? String) ?? releasesPageUrl
        if let pub = json["published_at"] as? String {
            manifest.release_date = String(pub.prefix(10))
        }
        if let assets = json["assets"] as? [[String: Any]] {
            for asset in assets {
                let name = (asset["name"] as? String ?? "").lowercased()
                let dlUrl = asset["browser_download_url"] as? String ?? ""
                if name.hasSuffix(".zip") && (name.contains("mac") || name.contains("xiao")) {
                    manifest.mac_zip_url = dlUrl
                } else if (name.hasSuffix(".exe") || name.hasSuffix(".msi")) && manifest.win_setup_url.isEmpty {
                    manifest.win_setup_url = dlUrl
                }
            }
        }
        return manifest
    }

    static func downloadVerifiedZip(
        url rawUrl: String,
        expectedSha256: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            throw UpdateError.invalidURL
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
        req.setValue("XiaoAudioStage/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let delegate = ZipDownloadDelegate()
        delegate.onProgress = onProgress
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)

        let localURL: URL = try await withCheckedThrowingContinuation { cont in
            delegate.continuation = cont
            let task = session.downloadTask(with: req)
            task.resume()
        }
        session.finishTasksAndInvalidate()

        let data = try Data(contentsOf: localURL, options: .mappedIfSafe)
        guard data.count >= 4096 else {
            try? FileManager.default.removeItem(at: localURL)
            throw UpdateError.invalidZipFile
        }

        let b0 = data[data.startIndex]
        let b1 = data[data.index(after: data.startIndex)]
        guard b0 == 0x50 && b1 == 0x4B else {
            try? FileManager.default.removeItem(at: localURL)
            throw UpdateError.invalidZipFile
        }

        let exp = expectedSha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !exp.isEmpty {
            let digest = SHA256.hash(data: data)
            let actual = digest.map { String(format: "%02x", $0) }.joined()
            guard actual.lowercased() == exp else {
                try? FileManager.default.removeItem(at: localURL)
                throw UpdateError.sha256Mismatch
            }
        }

        return localURL
    }

    @MainActor
    static func applySelfBundleUpdate(zipURL: URL) throws {
        let currentBundle = Bundle.main.bundlePath
        guard currentBundle.hasSuffix(".app") else {
            throw UpdateError.notRunningFromAppBundle
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let stageDir = (NSTemporaryDirectory() as NSString).appendingPathComponent("xas_stage_\(pid)")
        let scriptPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("xas_apply_\(pid).sh")

        let bundleName = (currentBundle as NSString).lastPathComponent
        let parentDir = (currentBundle as NSString).deletingLastPathComponent
        let targetDir: String
        if FileManager.default.isWritableFile(atPath: parentDir) {
            targetDir = parentDir
        } else {
            let userApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
            try? FileManager.default.createDirectory(atPath: userApps, withIntermediateDirectories: true)
            targetDir = userApps
        }
        let finalAppPath = (targetDir as NSString).appendingPathComponent(bundleName)

        let script = """
        #!/bin/zsh
        sleep 1.4
        rm -rf "\(stageDir)"
        mkdir -p "\(stageDir)"
        /usr/bin/ditto -x -k "\(zipURL.path)" "\(stageDir)"
        NEW_APP="$(find "\(stageDir)" -maxdepth 2 -name "*.app" | head -n 1)"
        if [[ -n "$NEW_APP" && -d "$NEW_APP" ]]; then
            rm -rf "\(finalAppPath)"
            mv "$NEW_APP" "\(finalAppPath)"
            xattr -dr com.apple.quarantine "\(finalAppPath)" >/dev/null 2>&1 || true
            open "\(finalAppPath)"
        fi
        rm -rf "\(stageDir)" "\(zipURL.path)" "$0"
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        _ = chmod(scriptPath, 0o755)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [scriptPath]
        try p.run()
        exit(0)
    }
}
