import Foundation
import AppKit
import UniformTypeIdentifiers

extension UTType {
    static var xasProject: UTType {
        if let exported = UTType("com.xiao.audiostage.xas") {
            return exported
        }
        return UTType(filenameExtension: "xas", conformingTo: .data) ?? .data
    }
}

struct XASPayload: Codable {
    var format: String
    var fileType: String
    var version: String
    var exportedAt: String
    var userSettings: XASUserSettings?
    var set: XASSetData
}

struct XASUserSettings: Codable {
    var triggerMode: String?
    var masterVolume: Double?
    var currentView: String?
}

struct XASSetData: Codable {
    var id: String
    var name: String
    var color: String?
    var notes: String?
    var defaultPlayMode: String?
    var defaultFadeOut: Double?
    var sounds: [XASSoundData]
}

struct XASSoundData: Codable {
    var id: String
    var row: Int?
    var col: Int?
    var name: String
    var hotkey: String?
    var playMode: String?
    var fadeIn: Double?
    var fadeOut: Double?
    var volume: Double?
    var loop: Bool?
    var duration: Double?
    var peaks: [Float]?
    var color: String?
    var audioBase64: String?
    var youtubeUrl: String?
    var eqGains: [Double]?
    var eqEnabled: Bool?
}

final class XASProjectManager: Sendable {
    static let shared = XASProjectManager()

    private var unpackedAudioDir: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiao.audiostage.native/xas_audio_cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    func saveSet(_ set: EventSet, settings: UserSettings, isSaveAs: Bool) -> URL? {
        let targetURL: URL
        if !isSaveAs, let existingPath = set.savedFilePath, !existingPath.isEmpty {
            targetURL = URL(fileURLWithPath: existingPath)
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.xasProject]
            panel.allowsOtherFileTypes = false
            panel.canCreateDirectories = true
            let cleanName = set.name
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"[/\\?%*:|"<>]"#, with: "_", options: .regularExpression)
            panel.nameFieldStringValue = (cleanName.isEmpty ? "SoundSet" : cleanName) + ".xas"
            panel.prompt = settings.language == .vi ? "Lưu tệp .xas" : "Save .xas"
            panel.title = isSaveAs
                ? (settings.language == .vi ? "Lưu thành tệp .xas mới" : "Save Set As .xas")
                : (settings.language == .vi ? "Lưu chương trình (.xas)" : "Save Set (.xas)")

            if let existing = set.savedFilePath, !existing.isEmpty {
                panel.directoryURL = URL(fileURLWithPath: existing).deletingLastPathComponent()
            }

