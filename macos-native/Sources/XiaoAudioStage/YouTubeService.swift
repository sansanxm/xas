import Foundation
import AVFoundation

struct YouTubeDownloadResult: Sendable {
    let videoId: String
    let title: String
    let localFilePath: String
    let sourceURL: String
}

enum YouTubeError: LocalizedError {
    case invalidURL(String)
    case ytDlpDownloadFailed(String)
    case extractionFailed(String)
    case unsupportedAudioFormat(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Link YouTube không hợp lệ: \(url)"
        case .ytDlpDownloadFailed(let msg):
            return "Không tải được bộ rút trích yt-dlp: \(msg)"
        case .extractionFailed(let msg):
            return "Lỗi lấy âm thanh từ YouTube: \(msg)"
        case .unsupportedAudioFormat(let msg):
            return "Định dạng âm thanh không tương thích: \(msg)"
        }
    }
}

actor YouTubeService {
    static let shared = YouTubeService()

    private let appSupportDir: URL
    private let binDir: URL
    private let cacheDir: URL
    private var installTask: Task<String, Error>? = nil

    private init() {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiao.audiostage.native", isDirectory: true)
        self.appSupportDir = base
        self.binDir = base.appendingPathComponent("bin", isDirectory: true)
        self.cacheDir = base.appendingPathComponent("youtube_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    // MARK: - URL Parsing & Validation

    static func isYouTubeURL(_ url: URL) -> Bool {
        extractVideoId(from: url.absoluteString) != nil
    }

    static func parseURLList(from rawText: String) -> [String] {
        let tokens = rawText
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,;\"'<>")) }
            .filter { !$0.isEmpty }
        var seen: Set<String> = []
        var valid: [String] = []
        for token in tokens {
            if extractVideoId(from: token) != nil && !seen.contains(token) {
                seen.insert(token)
                valid.append(token)
            }
        }
        return valid
    }

    static func extractVideoId(from rawUrl: String) -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased() else {
            return nil
        }

        let allowedHosts: Set<String> = [
            "youtube.com", "www.youtube.com", "m.youtube.com",
            "music.youtube.com", "youtu.be", "www.youtu.be"
        ]
        guard allowedHosts.contains(host) else { return nil }

        if host.contains("youtu.be") {
            let parts = url.pathComponents.filter { $0 != "/" }
            if let first = parts.first, isValidVideoId(first) {
                return first
            }
            return nil
        }

        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           isValidVideoId(v) {
            return v
        }

        let pathParts = url.pathComponents.filter { $0 != "/" }
        if pathParts.count >= 2 && ["shorts", "live", "embed", "v"].contains(pathParts[0]) {
            if isValidVideoId(pathParts[1]) {
                return pathParts[1]
            }
        }
        return nil
    }

    private static func isValidVideoId(_ candidate: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return candidate.count >= 8 && candidate.count <= 16 &&
               candidate.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: - Binary Management

    private func findExistingYtDlp() -> String? {
        let candidates = [
            binDir.appendingPathComponent("yt-dlp").path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            "/usr/bin/yt-dlp"
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    private func findExistingFfmpeg() -> String? {
        let candidates = [
            binDir.appendingPathComponent("ffmpeg").path,
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    func ensureYtDlpBinary(onStatus: (@Sendable (String) -> Void)?) async throws -> String {
        if let existing = findExistingYtDlp() {
            return existing
        }

        if let inFlight = installTask {
            return try await inFlight.value
        }

        let targetURL = binDir.appendingPathComponent("yt-dlp")
        let tmpURL = binDir.appendingPathComponent("yt-dlp.tmp")
        let task = Task<String, Error> {
            onStatus?("Đang tải công cụ rút trích YouTube (yt-dlp) cho lần đầu...")
            let downloadURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
            var req = URLRequest(url: downloadURL)
            req.timeoutInterval = 90
            req.setValue("XiaoAudioStage-Mac", forHTTPHeaderField: "User-Agent")

            let (tempLocal, resp) = try await URLSession.shared.download(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw YouTubeError.ytDlpDownloadFailed("HTTP \(http.statusCode)")
            }

            let attrs = try FileManager.default.attributesOfItem(atPath: tempLocal.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 5_000_000 else {
                throw YouTubeError.ytDlpDownloadFailed("Tệp tải về bị lỗi dung lượng (\(size) bytes)")
            }

            try? FileManager.default.removeItem(at: tmpURL)
            try FileManager.default.moveItem(at: tempLocal, to: tmpURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmpURL.path)
            try? FileManager.default.removeItem(at: targetURL)
            try FileManager.default.moveItem(at: tmpURL, to: targetURL)

            // Strip any quarantine attribute if inherited
            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-d", "com.apple.quarantine", targetURL.path]
            try? xattr.run()
            xattr.waitUntilExit()

            return targetURL.path
        }

        installTask = task
        defer { installTask = nil }
        return try await task.value
    }

    // MARK: - Download & Cache Audio

    func downloadAudioTrack(
        urlString: String,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> YouTubeDownloadResult {
        guard let videoId = Self.extractVideoId(from: urlString) else {
            throw YouTubeError.invalidURL(urlString)
        }

        let canonicalURL = "https://www.youtube.com/watch?v=\(videoId)"

        // 1. Instant Cache Hit Check (.m4a already downloaded & readable)
        let cachedM4a = cacheDir.appendingPathComponent("\(videoId).m4a")
        if FileManager.default.fileExists(atPath: cachedM4a.path),
           (try? AVAudioFile(forReading: cachedM4a)) != nil {
            onStatus?("Đang đọc từ bộ nhớ đệm YouTube...")
            let title = await fetchOEmbedTitle(for: canonicalURL) ?? "YouTube Audio (\(videoId))"
            return YouTubeDownloadResult(
                videoId: videoId,
                title: title,
                localFilePath: cachedM4a.path,
                sourceURL: canonicalURL
            )
        }

        // 2. Ensure yt-dlp binary exists
        let ytDlpPath = try await ensureYtDlpBinary(onStatus: onStatus)

        // 3. Extract native M4A audio stream (--no-playlist avoids accidental playlist hang)
        onStatus?("Đang tải âm thanh từ YouTube...")
        let outputTemplate = cacheDir.appendingPathComponent("%(id)s.%(ext)s").path

        let procResult = try await runProcess(
            executable: ytDlpPath,
            arguments: [
                "--no-playlist",
                "--no-warnings",
                "--no-part",
                "--socket-timeout", "20",
                "-f", "140/bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio[ext=mp4]/bestaudio",
                "--print", "after_move:filepath",
                "--print", "title",
                "-o", outputTemplate,
                canonicalURL
            ],
            timeoutSeconds: 120
        )

        guard procResult.exitCode == 0 else {
            let reason = Self.extractCleanError(from: procResult.stderr)
            throw YouTubeError.extractionFailed(reason)
        }

        let lines = procResult.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Note: yt-dlp prints in --print order OR title then after_move:filepath
        var downloadedPath: String? = nil
        var videoTitle: String? = nil
        for line in lines {
            if line.hasPrefix("/") && FileManager.default.fileExists(atPath: line) {
                downloadedPath = line
            } else if videoTitle == nil {
                videoTitle = line
            }
        }

        if downloadedPath == nil && FileManager.default.fileExists(atPath: cachedM4a.path) {
            downloadedPath = cachedM4a.path
        }

        guard var finalPath = downloadedPath, FileManager.default.fileExists(atPath: finalPath) else {
            throw YouTubeError.extractionFailed("Không tìm thấy tệp âm thanh sau khi tải.")
        }

        // 4. Verify macOS AVAudioFile readability; convert via ffmpeg if rare WebM/Opus stream
        let finalURL = URL(fileURLWithPath: finalPath)
        if (try? AVAudioFile(forReading: finalURL)) == nil {
            if let ffmpeg = findExistingFfmpeg() {
                onStatus?("Đang chuyển đổi sang M4A chuẩn...")
                let convertedURL = cacheDir.appendingPathComponent("\(videoId).m4a")
                let conv = try await runProcess(
                    executable: ffmpeg,
                    arguments: ["-y", "-i", finalPath, "-vn", "-c:a", "aac", "-b:a", "192k", convertedURL.path],
                    timeoutSeconds: 90
                )
                if conv.exitCode == 0, (try? AVAudioFile(forReading: convertedURL)) != nil {
                    try? FileManager.default.removeItem(at: finalURL)
                    finalPath = convertedURL.path
                } else {
                    throw YouTubeError.unsupportedAudioFormat("Không thể giải mã luồng âm thanh này.")
                }
            } else {
                throw YouTubeError.unsupportedAudioFormat("Video này chỉ có định dạng WebM/Opus không hỗ trợ phát trực tiếp.")
            }
        }

        let resolvedTitle: String
        if let vt = videoTitle, !vt.isEmpty {
            resolvedTitle = vt
        } else if let oembed = await fetchOEmbedTitle(for: canonicalURL), !oembed.isEmpty {
            resolvedTitle = oembed
        } else {
            resolvedTitle = "YouTube Audio (\(videoId))"
        }

        return YouTubeDownloadResult(
            videoId: videoId,
            title: resolvedTitle,
            localFilePath: finalPath,
            sourceURL: canonicalURL
        )
    }

    // MARK: - Helpers

    private func fetchOEmbedTitle(for canonicalURL: String) async -> String? {
        guard var comps = URLComponents(string: "https://www.youtube.com/oembed") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "url", value: canonicalURL),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String else {
            return nil
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: Double
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let lock = NSLock()
                var finished = false
                let timeoutWork = DispatchWorkItem {
                    lock.lock()
                    let alreadyDone = finished
                    if !alreadyDone && proc.isRunning {
                        proc.terminate()
                    }
                    lock.unlock()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWork)

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    timeoutWork.cancel()

                    lock.lock()
                    finished = true
                    lock.unlock()

                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, outStr, errStr))
                } catch {
                    timeoutWork.cancel()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func extractCleanError(from stderr: String) -> String {
        let lines = stderr.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let errLine = lines.last(where: { $0.contains("ERROR:") }) {
            return errLine.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces)
        }
        return lines.last(where: { !$0.isEmpty }) ?? "Không rõ nguyên nhân (hết thời gian chờ hoặc mất kết nối)."
    }
}
