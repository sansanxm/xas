import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Zero-Latency Native Mouse Click Detector

struct InstantClickOverlay: NSViewRepresentable {
    let triggerMode: TriggerMode
    let onSingleClick: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void

    func makeNSView(context: Context) -> ClickCatcherView {
        let view = ClickCatcherView()
        view.triggerMode = triggerMode
        view.onSingleClick = onSingleClick
        view.onTrigger = onTrigger
        return view
    }

    func updateNSView(_ nsView: ClickCatcherView, context: Context) {
        nsView.triggerMode = triggerMode
        nsView.onSingleClick = onSingleClick
        nsView.onTrigger = onTrigger
    }

    final class ClickCatcherView: NSView {
        var triggerMode: TriggerMode = .doubleClick
        var onSingleClick: ((_ isCommandPressed: Bool) -> Void)?
        var onTrigger: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = convert(point, from: superview)
            return bounds.contains(local) ? self : nil
        }

        override func mouseDown(with event: NSEvent) {
            if window?.firstResponder is NSTextView || window?.firstResponder is NSTextField {
                window?.makeFirstResponder(nil)
            }
            let isCmd = event.modifierFlags.contains(.command)
            onSingleClick?(isCmd)
            if !isCmd {
                if triggerMode == .singleClick {
                    onTrigger?()
                } else if event.clickCount >= 2 {
                    onTrigger?()
                }
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            // Pass right-click straight through to SwiftUI contextMenu
            nextResponder?.rightMouseDown(with: event)
        }
    }
}

// MARK: - Native Waveform Bars View

struct WaveformBarsView: View {
    let peaks: [Float]
    let color: Color
    let progress: Double
    let isPlaying: Bool

    var body: some View {
        Canvas { ctx, size in
            let bars = peaks.isEmpty ? defaultPlaceholderPeaks : peaks
            let count = bars.count
            guard count > 0, size.width > 4, size.height > 4 else { return }

            let gap = size.width / CGFloat(count)
            let barW = max(1.4, gap * 0.62)
            let midY = size.height / 2

            for i in 0..<count {
                let normX = Double(i) / Double(count)
                let amp = CGFloat(max(0.08, min(1.0, bars[i])))
                let barH = max(2.5, amp * size.height * 0.88)
                let x = CGFloat(i) * gap + (gap - barW) / 2
                let y = midY - barH / 2
                let rect = CGRect(x: x, y: y, width: barW, height: barH)

                let barColor: Color
                if isPlaying {
                    barColor = normX <= progress ? color : color.opacity(0.28)
                } else {
                    barColor = color.opacity(peaks.isEmpty ? 0.22 : 0.52)
                }

                ctx.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(barColor))
            }
        }
    }

    private var defaultPlaceholderPeaks: [Float] {
        [0.2, 0.35, 0.5, 0.3, 0.65, 0.45, 0.8, 0.55, 0.4, 0.7, 0.5, 0.35, 0.6, 0.75, 0.4, 0.25,
         0.5, 0.65, 0.35, 0.55, 0.7, 0.45, 0.3, 0.6, 0.4, 0.5, 0.3, 0.2]
    }
}

