import Foundation
import SwiftUI

enum PlayMode: String, Codable, CaseIterable, Identifiable {
    case solo
    case overlap
    case next

    var id: String { rawValue }

    func label(lang: AppLanguage) -> String {
        switch self {
        case .solo:
            return lang == .vi ? "Solo (Tự dừng bài khác)" : "Solo (Stop others)"
        case .overlap:
            return lang == .vi ? "Overlap (Chồng âm)" : "Overlap (Parallel)"
        case .next:
            return lang == .vi ? "Next (Tự chuyển bài kế)" : "Next (Auto-advance)"
        }
    }

    var shortLabel: String {
        switch self {
        case .solo: return "SOLO"
        case .overlap: return "OVERLAP"
        case .next: return "NEXT"
        }
    }
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case vi
    case en
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .vi: return "Tiếng Việt"
        case .en: return "English"
        }
    }
}

enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    case doubleClick
    case singleClick
    var id: String { rawValue }
}

enum StageViewMode: String, Codable, CaseIterable, Identifiable {
    case grid
    case list
    var id: String { rawValue }
}

enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark
    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AccentPreset: String, Codable, CaseIterable, Identifiable {
    case purple
    case blue
    case green
    case amber
    case graphite

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .purple: return Color(hex: "#8B5CF6")
        case .blue: return Color(hex: "#0A84FF")
        case .green: return Color(hex: "#10B981")
        case .amber: return Color(hex: "#F59E0B")
        case .graphite: return Color(hex: "#64748B")
        }
    }

    func name(lang: AppLanguage) -> String {
        switch self {
        case .purple: return lang == .vi ? "Tím Neon" : "Cyber Purple"
        case .blue: return lang == .vi ? "Xanh Apple" : "Apple Blue"
        case .green: return lang == .vi ? "Xanh Ngọc" : "Emerald"
        case .amber: return lang == .vi ? "Vàng Cam" : "Amber"
        case .graphite: return lang == .vi ? "Xám Titan" : "Titanium"
        }
    }
}

struct SoundCue: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var filePath: String
    var row: Int // 0..3
    var colorHex: String = "#8B5CF6"
    var playMode: PlayMode = .solo
    var fadeIn: Double = 1.0
    var fadeOut: Double = 1.5
    var volume: Double = 1.0
    var loop: Bool = false
    var duration: Double = 0.0
    var peaks: [Float] = []
    var instrumentalPath: String? = nil
    var vocalsPath: String? = nil
    var isKaraoke: Bool = false
    var youtubeUrl: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, filePath, row, colorHex, playMode, fadeIn, fadeOut, volume, loop, duration, peaks, instrumentalPath, vocalsPath, isKaraoke, youtubeUrl
    }

    init(
        id: UUID = UUID(),
        name: String,
        filePath: String,
        row: Int,
        colorHex: String = "#8B5CF6",
        playMode: PlayMode = .solo,
        fadeIn: Double = 1.0,
        fadeOut: Double = 1.5,
        volume: Double = 1.0,
        loop: Bool = false,
        duration: Double = 0.0,
        peaks: [Float] = [],
        instrumentalPath: String? = nil,
        vocalsPath: String? = nil,
        isKaraoke: Bool = false,
        youtubeUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.filePath = filePath
        self.row = row
        self.colorHex = colorHex
        self.playMode = playMode
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.volume = volume
        self.loop = loop
        self.duration = duration
        self.peaks = peaks
        self.instrumentalPath = instrumentalPath
        self.vocalsPath = vocalsPath
        self.isKaraoke = isKaraoke
        self.youtubeUrl = youtubeUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        filePath = try c.decode(String.self, forKey: .filePath)
        row = try c.decodeIfPresent(Int.self, forKey: .row) ?? 0
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8B5CF6"
        playMode = try c.decodeIfPresent(PlayMode.self, forKey: .playMode) ?? .solo
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 1.0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 1.5
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1.0
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? false
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0.0
        peaks = try c.decodeIfPresent([Float].self, forKey: .peaks) ?? []
        instrumentalPath = try c.decodeIfPresent(String.self, forKey: .instrumentalPath)
        vocalsPath = try c.decodeIfPresent(String.self, forKey: .vocalsPath)
        isKaraoke = try c.decodeIfPresent(Bool.self, forKey: .isKaraoke) ?? false
        youtubeUrl = try c.decodeIfPresent(String.self, forKey: .youtubeUrl)
    }

    var hasInstrumental: Bool {
        guard let p = instrumentalPath, !p.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: p)
    }

    var swiftUIColor: Color {
        Color(hex: colorHex)
    }
}

struct EventSet: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var colorHex: String = "#8B5CF6"
    var defaultPlayMode: PlayMode = .solo
    var defaultFadeOut: Double = 1.5
    var notes: String = ""
    var sounds: [SoundCue] = []
    var savedFilePath: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, colorHex, defaultPlayMode, defaultFadeOut, notes, sounds, savedFilePath
    }

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#8B5CF6",
        defaultPlayMode: PlayMode = .solo,
        defaultFadeOut: Double = 1.5,
        notes: String = "",
        sounds: [SoundCue] = [],
        savedFilePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.defaultPlayMode = defaultPlayMode
        self.defaultFadeOut = defaultFadeOut
        self.notes = notes
        self.sounds = sounds
        self.savedFilePath = savedFilePath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8B5CF6"
        defaultPlayMode = try c.decodeIfPresent(PlayMode.self, forKey: .defaultPlayMode) ?? .solo
        defaultFadeOut = try c.decodeIfPresent(Double.self, forKey: .defaultFadeOut) ?? 1.5
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        sounds = try c.decodeIfPresent([SoundCue].self, forKey: .sounds) ?? []
        savedFilePath = try c.decodeIfPresent(String.self, forKey: .savedFilePath)
    }

    var swiftUIColor: Color {
        Color(hex: colorHex)
    }

    var savedFileName: String? {
        guard let p = savedFilePath, !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p).lastPathComponent
    }
}

struct UserSettings: Codable {
    var triggerMode: TriggerMode = .doubleClick
    var viewMode: StageViewMode = .grid
    var theme: AppTheme = .system
    var accent: AccentPreset = .purple
    var language: AppLanguage = .vi
    var masterVolume: Double = 1.0
    var customVocalDir: String = ""
}

struct KeyboardRows {
    static let rows: [[String]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
        ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
        ["Z", "X", "C", "V", "B", "N", "M"]
    ]

    static func rowTitle(_ index: Int, lang: AppLanguage) -> String {
        let prefix = lang == .vi ? "Hàng" : "Row"
        switch index {
        case 0: return "\(prefix) 1 (1 → 0)"
        case 1: return "\(prefix) 2 (Q → P)"
        case 2: return "\(prefix) 3 (A → L)"
        case 3: return "\(prefix) 4 (Z → M)"
        default: return "\(prefix) \(index + 1)"
        }
    }

    static func keyLabel(row: Int, index: Int) -> String? {
        guard row >= 0 && row < rows.count else { return nil }
        let keys = rows[row]
        guard index >= 0 && index < keys.count else { return nil }
        return keys[index]
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (139, 92, 246)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

let colorPresets: [String] = [
    "#8B5CF6", "#0A84FF", "#10B981", "#F59E0B",
    "#EF4444", "#EC4899", "#06B6D4", "#64748B"
]

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let mins = total / 60
    let secs = total % 60
    return String(format: "%02d:%02d", mins, secs)
}
