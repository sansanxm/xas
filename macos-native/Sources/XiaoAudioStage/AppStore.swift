import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let style: Style

    enum Style {
        case info, success, error
    }
}

enum SidebarUtilityModal: String, Identifiable {
    case update
    case license
    case shortcuts
    case systemSettings
    var id: String { rawValue }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var sets: [EventSet] = []
    @Published var activeSetId: UUID? = nil
    @Published var selectedSoundId: UUID? = nil
    @Published var selectedSoundIds: Set<UUID> = []
    @Published var settings: UserSettings = UserSettings()
    @Published var searchQuery: String = ""
    @Published var separatingIds: Set<UUID> = []
    @Published var toast: ToastMessage? = nil
    @Published var showAudioDeviceSheet: Bool = false
    @Published var showYouTubeSheet: Bool = false
    @Published var youtubeTargetRow: Int = 0
    @Published var trimmerTargetCue: SoundCue? = nil
    @Published var showInspector: Bool = true
    @Published var activeSidebarModal: SidebarUtilityModal? = nil
    @Published var availableUpdateManifest: UpdateManifest? = nil
    @Published var licenseEval: XASLicenseEvaluation = LicenseManager.shared.loadCurrentEvaluation()
    @Published var draggingCueId: UUID? = nil
    @Published var dragHoverCueId: UUID? = nil

    let audio = AudioEngineManager()

    private let storeURL: URL
    private let settingsURL: URL
    private var toastTask: Task<Void, Never>?
    private var lastSoundSelectedUptime: TimeInterval = 0

    init() {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiao.audiostage.native")
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)

        self.storeURL = appSupport.appendingPathComponent("sets.json")
        self.settingsURL = appSupport.appendingPathComponent("settings.json")

        loadData()
        audio.masterVolume = settings.masterVolume

        audio.onTrackFinishedNaturally = { [weak self] finishedId in
            self?.handleTrackFinished(finishedId)
        }
        audio.onCueMetadataDecoded = { [weak self] cueId, duration, peaks in
            self?.applyDecodedMetadata(cueId: cueId, duration: duration, peaks: peaks)
        }

        if let active = activeSet {
            audio.preloadCues(active.sounds)
        }