// MARK: - Main Content View

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager
    @State private var keyMonitor: Any? = nil
    @State private var isScrubbing: Bool = false
    @State private var scrubValue: Double = 0
    @State private var renamingSetId: UUID? = nil
    @State private var renameDraft: String = ""
    @FocusState private var renameFieldFocused: Bool

    var body: some View {
        ZStack {
            NavigationSplitView {
                sidebarView
                    .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
            } detail: {
                HStack(spacing: 0) {
                    stageDetailView

                    if store.showInspector {
                        Divider()
                        InspectorView()
                            .environmentObject(store)
                            .environmentObject(audio)
                            .frame(width: 310)
                    }
                }
                .sheet(isPresented: $store.showAudioDeviceSheet) {
                    AudioDeviceSheet()
                        .environmentObject(store)
                        .environmentObject(audio)
                }
            }
            .searchable(
                text: $store.searchQuery,
                placement: .toolbar,
                prompt: store.lang == .vi ? "Tìm bài nhạc..." : "Search tracks..."
            )
            .toolbar {
                toolbarContent
            }
        }
        .sheet(item: $store.trimmerTargetCue) { cue in
            AudioTrimmerSheet(cue: cue)
                .environmentObject(store)
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                toastBanner(toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
    }

    // MARK: - Sidebar (Event Sets)

    private var sidebarView: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { store.activeSetId },
                set: { store.selectSet($0) }
            )) {
                Section(store.lang == .vi ? "CHƯƠNG TRÌNH SỰ KIỆN" : "EVENT SETS") {
                    ForEach(store.sets) { set in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(set.swiftUIColor)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 1) {
                                if renamingSetId == set.id {
                                    TextField("", text: $renameDraft)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.body.weight(.medium))
                                        .focused($renameFieldFocused)
                                        .onSubmit {
                                            store.renameSet(id: set.id, newName: renameDraft)
                                            renamingSetId = nil
                                        }
                                        .onChange(of: renameFieldFocused) { _, focused in
                                            if !focused && renamingSetId == set.id {
                                                store.renameSet(id: set.id, newName: renameDraft)
                                                renamingSetId = nil
                                            }
                                        }
                                        .onExitCommand {
                                            renamingSetId = nil
                                        }
                                } else {
                                    Text(set.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                }
                                if let fileName = set.savedFileName {
                                    Text(fileName)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text("\(set.sounds.count)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                        }
                        .tag(set.id)
                        .onTapGesture(count: 2) {
                            store.selectSet(set.id)
                            renameDraft = set.name
                            renamingSetId = set.id
                            DispatchQueue.main.async {
                                renameFieldFocused = true
                            }
                        }
                        .contextMenu {
                            Button {
                                store.selectSet(set.id)
                                renameDraft = set.name
                                renamingSetId = set.id
                                DispatchQueue.main.async {
                                    renameFieldFocused = true
                                }
                            } label: {
                                Label(store.lang == .vi ? "Đổi tên..." : "Rename...", systemImage: "pencil")
                            }
                            Button {
                                store.selectSet(set.id)
                                store.saveActiveSetToXAS(isSaveAs: false)
                            } label: {
                                Label(store.lang == .vi ? "Lưu (.xas)" : "Save (.xas)", systemImage: "square.and.arrow.down")
                            }
                            Divider()
                            Button(role: .destructive) {
                                store.deleteSet(set.id)
                            } label: {
                                Label(store.lang == .vi ? "Xóa chương trình" : "Delete Set", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            // Xiao System Utility Stack (matching Xiao RM sidebar footer)
            VStack(spacing: 6) {
                sidebarUtilityButton(
                    title: store.lang == .vi ? "Kiểm tra Cập nhật" : "Check for Updates",
                    systemImage: "arrow.triangle.2.circlepath.circle",
                    badgeText: store.availableUpdateManifest.map { "v\($0.version)" }
                ) {
                    store.activeSidebarModal = .update
                }

                sidebarUtilityButton(
                    title: store.lang == .vi ? "Phím tắt & Hướng dẫn" : "Shortcuts & Guide",
                    systemImage: "keyboard"
                ) {
                    store.activeSidebarModal = .shortcuts
                }

                sidebarUtilityButton(
                    title: store.lang == .vi ? "Cài đặt hệ thống" : "System Settings",
                    systemImage: "gearshape"
                ) {
                    store.activeSidebarModal = .systemSettings
                }

                Text("© 2026 Xiao System • v\(UpdateManager.currentVersion)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)

            Divider()

            HStack {
                Button {
                    store.addSet()
                } label: {
                    Label(store.lang == .vi ? "Thêm Set mới" : "New Set", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                Spacer()
            }
            .background(.ultraThinMaterial)
        }
        .sheet(item: $store.activeSidebarModal) { modal in
            SidebarModalHost(modal: modal)
                .environmentObject(store)
        }
    }

    private func sidebarUtilityButton(title: String, systemImage: String, badgeText: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let badge = badgeText {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.green, in: Capsule())
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Stage Detail

    private var stageDetailView: some View {
        VStack(spacing: 0) {
            nowPlayingBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(0..<4, id: \.self) { rowIdx in
                        rowSection(rowIdx)
                    }
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .contentShape(Rectangle())
            .onTapGesture {
                NSApp.keyWindow?.makeFirstResponder(nil)
                store.clearSoundSelection()
            }
        }
    }

    // MARK: - Now Playing Transport Bar

    private var nowPlayingBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((store.activePlayingSound?.swiftUIColor ?? store.settings.accent.color).opacity(0.18))
                        .frame(width: 36, height: 36)
                    Image(systemName: store.activePlayingSound != nil ? "waveform" : "music.note")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(store.activePlayingSound?.swiftUIColor ?? .secondary)
                        .symbolEffect(.variableColor.iterative, isActive: store.activePlayingSound != nil && audio.pausedIds.isEmpty)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.activePlayingSound?.name ?? (store.lang == .vi ? "Sẵn sàng phát" : "Ready to Play"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(
                        store.activePlayingSound != nil
                            ? (store.activePlayingSound!.isKaraoke ? "KARAOKE BEAT" : store.activePlayingSound!.playMode.shortLabel)
                            : (store.activeSet?.name ?? "Xiao Audio Stage")
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .frame(width: 170, alignment: .leading)
            }

            HStack(spacing: 8) {
                Text(formatTime(isScrubbing ? scrubValue : audio.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)

                StageScrubberBar(
                    currentTime: audio.currentTime,
                    duration: audio.currentDuration,
                    accentColor: store.activePlayingSound?.swiftUIColor ?? store.settings.accent.color,
                    isEnabled: store.activePlayingSound != nil,
                    isScrubbing: $isScrubbing,
                    scrubValue: $scrubValue,
                    onSeek: { target in
                        if let cue = store.activePlayingSound {
                            audio.seekActiveTrack(to: target, cue: cue)
                        }
                    }
                )
                .frame(height: 20)

                Text(formatTime(audio.currentDuration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .leading)
            }

            HStack(spacing: 6) {
                Button {
                    audio.togglePauseAll()
                } label: {
                    Label("Pause", systemImage: audio.pausedIds.isEmpty ? "pause.fill" : "play.fill")
                        .labelStyle(.iconOnly)
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.bordered)
                .help(store.lang == .vi ? "Tạm dừng tất cả (Space)" : "Pause All (Space)")

                Button {
                    audio.fadeAll(duration: 2.0)
                } label: {
                    Label("Fade All", systemImage: "chart.line.downtrend.xyaxis")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .help(store.lang == .vi ? "Giảm âm từ từ rồi tắt (Phím F)" : "Fade All Out (F)")

                Button(role: .destructive) {
                    audio.stopAll()
                } label: {
                    Label("Stop All", systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help(store.lang == .vi ? "Dừng toàn bộ ngay lập tức (Esc)" : "Stop All Immediately (Esc)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Keyboard Row Section (Single Row Horizontal Scaling)

    @ViewBuilder
    private func rowSection(_ rowIdx: Int) -> some View {
        let cues = store.soundsInRow(rowIdx)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(KeyboardRows.rowTitle(rowIdx, lang: store.lang))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                if !cues.isEmpty {
                    Text("(\(cues.count))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                Button {
                    store.importAudioFiles(toRow: rowIdx)
                } label: {
                    Label(store.lang == .vi ? "Thêm nhạc" : "Add Audio", systemImage: "plus.circle")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(store.settings.accent.color)
            }

            if cues.isEmpty {
                HStack {
                    Image(systemName: "arrow.down.doc")
                        .foregroundStyle(.tertiary)
                    Text(
                        store.lang == .vi
                            ? "Kéo thả file nhạc vào đây hoặc nhấn \"Thêm nhạc\""
                            : "Drag & drop audio files here or click \"Add Audio\""
                    )
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                        .foregroundStyle(.quaternary)
                )
            } else if store.settings.viewMode == .grid {
                // Single-line HStack: scales cards evenly within the row, never wraps down!
                HStack(spacing: 8) {
                    ForEach(Array(cues.enumerated()), id: \.element.id) { colIdx, cue in
                        SoundPadCard(
                            cue: cue,
                            keyLabel: KeyboardRows.keyLabel(row: rowIdx, index: colIdx),
                            isSelected: store.selectedSoundIds.contains(cue.id),
                            isPlaying: audio.isPlaying(cue.id),
                            isPaused: audio.pausedIds.contains(cue.id),
                            isSeparating: store.separatingIds.contains(cue.id),
                            progress: audio.trackProgress[cue.id] ?? 0,
                            triggerMode: store.settings.triggerMode,
                            onSelect: { isCmd in store.selectSound(cue.id, toggle: isCmd) },
                            onTrigger: { store.triggerSound(cue) },
                            onTrim: { store.openTrimmer(for: cue) },
                            onDelete: {
                                if store.selectedSoundIds.count > 1 && store.selectedSoundIds.contains(cue.id) {
                                    store.deleteSelectedSounds()
                                } else {
                                    store.deleteSound(cue.id)
                                }
                            },
                            onSeparate: { store.separateVocals(for: cue) }
                        )
                        .frame(minWidth: 0, maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 6) {
                    ForEach(Array(cues.enumerated()), id: \.element.id) { colIdx, cue in
                        SoundListRow(
                            cue: cue,
                            keyLabel: KeyboardRows.keyLabel(row: rowIdx, index: colIdx),
                            isSelected: store.selectedSoundIds.contains(cue.id),
                            isPlaying: audio.isPlaying(cue.id),
                            progress: audio.trackProgress[cue.id] ?? 0,
                            triggerMode: store.settings.triggerMode,
                            onSelect: { isCmd in store.selectSound(cue.id, toggle: isCmd) },
                            onTrigger: { store.triggerSound(cue) },
                            onTrim: { store.openTrimmer(for: cue) },
                            onDelete: {
                                if store.selectedSoundIds.count > 1 && store.selectedSoundIds.contains(cue.id) {
                                    store.deleteSelectedSounds()
                                } else {
                                    store.deleteSound(cue.id)
                                }
                            }
                        )
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let audioExts: Set<String> = ["mp3", "wav", "m4a", "aiff", "aif", "flac", "ogg", "caf"]
            let valid = urls.filter { audioExts.contains($0.pathExtension.lowercased()) }
            guard !valid.isEmpty else { return false }
            store.addAudioURLs(valid, toRow: rowIdx)
            return true
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                store.openXASFile()
            } label: {
                Label(store.lang == .vi ? "Mở .xas" : "Open .xas", systemImage: "folder")
            }
            .help(store.lang == .vi ? "Mở tệp chương trình .xas (⌘O)" : "Open .xas Set File (⌘O)")

            Button {
                store.saveActiveSetToXAS(isSaveAs: false)
            } label: {
                Label(store.lang == .vi ? "Lưu" : "Save", systemImage: "square.and.arrow.down")
            }
            .help(store.lang == .vi ? "Lưu nhanh vào tệp .xas (⌘S)" : "Save Set to .xas (⌘S)")

            Button {
                store.importAudioFiles(toRow: 0)
            } label: {
                Label(store.lang == .vi ? "Thêm nhạc" : "Add Audio", systemImage: "plus")
            }
            .help(store.lang == .vi ? "Thêm bài nhạc từ máy tính (⌘I)" : "Import Audio Files (⌘I)")

            Picker(
                "",
                selection: Binding(
                    get: { store.settings.viewMode },
                    set: { val in
                        store.settings.viewMode = val
                        store.saveSettings()
                    }
                )
            ) {
                Image(systemName: "square.grid.2x2").tag(StageViewMode.grid)
                Image(systemName: "list.bullet").tag(StageViewMode.list)
            }
            .pickerStyle(.segmented)
            .frame(width: 72)

            Button {
                store.showAudioDeviceSheet = true
            } label: {
                Label(store.lang == .vi ? "Loa đầu ra" : "Output Device", systemImage: "hifispeaker")
            }
            .help(store.lang == .vi ? "Chọn thiết bị âm thanh đầu ra" : "Audio Output Device")

            HStack(spacing: 4) {
                Image(systemName: audio.masterVolume > 0.01 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { audio.masterVolume },
                        set: { val in
                            audio.masterVolume = val
                            store.saveSettings()
                        }
                    ),
                    in: 0...1.5
                )
                .frame(width: 76)
            }

            Button {
                store.showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help(store.lang == .vi ? "Ẩn / Hiện cột Chi tiết" : "Toggle Inspector")
        }
    }

    // MARK: - Toast Banner

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.style == .success ? "checkmark.circle.fill" : (toast.style == .error ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                .foregroundStyle(toast.style == .success ? .green : (toast.style == .error ? .red : store.settings.accent.color))
            Text(toast.text)
                .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
    }

    // MARK: - Keyboard Shortcut Monitor

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if !mods.isEmpty { return event }

            if let responder = NSApp.keyWindow?.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }

            switch event.keyCode {
            case 49: // Space
                Task { @MainActor in store.audio.togglePauseAll() }
                return nil
            case 53: // Esc
                Task { @MainActor in store.audio.stopAll() }
                return nil
            case 51, 117: // Backspace / Forward Delete
                if !store.selectedSoundIds.isEmpty || store.selectedSoundId != nil {
                    Task { @MainActor in store.deleteSelectedSounds() }
                    return nil
                }
            default:
                if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                    let upper = chars.uppercased()
                    if upper == "F" && store.handleKeyPress("F") == false {
                        Task { @MainActor in store.audio.fadeAll(duration: 2.0) }
                        return nil
                    }
                    if store.handleKeyPress(upper) {
                        return nil
                    }
                }
            }
            return event
        }
    }
}

// MARK: - Apple-Native Precision Scrubber Bar

struct StageScrubberBar: View {
    let currentTime: Double
    let duration: Double
    let accentColor: Color
    let isEnabled: Bool
    @Binding var isScrubbing: Bool
    @Binding var scrubValue: Double
    let onSeek: (Double) -> Void

    @State private var isHovered = false

    private var displayedTime: Double {
        isScrubbing ? scrubValue : currentTime
    }

    private var progress: Double {
        guard duration > 0.01 else { return 0 }
        return max(0, min(1, displayedTime / duration))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let trackH: CGFloat = (isHovered || isScrubbing) && isEnabled ? 6 : 4
            let knobSize: CGFloat = (isHovered || isScrubbing) && isEnabled ? 13 : 10
            let thumbX = max(0, min(width - knobSize, CGFloat(progress) * (width - knobSize)))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(isEnabled ? 0.14 : 0.08))
                    .frame(height: trackH)

                if isEnabled {
                    Capsule()
                        .fill(accentColor)
                        .frame(width: max(trackH, CGFloat(progress) * width), height: trackH)

                    Circle()
                        .fill(Color.white)
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .overlay(Circle().strokeBorder(accentColor.opacity(0.45), lineWidth: 1))
                        .offset(x: thumbX)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled, duration > 0.01 else { return }
                        isScrubbing = true
                        let ratio = max(0, min(1, Double(value.location.x / width)))
                        scrubValue = ratio * duration
                    }
                    .onEnded { value in
                        guard isEnabled, duration > 0.01 else {
                            isScrubbing = false
                            return
                        }
                        let ratio = max(0, min(1, Double(value.location.x / width)))
                        let target = ratio * duration
                        scrubValue = target
                        onSeek(target)
                        isScrubbing = false
                    }
            )
            .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

// MARK: - Sound Pad Card (Apple Native Tile with Waveform & Zero-Latency Click)

struct SoundPadCard: View {
    let cue: SoundCue
    let keyLabel: String?
    let isSelected: Bool
    let isPlaying: Bool
    let isPaused: Bool
    let isSeparating: Bool
    let progress: Double
    let triggerMode: TriggerMode
    let onSelect: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void
    let onTrim: () -> Void
    let onDelete: () -> Void
    let onSeparate: () -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cue.swiftUIColor.opacity(isPlaying ? 0.20 : (isHovered ? 0.11 : 0.05)))

            if isPlaying || isPaused {
                GeometryReader { geo in
                    Rectangle()
                        .fill(cue.swiftUIColor.opacity(0.18))
                        .frame(width: geo.size.width * CGFloat(progress))
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if let key = keyLabel {
                        Text(key)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 21, height: 21)
                            .background(
                                isPlaying ? cue.swiftUIColor : Color.primary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .foregroundStyle(isPlaying ? .white : .primary)
                    }

                    Spacer(minLength: 2)

                    if isSeparating {
                        ProgressView()
                            .controlSize(.mini)
                    } else if cue.hasInstrumental {
                        Text(cue.isKaraoke ? "KAO" : "BEAT")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(
                                (cue.isKaraoke ? Color.purple : Color.green).opacity(0.2),
                                in: Capsule()
                            )
                            .foregroundStyle(cue.isKaraoke ? .purple : .green)
                    }

                    if cue.loop {
                        Image(systemName: "repeat")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(cue.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                WaveformBarsView(
                    peaks: cue.peaks,
                    color: cue.swiftUIColor,
                    progress: progress,
                    isPlaying: isPlaying || isPaused
                )
                .frame(height: 28)

                HStack(spacing: 4) {
                    Text(cue.playMode.shortLabel)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(formatTime(cue.duration))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)

            // Instant AppKit mouseDown layer (eliminates SwiftUI 350ms double-tap delay)
            InstantClickOverlay(
                triggerMode: triggerMode,
                onSingleClick: onSelect,
                onTrigger: onTrigger
            )
        }
        .frame(height: 118)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? cue.swiftUIColor : (isPlaying ? cue.swiftUIColor.opacity(0.75) : Color.primary.opacity(0.08)),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .shadow(color: isPlaying ? cue.swiftUIColor.opacity(0.20) : .black.opacity(0.04), radius: isPlaying ? 8 : 3, y: 2)
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(isPlaying ? "Dừng / Stop" : "Phát / Play", action: onTrigger)
            Button("✂️ Cắt / Trim bài nhạc", action: onTrim)
            Button("⚡ Tách Vocal AI / Separate AI", action: onSeparate)
            Divider()
            Button("Xóa / Delete", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Sound List Row

struct SoundListRow: View {
    let cue: SoundCue
    let keyLabel: String?
    let isSelected: Bool
    let isPlaying: Bool
    let progress: Double
    let triggerMode: TriggerMode
    let onSelect: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void
    let onTrim: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack {
            HStack(spacing: 12) {
                if let key = keyLabel {
                    Text(key)
                        .font(.caption.bold())
                        .frame(width: 24, height: 24)
                        .background(isPlaying ? cue.swiftUIColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(isPlaying ? .white : .primary)
                }

                Circle()
                    .fill(cue.swiftUIColor)
                    .frame(width: 8, height: 8)

                Text(cue.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .frame(minWidth: 120, alignment: .leading)

                WaveformBarsView(
                    peaks: cue.peaks,
                    color: cue.swiftUIColor,
                    progress: progress,
                    isPlaying: isPlaying
                )
                .frame(maxWidth: 180)
                .frame(height: 22)

                Spacer()

                if cue.hasInstrumental {
                    Text(cue.isKaraoke ? "KARAOKE" : "BEAT")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.purple.opacity(0.18), in: Capsule())
                        .foregroundStyle(.purple)
                }

                Text(cue.playMode.shortLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .trailing)

                Text(formatTime(cue.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)

                Button(action: onTrigger) {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                        .frame(width: 20)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            InstantClickOverlay(
                triggerMode: triggerMode,
                onSingleClick: onSelect,
                onTrigger: onTrigger
            )
            .padding(.trailing, 34) // Leave play button clickable directly
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? cue.swiftUIColor.opacity(0.14) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? cue.swiftUIColor : .clear, lineWidth: 1.5)
        )
        .contextMenu {
            Button(isPlaying ? "Dừng / Stop" : "Phát / Play", action: onTrigger)
            Button("✂️ Cắt / Trim bài nhạc", action: onTrim)
            Divider()
            Button("Xóa / Delete", role: .destructive, action: onDelete)
        }
    }
}