            guard panel.runModal() == .OK, var chosen = panel.url else {
                return nil
            }
            if chosen.pathExtension.lowercased() != "xas" {
                chosen = chosen.appendingPathExtension("xas")
            }
            targetURL = chosen
        }

        do {
            try writeSet(set, settings: settings, to: targetURL)
            return targetURL
        } catch {
            print("Failed to save .xas: \(error)")
            return nil
        }
    }

    func writeSet(_ set: EventSet, settings: UserSettings, to url: URL) throws {
        var rowCounters: [Int: Int] = [:]
        let soundsData: [XASSoundData] = set.sounds.map { sound in
            let col = rowCounters[sound.row, default: 0]
            rowCounters[sound.row] = col + 1

            let hotkey = KeyboardRows.keyLabel(row: sound.row, index: col) ?? ""
            var base64String: String? = nil
            if let data = try? Data(contentsOf: URL(fileURLWithPath: sound.filePath)) {
                let ext = URL(fileURLWithPath: sound.filePath).pathExtension.lowercased()
                let mime: String
                switch ext {
                case "mp3": mime = "audio/mpeg"
                case "m4a", "mp4": mime = "audio/mp4"
                case "ogg": mime = "audio/ogg"
                case "flac": mime = "audio/flac"
                default: mime = "audio/wav"
                }
                base64String = "data:\(mime);base64," + data.base64EncodedString()
            }

            return XASSoundData(
                id: sound.id.uuidString,
                row: sound.row,
                col: col,
                name: sound.name,
                hotkey: hotkey,
                playMode: sound.playMode.rawValue,
                fadeIn: sound.fadeIn,
                fadeOut: sound.fadeOut,
                volume: sound.volume,
                loop: sound.loop,
                duration: sound.duration,
                peaks: sound.peaks,
                color: sound.colorHex,
                audioBase64: base64String,
                youtubeUrl: sound.youtubeUrl,
                eqGains: sound.eqGains,
                eqEnabled: sound.eqEnabled
            )
        }

        let payload = XASPayload(
            format: "XiaoAudioStage",
            fileType: "XiaoAudioStage_Set",
            version: "1.0",
            exportedAt: ISO8601DateFormatter().string(from: Date()),
            userSettings: XASUserSettings(
                triggerMode: settings.triggerMode == .singleClick ? "single" : "double",
                masterVolume: settings.masterVolume,
                currentView: settings.viewMode.rawValue
            ),
            set: XASSetData(
                id: set.id.uuidString,
                name: set.name,
                color: set.colorHex,
                notes: set.notes,
                defaultPlayMode: set.defaultPlayMode.rawValue,
                defaultFadeOut: set.defaultFadeOut,
                sounds: soundsData
            )
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try encoder.encode(payload)
        try jsonData.write(to: url, options: .atomic)
    }

    @MainActor
    func promptOpenXAS(lang: AppLanguage) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.xasProject]
        panel.allowsOtherFileTypes = false
        panel.title = lang == .vi ? "Mở tệp chương trình (.xas)" : "Open Set File (.xas)"
        panel.prompt = lang == .vi ? "Mở (.xas)" : "Open"

        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    func loadSet(from url: URL) throws -> (set: EventSet, userSettings: XASUserSettings?) {
        let data = try Data(contentsOf: url)
        let payload = try JSONDecoder().decode(XASPayload.self, from: data)

        let validFormat = payload.fileType == "XiaoAudioStage_Set" ||
                          payload.fileType == "StageCue_Set" ||
                          payload.format == "XiaoAudioStage" ||
                          payload.format == "StageCue"
        guard validFormat else {
            throw NSError(
                domain: "XAS",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Tệp không đúng định dạng .xas của Xiao Audio Stage."]
            )
        }

        var importedSounds: [SoundCue] = []
        for snd in payload.set.sounds {
            let cueId = UUID(uuidString: snd.id) ?? UUID()
            var localAudioPath = ""

            if let b64 = snd.audioBase64, !b64.isEmpty {
                let (ext, rawData) = decodeBase64Audio(b64)
                if let audioData = rawData {
                    let outFile = unpackedAudioDir.appendingPathComponent("\(cueId.uuidString).\(ext)")
                    try audioData.write(to: outFile, options: .atomic)
                    localAudioPath = outFile.path
                }
            }

            let duration = snd.duration ?? (!localAudioPath.isEmpty ? AudioEngineManager.probeDuration(filePath: localAudioPath) : 0)
            let cue = SoundCue(
                id: cueId,
                name: snd.name,
                filePath: localAudioPath,
                row: max(0, min(3, snd.row ?? 0)),
                colorHex: snd.color ?? payload.set.color ?? "#8B5CF6",
                playMode: PlayMode(rawValue: snd.playMode ?? "solo") ?? .solo,
                fadeIn: snd.fadeIn ?? 0.0,
                fadeOut: snd.fadeOut ?? 1.5,
                volume: snd.volume ?? 1.0,
                loop: snd.loop ?? false,
                duration: duration,
                peaks: snd.peaks ?? [],
                youtubeUrl: snd.youtubeUrl,
                eqGains: EQBands.normalized(snd.eqGains),
                eqEnabled: snd.eqEnabled ?? true
            )
            importedSounds.append(cue)
        }

        let setId = UUID(uuidString: payload.set.id) ?? UUID()
        let eventSet = EventSet(
            id: setId,
            name: payload.set.name,
            colorHex: payload.set.color ?? "#8B5CF6",
            defaultPlayMode: PlayMode(rawValue: payload.set.defaultPlayMode ?? "solo") ?? .solo,
            defaultFadeOut: payload.set.defaultFadeOut ?? 1.5,
            notes: payload.set.notes ?? "",
            sounds: importedSounds,
            savedFilePath: url.path
        )

        return (eventSet, payload.userSettings)
    }

    private func decodeBase64Audio(_ input: String) -> (ext: String, data: Data?) {
        var ext = "wav"
        var b64 = input
        if let commaIdx = input.firstIndex(of: ","), input.hasPrefix("data:") {
            let header = String(input[..<commaIdx]).lowercased()
            b64 = String(input[input.index(after: commaIdx)...])
            if header.contains("mpeg") || header.contains("mp3") {
                ext = "mp3"
            } else if header.contains("mp4") || header.contains("m4a") {
                ext = "m4a"
            } else if header.contains("ogg") {
                ext = "ogg"
            } else if header.contains("flac") {
                ext = "flac"
            }
        }
        let cleaned = b64.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return (ext, nil)
        }
        // Double check magic bytes for MP3 / WAV if header wasn't specific
        if data.count >= 4 {
            let prefix = [UInt8](data.prefix(4))
            if prefix == [0x52, 0x49, 0x46, 0x46] { ext = "wav" } // RIFF
            else if (prefix[0] == 0x49 && prefix[1] == 0x44 && prefix[2] == 0x33) || (prefix[0] == 0xFF && (prefix[1] & 0xE0) == 0xE0) {
                ext = "mp3"
            }
        }
        return (ext, data)
    }
}