        Task {
            try? await Task.sleep(for: .seconds(2.5))
            await checkForUpdatesSilently()
        }
    }

    func checkForUpdatesSilently() async {
        guard let manifest = try? await UpdateManager.fetchManifest(),
              UpdateManager.isNewerThanCurrent(manifest.version) else {
            return
        }
        availableUpdateManifest = manifest
        showToast(
            lang == .vi
                ? "Có bản cập nhật mới v\(manifest.version) trên GitHub!"
                : "New update v\(manifest.version) available on GitHub!",
            style: .info
        )
    }

    // MARK: - Computed Properties

    var lang: AppLanguage { settings.language }

    var activeSetIndex: Int? {
        guard let id = activeSetId else { return nil }
        return sets.firstIndex(where: { $0.id == id })
    }

    var activeSet: EventSet? {
        guard let idx = activeSetIndex else { return nil }
        return sets[idx]
    }

    var selectedSound: SoundCue? {
        guard selectedSoundIds.count <= 1, let set = activeSet, let id = selectedSoundId else { return nil }
        return set.sounds.first(where: { $0.id == id })
    }

    var selectedSounds: [SoundCue] {
        guard let set = activeSet else { return [] }
        return set.sounds.filter { selectedSoundIds.contains($0.id) }
    }

    var activePlayingSound: SoundCue? {
        guard let playingId = audio.activeCueId else { return nil }
        for set in sets {
            if let found = set.sounds.first(where: { $0.id == playingId }) {
                return found
            }
        }
        return nil
    }

    var effectiveVocalDir: String {
        DemucsService.shared.resolveOutputDir(customDir: settings.customVocalDir)
    }

    func soundsInRow(_ row: Int) -> [SoundCue] {
        guard let set = activeSet else { return [] }
        let inRow = set.sounds.filter { $0.row == row }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return inRow }
        return inRow.filter { $0.name.lowercased().contains(q) }
    }

    // MARK: - Persistence

    private func loadData() {
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(UserSettings.self, from: data) {
            self.settings = decoded
        }

        if let data = try? Data(contentsOf: storeURL),
           let decoded = try? JSONDecoder().decode([EventSet].self, from: data),
           !decoded.isEmpty {
            self.sets = decoded
            self.activeSetId = decoded.first?.id
        } else {
            let defaultSet = EventSet(
                name: lang == .vi ? "Sự kiện chính" : "Main Event",
                colorHex: "#8B5CF6",
                notes: lang == .vi ? "Kịch bản âm thanh sân khấu..." : "Stage audio cue script..."
            )
            self.sets = [defaultSet]
            self.activeSetId = defaultSet.id
            saveSets()
        }
    }

    func saveSets() {
        if let data = try? JSONEncoder().encode(sets) {
            try? data.write(to: storeURL)
        }
    }

    func saveSettings() {
        settings.masterVolume = audio.masterVolume
        if let data = try? JSONEncoder().encode(settings) {
            try? data.write(to: settingsURL)
        }
    }

    // MARK: - Sets CRUD

    func addSet(name: String? = nil) {
        let count = sets.count + 1
        let defaultName = name ?? (lang == .vi ? "Chương trình \(count)" : "Event Set \(count)")
        let color = colorPresets[(count - 1) % colorPresets.count]
        let newSet = EventSet(name: defaultName, colorHex: color)
        sets.append(newSet)
        activeSetId = newSet.id
        selectedSoundId = nil
        saveSets()
    }

    func deleteSet(_ id: UUID) {
        guard sets.count > 1 else {
            showToast(lang == .vi ? "Cần giữ lại ít nhất 1 chương trình." : "At least one set is required.", style: .error)
            return
        }
        sets.removeAll { $0.id == id }
        if activeSetId == id {
            activeSetId = sets.first?.id
            selectedSoundId = nil
        }
        saveSets()
    }

    func updateActiveSet(_ mutate: (inout EventSet) -> Void) {
        guard let idx = activeSetIndex else { return }
        mutate(&sets[idx])
        saveSets()
    }

    func renameSet(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = sets.firstIndex(where: { $0.id == id }) else { return }
        sets[idx].name = trimmed
        saveSets()
    }

    func openTrimmer(for cue: SoundCue) {
        trimmerTargetCue = nil
        DispatchQueue.main.async {
            self.trimmerTargetCue = cue
        }
    }

    // MARK: - License & Free-Tier Rules

    var isLicensed: Bool { licenseEval.isActivated }

    func isRowLocked(_ row: Int) -> Bool {
        !isLicensed && row > 0
    }

    func isSoundUnlocked(_ cue: SoundCue) -> Bool {
        if isLicensed { return true }
        guard cue.row == 0, let set = activeSet else { return false }
        let row0 = set.sounds.filter { $0.row == 0 }
        guard let pos = row0.firstIndex(where: { $0.id == cue.id }) else { return false }
        return pos < LicenseManager.freeMaxRow1Tracks
    }

    func openLicenseModal() {
        activeSidebarModal = .license
    }

    @discardableResult
    func activateLicense(_ key: String) -> (ok: Bool, message: String) {
        let res = LicenseManager.shared.activate(licenseKey: key)
        licenseEval = res.evaluation
        if res.ok {
            showToast(res.message, style: .success)
        } else {
            showToast(res.message, style: .error)
        }
        return (res.ok, res.message)
    }

    func deactivateLicense() {
        licenseEval = LicenseManager.shared.deactivate()
        showToast(lang == .vi ? "Đã chuyển về Bản Miễn phí." : "Switched to Free mode.", style: .info)
    }

    func refreshLicense() {
        licenseEval = LicenseManager.shared.loadCurrentEvaluation()
    }

    // MARK: - Sounds CRUD

    func importAudioFiles(toRow row: Int = 0) {
        refreshLicense()
        if !isLicensed && row > 0 {
            showToast(
                lang == .vi
                    ? "Bản miễn phí chỉ dùng được Hàng 1 (tối đa 3 bài). Kích hoạt bản quyền để mở Hàng \(row + 1)!"
                    : "Free version only unlocks Row 1 (max 3 tracks). Activate license to unlock Row \(row + 1)!",
                style: .error
            )
            openLicenseModal()
            return
        }
        let existingCount = soundsInRow(row).count
        let limit = isLicensed ? 10 : LicenseManager.freeMaxRow1Tracks
        if existingCount >= limit {
            showToast(
                isLicensed
                    ? (lang == .vi ? "Hàng \(row + 1) đã đủ tối đa 10 bài." : "Row \(row + 1) is full (max 10 tracks).")
                    : (lang == .vi ? "Bản miễn phí chỉ dùng tối đa 3 bài ở Hàng 1. Kích hoạt Pro để thêm không giới hạn!" : "Free version is limited to 3 tracks in Row 1. Activate Pro to unlock!"),
                style: .error
            )
            if !isLicensed { openLicenseModal() }
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.prompt = lang == .vi ? "Thêm vào sân khấu" : "Add to Stage"

        if panel.runModal() == .OK {
            addAudioURLs(panel.urls, toRow: row)
        }
    }

    func openYouTubeImport(toRow row: Int = 0) {
        refreshLicense()
        if !isLicensed && row > 0 {
            showToast(
                lang == .vi
                    ? "Bản miễn phí chỉ dùng được Hàng 1 (tối đa 3 bài). Kích hoạt bản quyền để mở Hàng \(row + 1)!"
                    : "Free version only unlocks Row 1 (max 3 tracks). Activate license to unlock Row \(row + 1)!",
                style: .error
            )
            openLicenseModal()
            return
        }
        let existingCount = soundsInRow(row).count
        let limit = isLicensed ? 10 : LicenseManager.freeMaxRow1Tracks
        if existingCount >= limit {
            showToast(
                isLicensed
                    ? (lang == .vi ? "Hàng \(row + 1) đã đủ tối đa 10 bài." : "Row \(row + 1) is full (max 10 tracks).")
                    : (lang == .vi ? "Bản miễn phí chỉ dùng tối đa 3 bài ở Hàng 1. Kích hoạt Pro để thêm không giới hạn!" : "Free version is limited to 3 tracks in Row 1. Activate Pro to unlock!"),
                style: .error
            )
            if !isLicensed { openLicenseModal() }
            return
        }
        youtubeTargetRow = row
        showYouTubeSheet = true
    }

    func importYouTubeURLs(
        _ rawText: String,
        toRow row: Int,
        onStatus: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> (added: Int, errors: [String]) {
        guard let idx = activeSetIndex else {
            return (0, [lang == .vi ? "Không tìm thấy chương trình hiện tại." : "No active set found."])
        }
        refreshLicense()
        if !isLicensed && row > 0 {
            openLicenseModal()
            return (0, [lang == .vi ? "Hàng \(row + 1) đang bị khóa ở bản Miễn phí." : "Row \(row + 1) is locked in Free mode."])
        }

        let urls = YouTubeService.parseURLList(from: rawText)
        guard !urls.isEmpty else {
            return (0, [lang == .vi ? "Không tìm thấy link YouTube hợp lệ." : "No valid YouTube URL found."])
        }

        let currentInRow = sets[idx].sounds.filter { $0.row == row }.count
        let limit = isLicensed ? 10 : LicenseManager.freeMaxRow1Tracks
        let availableSlots = max(0, limit - currentInRow)
        guard availableSlots > 0 else {
            if !isLicensed { openLicenseModal() }
            return (0, [lang == .vi ? "Hàng \(row + 1) đã đầy." : "Row \(row + 1) is full."])
        }

        let targetURLs = Array(urls.prefix(availableSlots))
        var addedCount = 0
        var errors: [String] = []

        for (i, ytUrl) in targetURLs.enumerated() {
            onStatus("[\(i + 1)/\(targetURLs.count)] " + (lang == .vi ? "Đang tải âm thanh từ YouTube..." : "Extracting YouTube audio..."))
            do {
                let dl = try await YouTubeService.shared.downloadAudioTrack(urlString: ytUrl, onStatus: onStatus)
                let fileURL = URL(fileURLWithPath: dl.localFilePath)
                addAudioURLs([fileURL], toRow: row, customNames: [dl.localFilePath: dl.title], youtubeUrls: [dl.localFilePath: dl.sourceURL])
                addedCount += 1
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        if urls.count > targetURLs.count && !isLicensed {
            openLicenseModal()
        }
        return (addedCount, errors)
    }

    func addAudioURLs(
        _ urls: [URL],
        toRow row: Int,
        customNames: [String: String] = [:],
        youtubeUrls: [String: String] = [:]
    ) {
        guard let idx = activeSetIndex else { return }
        refreshLicense()
        if !isLicensed && row > 0 {
            showToast(
                lang == .vi
                    ? "Hàng \(row + 1) đang bị khóa ở bản Miễn phí. Vui lòng kích hoạt bản quyền!"
                    : "Row \(row + 1) is locked in Free version. Please activate a license!",
                style: .error
            )
            openLicenseModal()
            return
        }

        let currentInRow = sets[idx].sounds.filter { $0.row == row }.count
        let limit = isLicensed ? 10 : LicenseManager.freeMaxRow1Tracks
        let availableSlots = max(0, limit - currentInRow)

        guard availableSlots > 0 else {
            showToast(
                isLicensed
                    ? (lang == .vi ? "Hàng \(row + 1) đã đầy (tối đa 10 bài)." : "Row \(row + 1) is full (max 10 tracks).")
                    : (lang == .vi ? "Bản miễn phí chỉ dùng tối đa 3 bài cho Hàng 1. Kích hoạt Pro để mở khóa!" : "Free plan allows max 3 tracks in Row 1. Activate Pro to unlock!"),
                style: .error
            )
            if !isLicensed { openLicenseModal() }
            return
        }

        let acceptedURLs = Array(urls.prefix(availableSlots))
        let wasCapped = urls.count > acceptedURLs.count

        let defaultMode = sets[idx].defaultPlayMode
        let defaultFade = sets[idx].defaultFadeOut
        let defaultColor = sets[idx].colorHex

        var addedCues: [SoundCue] = []
        for url in acceptedURLs {
            let path = url.path
            let name = customNames[path] ?? url.deletingPathExtension().lastPathComponent
            let ytSource = youtubeUrls[path]
            let duration = AudioEngineManager.probeDuration(filePath: path)
            let cue = SoundCue(
                name: name,
                filePath: path,
                row: row,
                colorHex: defaultColor,
                playMode: defaultMode,
                fadeIn: 1.0,
                fadeOut: defaultFade,
                volume: 1.0,
                loop: false,
                duration: duration,
                youtubeUrl: ytSource
            )
            sets[idx].sounds.append(cue)
            addedCues.append(cue)
            if addedCues.count == 1 {
                selectedSoundId = cue.id
                selectedSoundIds = [cue.id]
            }
        }

        if !addedCues.isEmpty {
            saveSets()
            audio.preloadCues(addedCues)
            if wasCapped && !isLicensed {
                showToast(
                    lang == .vi
                        ? "Đã thêm \(addedCues.count) bài (Bản miễn phí tối đa 3 bài Hàng 1). Kích hoạt Pro để thêm tiếp!"
                        : "Added \(addedCues.count) track(s) (Free limit: 3 tracks in Row 1). Activate Pro for more!",
                    style: .info
                )
                openLicenseModal()
            } else {
                showToast(
                    lang == .vi ? "Đã thêm \(addedCues.count) bài nhạc vào Hàng \(row + 1)" : "Added \(addedCues.count) track(s) to Row \(row + 1)",
                    style: .success
                )
            }
        }
    }

    /// Reorder a cue within its row or move it across rows (drop onto a target cue or row dropzone)
    func moveSound(id: UUID, toRow targetRow: Int, ontoTargetId targetId: UUID? = nil) {
        guard let setIdx = activeSetIndex else { return }
        guard targetRow >= 0 && targetRow < 4 else { return }
        refreshLicense()

        guard let srcArrayIdx = sets[setIdx].sounds.firstIndex(where: { $0.id == id }) else { return }
        if targetId == id { return }

        let srcCue = sets[setIdx].sounds[srcArrayIdx]
        if !isLicensed && targetRow > 0 {
            showToast(
                lang == .vi
                    ? "Hàng \(targetRow + 1) bị khóa ở bản Miễn phí. Kích hoạt bản quyền để di chuyển bài sang hàng khác!"
                    : "Row \(targetRow + 1) is locked in Free version. Activate license to move tracks!",
                style: .error
            )
            openLicenseModal()
            return
        }

        if srcCue.row != targetRow {
            let targetCount = sets[setIdx].sounds.filter { $0.row == targetRow }.count
            let limit = isLicensed ? 10 : LicenseManager.freeMaxRow1Tracks
            if targetCount >= limit {
                showToast(
                    isLicensed
                        ? (lang == .vi ? "Hàng \(targetRow + 1) đã đầy tối đa 10 bài." : "Row \(targetRow + 1) is full (max 10 tracks).")
                        : (lang == .vi ? "Bản miễn phí chỉ tối đa 3 bài ở Hàng 1." : "Free version allows max 3 tracks in Row 1."),
                    style: .error
                )
                if !isLicensed { openLicenseModal() }
                return
            }
        }

        let sameRow = (srcCue.row == targetRow)
        let rowBefore = sets[setIdx].sounds.filter { $0.row == targetRow }
        let srcPosInRow = sameRow ? rowBefore.firstIndex(where: { $0.id == id }) : nil
        let tgtPosInRow = targetId.flatMap { tid in rowBefore.firstIndex(where: { $0.id == tid }) }

        var movingCue = sets[setIdx].sounds.remove(at: srcArrayIdx)
        movingCue.row = targetRow

        if let tid = targetId, let newTargetIdx = sets[setIdx].sounds.firstIndex(where: { $0.id == tid }) {
            let placeAfter: Bool
            if let sPos = srcPosInRow, let tPos = tgtPosInRow {
                placeAfter = sPos < tPos
            } else {
                placeAfter = false
            }
            sets[setIdx].sounds.insert(movingCue, at: placeAfter ? newTargetIdx + 1 : newTargetIdx)
        } else {
            // Append at end of targetRow
            if let lastIdx = sets[setIdx].sounds.lastIndex(where: { $0.row == targetRow }) {
                sets[setIdx].sounds.insert(movingCue, at: lastIdx + 1)
            } else {
                sets[setIdx].sounds.append(movingCue)
            }
        }

        selectedSoundId = movingCue.id
        selectedSoundIds = [movingCue.id]
        lastSoundSelectedUptime = ProcessInfo.processInfo.systemUptime
        draggingCueId = nil
        dragHoverCueId = nil
        saveSets()
    }

    private func applyDecodedMetadata(cueId: UUID, duration: Double, peaks: [Float]) {
        var changed = false
        for sIdx in sets.indices {
            if let idx = sets[sIdx].sounds.firstIndex(where: { $0.id == cueId }) {
                if sets[sIdx].sounds[idx].duration <= 0.01 && duration > 0 {
                    sets[sIdx].sounds[idx].duration = duration
                    changed = true
                }
                if sets[sIdx].sounds[idx].peaks.isEmpty && !peaks.isEmpty {
                    sets[sIdx].sounds[idx].peaks = peaks
                    changed = true
                }
            }
        }
        if changed {
            saveSets()
        }
    }

    func selectSound(_ id: UUID, toggle: Bool = false) {
        lastSoundSelectedUptime = ProcessInfo.processInfo.systemUptime
        if toggle {
            if selectedSoundIds.contains(id) {
                selectedSoundIds.remove(id)
                selectedSoundId = selectedSoundIds.count == 1 ? selectedSoundIds.first : nil
            } else {
                selectedSoundIds.insert(id)
                selectedSoundId = selectedSoundIds.count == 1 ? id : nil
            }
        } else {
            selectedSoundIds = [id]
            selectedSoundId = id
            audio.focusActiveTrackIfPlaying(id)
        }
    }

    func clearSoundSelection() {
        selectedSoundIds.removeAll()
        selectedSoundId = nil
    }

    func clearSoundSelectionIfBackgroundTap() {
        guard ProcessInfo.processInfo.systemUptime - lastSoundSelectedUptime > 0.35 else {
            return
        }
        clearSoundSelection()
    }

    func selectSet(_ id: UUID?) {
        activeSetId = id
        clearSoundSelection()
        if let active = activeSet {
            audio.preloadCues(active.sounds)
        }
    }

    func applyTrimmedAudio(for cueId: UUID, newFilePath: String, newDuration: Double, newPeaks: [Float]) {
        audio.stopTrack(id: cueId, fadeOut: 0)
        audio.invalidateCache(for: cueId)
        for sIdx in sets.indices {
            if let idx = sets[sIdx].sounds.firstIndex(where: { $0.id == cueId }) {
                sets[sIdx].sounds[idx].filePath = newFilePath
                sets[sIdx].sounds[idx].duration = newDuration
                sets[sIdx].sounds[idx].peaks = newPeaks
                sets[sIdx].sounds[idx].instrumentalPath = nil
                sets[sIdx].sounds[idx].vocalsPath = nil
                sets[sIdx].sounds[idx].isKaraoke = false
                audio.preloadCue(sets[sIdx].sounds[idx], forceReload: true)
            }
        }
        saveSets()
        showToast(lang == .vi ? "Đã cắt & cập nhật bài nhạc!" : "Track trimmed and saved!", style: .success)
    }

    // MARK: - .xas Project File Save & Open

    func saveActiveSetToXAS(isSaveAs: Bool) {
        guard let idx = activeSetIndex else { return }
        let set = sets[idx]
        let hadExistingPath = !(set.savedFilePath ?? "").isEmpty

        guard let savedURL = XASProjectManager.shared.saveSet(set, settings: settings, isSaveAs: isSaveAs) else {
            return
        }

        sets[idx].savedFilePath = savedURL.path
        saveSets()

        if !isSaveAs && hadExistingPath {
            showToast(
                lang == .vi ? "Đã lưu nhanh vào \(savedURL.lastPathComponent)" : "Saved to \(savedURL.lastPathComponent)",
                style: .success
            )
        } else {
            showToast(
                lang == .vi ? "Đã lưu tệp \(savedURL.lastPathComponent)" : "Saved file \(savedURL.lastPathComponent)",
                style: .success
            )
        }
    }

    func openXASFile(from url: URL? = nil) {
        let targetURL = url ?? XASProjectManager.shared.promptOpenXAS(lang: lang)
        guard let fileURL = targetURL else { return }

        do {
            let result = try XASProjectManager.shared.loadSet(from: fileURL)
            let importedSet = result.set

            if let existingIdx = sets.firstIndex(where: { $0.savedFilePath == fileURL.path || $0.id == importedSet.id }) {
                sets[existingIdx] = importedSet
                activeSetId = importedSet.id
            } else {
                sets.append(importedSet)
                activeSetId = importedSet.id
            }

            clearSoundSelection()
            saveSets()
            audio.preloadCues(importedSet.sounds)

            showToast(
                lang == .vi
                    ? "Đã mở \"\(importedSet.name)\" (\(importedSet.sounds.count) bài)"
                    : "Opened \"\(importedSet.name)\" (\(importedSet.sounds.count) tracks)",
                style: .success
            )
        } catch {
            showToast(
                (lang == .vi ? "Không thể mở tệp .xas: " : "Failed to open .xas: ") + error.localizedDescription,
                style: .error
            )
        }
    }

    func updateSelectedSound(_ mutate: (inout SoundCue) -> Void) {
        guard let setIdx = activeSetIndex,
              let soundId = selectedSoundId,
              let sIdx = sets[setIdx].sounds.firstIndex(where: { $0.id == soundId }) else { return }
        mutate(&sets[setIdx].sounds[sIdx])
        let updated = sets[setIdx].sounds[sIdx]
        audio.updateTrackVolume(id: updated.id, volume: updated.volume)
        audio.setKaraokeMode(id: updated.id, enabled: updated.isKaraoke)
        audio.updateTrackEQ(id: updated.id, gains: updated.eqGains, enabled: updated.eqEnabled)
        saveSets()
    }

    func updateEQ(for soundId: UUID, _ mutate: (inout SoundCue) -> Void) {
        guard let setIdx = activeSetIndex,
              let sIdx = sets[setIdx].sounds.firstIndex(where: { $0.id == soundId }) else { return }
        mutate(&sets[setIdx].sounds[sIdx])
        let updated = sets[setIdx].sounds[sIdx]
        audio.updateTrackEQ(id: updated.id, gains: updated.eqGains, enabled: updated.eqEnabled)
        saveSets()
    }

    func deleteSound(_ id: UUID) {
        guard let setIdx = activeSetIndex else { return }
        audio.stopTrack(id: id, fadeOut: 0)
        sets[setIdx].sounds.removeAll { $0.id == id }
        selectedSoundIds.remove(id)
        if selectedSoundId == id {
            selectedSoundId = selectedSoundIds.count == 1 ? selectedSoundIds.first : nil
        }
        saveSets()
    }

    func deleteSelectedSounds() {
        guard let setIdx = activeSetIndex else { return }
        var idsToDelete = selectedSoundIds
        if idsToDelete.isEmpty, let single = selectedSoundId {
            idsToDelete.insert(single)
        }
        guard !idsToDelete.isEmpty else { return }

        let count = sets[setIdx].sounds.filter { idsToDelete.contains($0.id) }.count
        for id in idsToDelete {
            audio.stopTrack(id: id, fadeOut: 0)
        }
        sets[setIdx].sounds.removeAll { idsToDelete.contains($0.id) }
        clearSoundSelection()
        saveSets()

        if count > 0 {
            showToast(
                lang == .vi ? "Đã xóa \(count) bài nhạc" : "Deleted \(count) track(s)",
                style: .info
            )
        }
    }

    // MARK: - Playback & Keyboard

    func triggerSound(_ cue: SoundCue) {
        if !isSoundUnlocked(cue) {
            showToast(
                lang == .vi
                    ? "Ô nhạc này bị khóa ở bản Miễn phí (chỉ dùng 3 bài Hàng 1). Kích hoạt bản quyền để mở khóa!"
                    : "This track is locked in Free version (3 tracks max in Row 1). Activate license to unlock!",
                style: .error
            )
            openLicenseModal()
            return
        }
        selectSound(cue.id, toggle: false)
        audio.togglePlay(cue: cue)
    }

    func handleKeyPress(_ key: String) -> Bool {
        let upper = key.uppercased()
        guard let set = activeSet else { return false }

        for (rowIdx, keys) in KeyboardRows.rows.enumerated() {
            if let colIdx = keys.firstIndex(of: upper) {
                let rowSounds = set.sounds.filter { $0.row == rowIdx }
                if colIdx < rowSounds.count {
                    let cue = rowSounds[colIdx]
                    triggerSound(cue)
                    return true
                }
            }
        }
        return false
    }

    private func handleTrackFinished(_ finishedId: UUID) {
        guard let set = activeSet,
              let idx = set.sounds.firstIndex(where: { $0.id == finishedId }) else { return }
        let finished = set.sounds[idx]
        guard finished.playMode == .next else { return }

        let rowSounds = set.sounds.filter { $0.row == finished.row }
        if let rowPos = rowSounds.firstIndex(where: { $0.id == finishedId }),
           rowPos + 1 < rowSounds.count {
            let nextCue = rowSounds[rowPos + 1]
            selectSound(nextCue.id, toggle: false)
            audio.play(cue: nextCue)
        }
    }

    // MARK: - AI Vocal Separation

    func separateVocals(for cue: SoundCue) {
        guard !separatingIds.contains(cue.id) else { return }
        separatingIds.insert(cue.id)
        showToast(
            lang == .vi ? "Bắt đầu tách Vocal bằng AI cho: \(cue.name)" : "Started AI vocal separation for: \(cue.name)",
            style: .info
        )

        let customDir = settings.customVocalDir
        let cueId = cue.id
        let filePath = cue.filePath
        let trackName = cue.name

        Task {
            do {
                let result = try await DemucsService.shared.separateVocals(
                    audioPath: filePath,
                    trackName: trackName,
                    customDir: customDir
                )
                await MainActor.run {
                    if let setIdx = self.sets.firstIndex(where: { $0.sounds.contains(where: { $0.id == cueId }) }),
                       let sIdx = self.sets[setIdx].sounds.firstIndex(where: { $0.id == cueId }) {
                        self.sets[setIdx].sounds[sIdx].instrumentalPath = result.instrumentalPath
                        self.sets[setIdx].sounds[sIdx].vocalsPath = result.vocalsPath
                        self.audio.updateInstrumentalCache(for: cueId, instPath: result.instrumentalPath)
                        self.saveSets()
                    }
                    self.separatingIds.remove(cueId)
                    self.showToast(
                        self.lang == .vi ? "Tách Beat thành công cho: \(trackName)!" : "Vocal separation completed for: \(trackName)!",
                        style: .success
                    )
                }
            } catch {
                await MainActor.run {
                    self.separatingIds.remove(cueId)
                    self.showToast(
                        self.lang == .vi ? "Lỗi tách Vocal: \(error.localizedDescription)" : "Separation failed: \(error.localizedDescription)",
                        style: .error
                    )
                }
            }
        }
    }

    // MARK: - Toast

    func showToast(_ text: String, style: ToastMessage.Style = .info) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            toast = ToastMessage(text: text, style: style)
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) {
                    toast = nil
                }
            }
        }
    }
}
