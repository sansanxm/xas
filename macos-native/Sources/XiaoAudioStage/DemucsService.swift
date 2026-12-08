import Foundation
import AppKit

struct VocalSeparationOutput: Sendable {
    let instrumentalPath: String
    let vocalsPath: String?
    let cached: Bool
}

enum DemucsError: LocalizedError {
    case engineNotFound
    case scriptNotFound
    case inputMissing(String)
    case processFailed(String)
    case noOutput

    var errorDescription: String? {
        switch self {
        case .engineNotFound:
            return "Không tìm thấy Python AI Engine (engine_env/bin/python3)."
        case .scriptNotFound:
            return "Không tìm thấy script separate_worker.py."
        case .inputMissing(let p):
            return "Không tìm thấy file âm thanh gốc: \(p)"
        case .processFailed(let msg):
            return "Lỗi tách Vocal: \(msg)"
        case .noOutput:
            return "AI không xuất ra file Instrumental."
        }
    }
}

final class DemucsService: Sendable {
    static let shared = DemucsService()

    var defaultOutputDir: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent("Library/Application Support/com.xiao.audiostage/vocal_separation_cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    func resolveOutputDir(customDir: String) -> String {
        let trimmed = customDir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let url = URL(fileURLWithPath: trimmed)
            if FileManager.default.fileExists(atPath: trimmed) ||
                (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil {
                return trimmed
            }
        }
        return defaultOutputDir
    }

    private func findPythonWorker() -> String? {
        let candidates = [
            "/Volumes/MAC DATA/Study App/development/sound/Soundux/engine_env/bin/python3",
            Bundle.main.resourceURL?.appendingPathComponent("engine_env/bin/python3").path ?? ""
        ]
        return candidates.first { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
    }

    private func findWorkerScript() -> String? {
        let candidates = [
            "/Volumes/MAC DATA/Study App/development/sound/Soundux/engine_env/separate_worker.py",
            Bundle.main.resourceURL?.appendingPathComponent("engine_env/separate_worker.py").path ?? ""
        ]
        return candidates.first { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
    }

    func separateVocals(audioPath: String, trackName: String, customDir: String) async throws -> VocalSeparationOutput {
        guard FileManager.default.fileExists(atPath: audioPath) else {
            throw DemucsError.inputMissing(audioPath)
        }

        let targetDir = resolveOutputDir(customDir: customDir)
        let targetURL = URL(fileURLWithPath: targetDir)
        try? FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)

        let sanitized = trackName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[/\\?%*:|"<>]"#, with: "_", options: .regularExpression)
        let stem = sanitized.isEmpty ? URL(fileURLWithPath: audioPath).deletingPathExtension().lastPathComponent : sanitized

        let instPrimary = targetURL.appendingPathComponent("\(stem)_Instrument.wav")
        let vocPrimary = targetURL.appendingPathComponent("\(stem)_Vocal.wav")

        if FileManager.default.fileExists(atPath: instPrimary.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: instPrimary.path),
           let size = attrs[.size] as? UInt64, size > 1000 {
            return VocalSeparationOutput(
                instrumentalPath: instPrimary.path,
                vocalsPath: FileManager.default.fileExists(atPath: vocPrimary.path) ? vocPrimary.path : nil,
                cached: true
            )
        }

        guard let pythonBin = findPythonWorker() else { throw DemucsError.engineNotFound }
        guard let scriptPath = findWorkerScript() else { throw DemucsError.scriptNotFound }

        // Copy to temp file with clean stem name so separate_worker.py names output <stem>_Instrument.wav
        let ext = URL(fileURLWithPath: audioPath).pathExtension
        let tempDir = FileManager.default.temporaryDirectory
        let tempInput = tempDir.appendingPathComponent("\(stem).\(ext.isEmpty ? "wav" : ext)")
        try? FileManager.default.removeItem(at: tempInput)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: audioPath), to: tempInput)

        defer {
            try? FileManager.default.removeItem(at: tempInput)
        }

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: pythonBin)
            process.arguments = [scriptPath, tempInput.path, targetDir, "htdemucs"]

            var env = ProcessInfo.processInfo.environment
            let ffmpegDir = "/Volumes/MAC DATA/Study App/development/sound/Soundux/bin"
            if FileManager.default.fileExists(atPath: ffmpegDir) {
                let currentPath = env["PATH"] ?? "/usr/bin:/bin"
                env["PATH"] = "\(ffmpegDir):\(currentPath)"
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            try process.run()
            process.waitUntilExit()

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let stdout = String(data: outData, encoding: .utf8) ?? ""
            let stderr = String(data: errData, encoding: .utf8) ?? ""

            guard process.terminationStatus == 0 else {
                throw DemucsError.processFailed(stderr.isEmpty ? stdout : stderr)
            }

            // Parse last JSON line
            for line in stdout.split(separator: "\n").reversed() {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("{") && trimmed.hasSuffix("}"),
                   let data = trimmed.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let ok = obj["success"] as? Bool, ok,
                       let inst = obj["instrumental_path"] as? String {
                        let voc = obj["vocals_path"] as? String
                        return VocalSeparationOutput(instrumentalPath: inst, vocalsPath: voc, cached: false)
                    } else if let errMsg = obj["error"] as? String {
                        throw DemucsError.processFailed(errMsg)
                    }
                }
            }

            if FileManager.default.fileExists(atPath: instPrimary.path) {
                return VocalSeparationOutput(
                    instrumentalPath: instPrimary.path,
                    vocalsPath: FileManager.default.fileExists(atPath: vocPrimary.path) ? vocPrimary.path : nil,
                    cached: false
                )
            }

            throw DemucsError.noOutput
        }.value
    }

    @MainActor
    func openDirectory(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Chọn thư mục"
        panel.message = "Chọn thư mục lưu nhạc đã tách lời (Instrument & Vocal)"
        if panel.runModal() == .OK, let url = panel.url {
            return url.path
        }
        return nil
    }
}
