import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Zero-Latency Native Mouse Click + Drag Source Detector

struct InstantClickOverlay: NSViewRepresentable {
    let triggerMode: TriggerMode
    let dragPayload: String?
    let onSingleClick: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void
    var onDragStart: (() -> Void)? = nil
    var onDragEnd: (() -> Void)? = nil

    func makeNSView(context: Context) -> ClickCatcherView {
        let view = ClickCatcherView()
        view.triggerMode = triggerMode
        view.dragPayload = dragPayload
        view.onSingleClick = onSingleClick
        view.onTrigger = onTrigger
        view.onDragStart = onDragStart
        view.onDragEnd = onDragEnd
        return view
    }

    func updateNSView(_ nsView: ClickCatcherView, context: Context) {
        nsView.triggerMode = triggerMode
        nsView.dragPayload = dragPayload
        nsView.onSingleClick = onSingleClick
        nsView.onTrigger = onTrigger
        nsView.onDragStart = onDragStart
        nsView.onDragEnd = onDragEnd
    }

    final class ClickCatcherView: NSView, NSDraggingSource {
        var triggerMode: TriggerMode = .doubleClick
        var dragPayload: String? = nil
        var onSingleClick: ((_ isCommandPressed: Bool) -> Void)?
        var onTrigger: (() -> Void)?
        var onDragStart: (() -> Void)?
        var onDragEnd: (() -> Void)?

        private var mouseDownEvent: NSEvent?
        private var mouseDownPoint: NSPoint = .zero
        private var didStartDrag: Bool = false
        private var isCmdOnDown: Bool = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = convert(point, from: superview)
            return bounds.contains(local) ? self : nil
        }

        override func mouseDown(with event: NSEvent) {
            if window?.firstResponder is NSTextView || window?.firstResponder is NSTextField {
                window?.makeFirstResponder(nil)
            }
            mouseDownEvent = event
            mouseDownPoint = event.locationInWindow
            didStartDrag = false
            isCmdOnDown = event.modifierFlags.contains(.command)

            onSingleClick?(isCmdOnDown)
            if !isCmdOnDown && triggerMode == .doubleClick && event.clickCount >= 2 {
                onTrigger?()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard !didStartDrag, let payload = dragPayload, !payload.isEmpty else { return }
            let dx = event.locationInWindow.x - mouseDownPoint.x
            let dy = event.locationInWindow.y - mouseDownPoint.y
            guard hypot(dx, dy) > 6.0 else { return }

            didStartDrag = true
            let pbItem = NSPasteboardItem()
            pbItem.setString(payload, forType: .string)
            let dragItem = NSDraggingItem(pasteboardWriter: pbItem)

            let snapshotView = superview ?? self
            let snapBounds = snapshotView.bounds
            if snapBounds.width > 2, snapBounds.height > 2,
               let rep = snapshotView.bitmapImageRepForCachingDisplay(in: snapBounds) {
                snapshotView.cacheDisplay(in: snapBounds, to: rep)
                let img = NSImage(size: snapBounds.size)
                img.addRepresentation(rep)
                dragItem.setDraggingFrame(bounds, contents: img)
            } else {
                dragItem.setDraggingFrame(bounds, contents: nil)
            }

            onDragStart?()
            beginDraggingSession(with: [dragItem], event: mouseDownEvent ?? event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            if !didStartDrag && !isCmdOnDown && triggerMode == .singleClick {
                onTrigger?()
            }
            mouseDownEvent = nil
            didStartDrag = false
        }

        override func rightMouseDown(with event: NSEvent) {
            // Pass right-click straight through to SwiftUI contextMenu
            nextResponder?.rightMouseDown(with: event)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            didStartDrag = false
            onDragEnd?()
        }
    }
}

// MARK: - Native Waveform Bars View (Static Cached + Isolated Playback Progress)

private let defaultWaveformPlaceholderPeaks: [Float] = [
    0.2, 0.35, 0.5, 0.3, 0.65, 0.45, 0.8, 0.55, 0.4, 0.7, 0.5, 0.35, 0.6, 0.75, 0.4, 0.25,
    0.5, 0.65, 0.35, 0.55, 0.7, 0.45, 0.3, 0.6, 0.4, 0.5, 0.3, 0.2
]

struct WaveformCanvas: View {
    let peaks: [Float]
    let color: Color
    let progress: Double
    let isPlaying: Bool

    var body: some View {
        Canvas { ctx, size in
            let bars = peaks.isEmpty ? defaultWaveformPlaceholderPeaks : peaks
            let count = bars.count
            guard count > 0, size.width > 4, size.height > 4 else { return }

            let gap = size.width / CGFloat(count)
            let barW = max(1.4, gap * 0.62)
            let corner = CGSize(width: barW / 2, height: barW / 2)
            let midY = size.height / 2

            if isPlaying {
                var playedPath = Path()
                var unplayedPath = Path()
                for i in 0..<count {
                    let normX = Double(i) / Double(count)
                    let amp = CGFloat(max(0.08, min(1.0, bars[i])))
                    let barH = max(2.5, amp * size.height * 0.88)
                    let x = CGFloat(i) * gap + (gap - barW) / 2
                    let y = midY - barH / 2
                    let rect = CGRect(x: x, y: y, width: barW, height: barH)
                    if normX <= progress {
                        playedPath.addRoundedRect(in: rect, cornerSize: corner)
                    } else {
                        unplayedPath.addRoundedRect(in: rect, cornerSize: corner)
                    }
                }
                ctx.fill(unplayedPath, with: .color(color.opacity(0.28)))
                ctx.fill(playedPath, with: .color(color))
            } else {
                var basePath = Path()
                for i in 0..<count {
                    let amp = CGFloat(max(0.08, min(1.0, bars[i])))
                    let barH = max(2.5, amp * size.height * 0.88)
                    let x = CGFloat(i) * gap + (gap - barW) / 2
                    let y = midY - barH / 2
                    let rect = CGRect(x: x, y: y, width: barW, height: barH)
                    basePath.addRoundedRect(in: rect, cornerSize: corner)
                }
                ctx.fill(basePath, with: .color(color.opacity(peaks.isEmpty ? 0.22 : 0.52)))
            }
        }
    }
}

struct StaticWaveformBarsView: View, Equatable {
    let peaks: [Float]
    let color: Color

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.peaks == rhs.peaks && lhs.color == rhs.color
    }

    var body: some View {
        WaveformCanvas(peaks: peaks, color: color, progress: 0, isPlaying: false)
            .drawingGroup()
    }
}

struct PlayingWaveformBarsView: View {
    let peaks: [Float]
    let color: Color
    let cueId: UUID
    @ObservedObject var progressModel: AudioProgressModel

    var body: some View {
        let p = max(0.0001, min(1.0, CGFloat(progressModel.trackProgress[cueId] ?? 0)))
        ZStack(alignment: .leading) {
            StaticWaveformBarsView(peaks: peaks, color: color.opacity(0.28))
                .equatable()
            StaticWaveformBarsView(peaks: peaks, color: color)
                .equatable()
                .mask(alignment: .leading) {
                    Rectangle()
                        .scaleEffect(x: p, y: 1, anchor: .leading)
                }
        }
    }
}

struct PlayingCardProgressOverlay: View {
    let cueId: UUID
    let color: Color
    @ObservedObject var progressModel: AudioProgressModel

    var body: some View {
        let p = max(0.0001, min(1.0, CGFloat(progressModel.trackProgress[cueId] ?? 0)))
        Rectangle()
            .fill(color.opacity(0.18))
            .scaleEffect(x: p, y: 1, anchor: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct NowPlayingScrubberCluster: View {
    @ObservedObject var progressModel: AudioProgressModel
    let accentColor: Color
    let isEnabled: Bool
    let onSeek: (Double) -> Void

    @State private var isScrubbing: Bool = false
    @State private var scrubValue: Double = 0

    var body: some View {
        HStack(spacing: 8) {
            Text(formatTime(isScrubbing ? scrubValue : progressModel.currentTime))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            StageScrubberBar(
                currentTime: progressModel.currentTime,
                duration: progressModel.currentDuration,
                accentColor: accentColor,
                isEnabled: isEnabled,
                isScrubbing: $isScrubbing,
                scrubValue: $scrubValue,
                onSeek: onSeek
            )
            .frame(height: 20)

            Text(formatTime(progressModel.currentDuration))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
        }
    }
}

// MARK: - Keyboard & Focus Guard (Prevents Launch Auto-Focus into Set Name)

@MainActor
final class KeyboardAndFocusCoordinator: ObservableObject {
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    var allowTextInputFocus: Bool = false
    var isRenamingSidebar: Bool = false

    func clearTextFocus(_ window: NSWindow? = NSApp.keyWindow) {
        allowTextInputFocus = false
        guard let win = window, win.canBecomeMain, win.sheetParent == nil else { return }
        if win.firstResponder is NSTextView || win.firstResponder is NSTextField {
            win.makeFirstResponder(nil)
        }
    }

    func scheduleInitialFocusClear() {
        for delay in [0.0, 0.08, 0.22, 0.50] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.allowTextInputFocus, !self.isRenamingSidebar else { return }
                self.clearTextFocus()
            }
        }
    }

    private static func isEditableTextControl(_ view: NSView) -> Bool {
        var current: NSView? = view
        for _ in 0..<8 {
            guard let v = current else { break }
            if let tf = v as? NSTextField, tf.isEditable { return true }
            if let tv = v as? NSTextView, tv.isEditable { return true }
            if v is NSSearchField { return true }
            current = v.superview
        }
        return false
    }

    func install(store: AppStore) {
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self else { return event }
                guard let win = event.window, win.canBecomeMain, win.sheetParent == nil else {
                    return event
                }
                if let contentView = win.contentView {
                    let pt = contentView.convert(event.locationInWindow, from: nil)
                    if let hit = contentView.hitTest(pt), Self.isEditableTextControl(hit) {
                        self.allowTextInputFocus = true
                    } else {
                        self.allowTextInputFocus = false
                        if !self.isRenamingSidebar && (win.firstResponder is NSTextView || win.firstResponder is NSTextField) {
                            win.makeFirstResponder(nil)
                        }
                    }
                }
                return event
            }
        }

        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
                guard let self, let store else { return event }

                if event.modifierFlags.contains(.command),
                   event.charactersIgnoringModifiers?.lowercased() == "f" {
                    self.allowTextInputFocus = true
                    return event
                }

                if event.keyCode == 48 { // Tab
                    self.allowTextInputFocus = true
                    return event
                }

                let mods = event.modifierFlags.intersection([.command, .control, .option])
                if !mods.isEmpty { return event }

                let keyWin = event.window ?? NSApp.keyWindow
                if let keyWin,
                   !keyWin.canBecomeMain || keyWin.sheetParent != nil || keyWin.attachedSheet != nil {
                    return event
                }
                if store.trimmerTargetCue != nil || store.showYouTubeSheet || store.activeSidebarModal != nil || store.showAudioDeviceSheet {
                    return event
                }

                if let responder = keyWin?.firstResponder,
                   responder is NSTextView || responder is NSTextField {
                    if self.allowTextInputFocus || self.isRenamingSidebar {
                        return event
                    }
                    // Drop any automatic focus AppKit assigned on launch/transition so hotkeys play audio immediately
                    keyWin?.makeFirstResponder(nil)
                }

                switch event.keyCode {
                case 49: // Space
                    if !event.isARepeat {
                        Task { @MainActor in store.audio.togglePauseAll() }
                    }
                    return nil
                case 53: // Esc
                    if !event.isARepeat {
                        Task { @MainActor in store.audio.stopAll() }
                    }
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
                            if !event.isARepeat {
                                Task { @MainActor in store.audio.fadeAll(duration: 2.0) }
                            }
                            return nil
                        }
                        if !event.isARepeat && store.handleKeyPress(upper) {
                            return nil
                        }
                    }
                }
                return event
            }
        }
    }

    func uninstall() {
        if let km = keyMonitor {
            NSEvent.removeMonitor(km)
            keyMonitor = nil
        }
        if let mm = mouseMonitor {
            NSEvent.removeMonitor(mm)
            mouseMonitor = nil
        }
    }
}

// MARK: - Main Content View

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager
    @StateObject private var focusCoordinator = KeyboardAndFocusCoordinator()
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
        .sheet(isPresented: $store.showYouTubeSheet) {
            YouTubeEmbedSheet(initialRow: store.youtubeTargetRow)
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
            focusCoordinator.install(store: store)
            focusCoordinator.scheduleInitialFocusClear()
        }
        .onDisappear {
            focusCoordinator.uninstall()
        }
        .onChange(of: renamingSetId) { _, newVal in
            let active = (newVal != nil)
            focusCoordinator.isRenamingSidebar = active
            focusCoordinator.allowTextInputFocus = active
            if !active {
                DispatchQueue.main.async {
                    focusCoordinator.clearTextFocus()
                }
            }
        }
        .onChange(of: store.activeSetId) { _, _ in
            if renamingSetId == nil {
                DispatchQueue.main.async {
                    focusCoordinator.clearTextFocus()
                }
            }
        }
        .onChange(of: store.selectedSoundId) { _, newVal in
            if newVal == nil && renamingSetId == nil {
                DispatchQueue.main.async {
                    focusCoordinator.clearTextFocus()
                }
            }
        }
    }

    // MARK: - Sidebar (Event Sets)

    private var appBrandLogoImage: NSImage? {
        if let url = Bundle.main.url(forResource: "AppLogo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }

    private var sidebarBrandHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                if let logo = appBrandLogoImage {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(3)
                } else {
                    Image(systemName: "music.note.house.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(store.settings.accent.color)
                }
            }
            .frame(width: 34, height: 34)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text("Xiao Audio Stage")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(
                    store.isLicensed
                        ? (store.lang == .vi ? "Bản quyền Pro" : "Pro License")
                        : (store.lang == .vi ? "Bản Miễn phí" : "Free Edition")
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(store.isLicensed ? .green : .secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            sidebarBrandHeader
            Divider()
                .padding(.horizontal, 12)
                .padding(.bottom, 2)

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
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text("\(set.sounds.count)")
                                .font(.caption.monospacedDigit().weight(.semibold))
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
                    title: store.isLicensed
                        ? (store.lang == .vi ? "Bản quyền: Đã kích hoạt" : "License: Activated")
                        : (store.lang == .vi ? "Bản quyền: Miễn phí (3 bài)" : "License: Free (3 tracks)"),
                    systemImage: store.isLicensed ? "checkmark.seal.fill" : "lock.fill",
                    badgeText: store.isLicensed ? "PRO" : nil,
                    badgeColor: .blue
                ) {
                    store.activeSidebarModal = .license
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
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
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

    private func sidebarUtilityButton(title: String, systemImage: String, badgeText: String? = nil, badgeColor: Color = .green, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let badge = badgeText {
                    Text(badge)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(badgeColor, in: Capsule())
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
            GeometryReader { geo in
                let rowAvailableWidth = max(240, geo.size.width - 38)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(0..<4, id: \.self) { rowIdx in
                            rowSection(rowIdx, availableWidth: rowAvailableWidth)
                        }
                    }
                    .padding(18)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .contentShape(Rectangle())
            .onTapGesture {
                focusCoordinator.clearTextFocus()
                store.clearSoundSelectionIfBackgroundTap()
            }
            Divider()
            TrackEQPanelView()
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
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .frame(minWidth: 100, idealWidth: 170, maxWidth: 170, alignment: .leading)
            }

            NowPlayingScrubberCluster(
                progressModel: audio.progressModel,
                accentColor: store.activePlayingSound?.swiftUIColor ?? store.settings.accent.color,
                isEnabled: store.activePlayingSound != nil,
                onSeek: { target in
                    if let cue = store.activePlayingSound {
                        audio.seekActiveTrack(to: target, cue: cue)
                    }
                }
            )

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

    // MARK: - Keyboard Row Section (Responsive Scaling + Auto-Wrap)

    @ViewBuilder
    private func rowSection(_ rowIdx: Int, availableWidth: CGFloat) -> some View {
        let cues = store.soundsInRow(rowIdx)
        let isRowLocked = store.isRowLocked(rowIdx)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(KeyboardRows.rowTitle(rowIdx, lang: store.lang))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isRowLocked ? .tertiary : .secondary)
                    .textCase(.uppercase)

                if rowIdx == 0 && !store.isLicensed {
                    Text("(\(cues.count)/3 \(store.lang == .vi ? "Miễn phí" : "Free"))")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(cues.count >= 3 ? .orange : .secondary)
                } else if !cues.isEmpty {
                    Text("(\(cues.count))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if isRowLocked {
                    Label(store.lang == .vi ? "Đã khóa • Bản Pro" : "Locked • Pro", systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                }

                Spacer()

                if isRowLocked {
                    Button {
                        store.openLicenseModal()
                    } label: {
                        Label(store.lang == .vi ? "Mở khóa Hàng \(rowIdx + 1)" : "Unlock Row \(rowIdx + 1)", systemImage: "lock.open.fill")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.orange)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            store.openYouTubeImport(toRow: rowIdx)
                        } label: {
                            Label("YouTube", systemImage: "play.rectangle.fill")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                        .help(store.lang == .vi ? "Nhúng link YouTube vào Hàng \(rowIdx + 1)" : "Embed YouTube link into Row \(rowIdx + 1)")

                        Button {
                            store.importAudioFiles(toRow: rowIdx)
                        } label: {
                            Label(
                                (rowIdx == 0 && !store.isLicensed && cues.count >= 3)
                                    ? (store.lang == .vi ? "Mở khóa thêm ô" : "Unlock more slots")
                                    : (store.lang == .vi ? "Thêm nhạc" : "Add Audio"),
                                systemImage: (rowIdx == 0 && !store.isLicensed && cues.count >= 3) ? "lock.fill" : "plus.circle"
                            )
                            .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle((rowIdx == 0 && !store.isLicensed && cues.count >= 3) ? .orange : store.settings.accent.color)
                    }
                }
            }

            if cues.isEmpty {
                Button {
                    if isRowLocked {
                        store.openLicenseModal()
                    } else {
                        store.importAudioFiles(toRow: rowIdx)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isRowLocked ? "lock.fill" : "arrow.down.doc")
                            .foregroundStyle(isRowLocked ? Color.orange : Color.secondary.opacity(0.5))
                        Text(
                            isRowLocked
                                ? (store.lang == .vi
                                    ? "Hàng \(rowIdx + 1) bị khóa ở bản Miễn phí (chỉ dùng 3 bài Hàng 1) — Nhấn để kích hoạt Pro"
                                    : "Row \(rowIdx + 1) is locked in Free version (3 tracks max in Row 1) — Click to activate Pro")
                                : (store.lang == .vi
                                    ? "Kéo thả file nhạc vào đây hoặc nhấn \"Thêm nhạc\""
                                    : "Drag & drop audio files here or click \"Add Audio\"")
                        )
                        .font(.subheadline)
                        .foregroundStyle(isRowLocked ? Color.orange.opacity(0.9) : Color.secondary.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isRowLocked ? Color.orange.opacity(0.04) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                            .foregroundStyle(isRowLocked ? Color.orange.opacity(0.35) : Color.secondary.opacity(0.25))
                    )
                }
                .buttonStyle(.plain)
            } else if store.settings.viewMode == .grid {
                let hasFreeLockCard = (rowIdx == 0 && !store.isLicensed)
                let totalSlots = max(1, cues.count + (hasFreeLockCard ? 1 : 0))
                let spacing: CGFloat = availableWidth < 600 ? 6 : 8
                let minCardWidth: CGFloat = 82
                let maxColsFit = max(1, Int((availableWidth + spacing) / (minCardWidth + spacing)))
                let columnsCount = min(totalSlots, maxColsFit)
                let cardWidth = max(minCardWidth, (availableWidth - CGFloat(max(0, columnsCount - 1)) * spacing) / CGFloat(columnsCount))
                let yieldMagnitude: CGFloat = (columnsCount >= totalSlots && cardWidth >= 100) ? 14 : 6
                let gridColumns = Array(
                    repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: spacing, alignment: .top),
                    count: columnsCount
                )

                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: spacing) {
                    ForEach(Array(cues.enumerated()), id: \.element.id) { colIdx, cue in
                        let cueLocked = !store.isSoundUnlocked(cue)
                        let yieldInfo = computeYieldEffect(forRowCues: cues, colIdx: colIdx, cueId: cue.id, shiftAmount: yieldMagnitude)
                        SoundPadCard(
                            cue: cue,
                            keyLabel: KeyboardRows.keyLabel(row: rowIdx, index: colIdx),
                            isSelected: store.selectedSoundIds.contains(cue.id),
                            isPlaying: audio.isPlaying(cue.id),
                            isPaused: audio.pausedIds.contains(cue.id),
                            isSeparating: store.separatingIds.contains(cue.id),
                            isLocked: cueLocked,
                            cardWidth: cardWidth,
                            isBeingDragged: store.draggingCueId == cue.id,
                            yieldOffsetX: yieldInfo.offsetX,
                            insertIndicatorSide: yieldInfo.indicatorSide,
                            progressModel: audio.progressModel,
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
                            onSeparate: { store.separateVocals(for: cue) },
                            onDragStart: { store.draggingCueId = cue.id },
                            onDragEnd: {
                                store.draggingCueId = nil
                                store.dragHoverCueId = nil
                            },
                            onHoverTargeted: { targeted in
                                if targeted {
                                    store.dragHoverCueId = cue.id
                                } else if store.dragHoverCueId == cue.id {
                                    store.dragHoverCueId = nil
                                }
                            },
                            onDropCue: { draggedId in
                                store.moveSound(id: draggedId, toRow: rowIdx, ontoTargetId: cue.id)
                            }
                        )
                    }

                    if hasFreeLockCard {
                        Button {
                            store.openLicenseModal()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.orange)
                                Text(store.lang == .vi ? "Ô 4–10 bị khóa" : "Slots 4–10 Locked")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                Text(store.lang == .vi ? "Kích hoạt Pro để mở" : "Activate Pro to unlock")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 6)
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .frame(height: cardWidth < 88 ? 114 : 124)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.orange.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                                    .foregroundStyle(Color.orange.opacity(0.45))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(cues.enumerated()), id: \.element.id) { colIdx, cue in
                        let cueLocked = !store.isSoundUnlocked(cue)
                        SoundListRow(
                            cue: cue,
                            keyLabel: KeyboardRows.keyLabel(row: rowIdx, index: colIdx),
                            isSelected: store.selectedSoundIds.contains(cue.id),
                            isPlaying: audio.isPlaying(cue.id),
                            isPaused: audio.pausedIds.contains(cue.id),
                            isLocked: cueLocked,
                            progressModel: audio.progressModel,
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
                            onDropCue: { draggedId in
                                store.moveSound(id: draggedId, toRow: rowIdx, ontoTargetId: cue.id)
                            }
                        )
                    }
                }
            }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, raw.hasPrefix("XAS_CUE:"),
                  let draggedId = UUID(uuidString: String(raw.dropFirst("XAS_CUE:".count))) else {
                return false
            }
            store.moveSound(id: draggedId, toRow: rowIdx, ontoTargetId: nil)
            return true
        }
        .dropDestination(for: URL.self) { urls, _ in
            let ytLinks = urls.filter { YouTubeService.isYouTubeURL($0) }
            if !ytLinks.isEmpty {
                let raw = ytLinks.map(\.absoluteString).joined(separator: "\n")
                store.showToast(store.lang == .vi ? "Đang tải âm thanh từ YouTube..." : "Downloading YouTube audio...", style: .info)
                Task {
                    let res = await store.importYouTubeURLs(raw, toRow: rowIdx)
                    if let firstErr = res.errors.first {
                        store.showToast(firstErr, style: .error)
                    }
                }
                return true
            }
            let audioExts: Set<String> = ["mp3", "wav", "m4a", "aiff", "aif", "flac", "ogg", "caf"]
            let valid = urls.filter { audioExts.contains($0.pathExtension.lowercased()) }
            guard !valid.isEmpty else { return false }
            store.addAudioURLs(valid, toRow: rowIdx)
            return true
        }
    }

    private func computeYieldEffect(forRowCues cues: [SoundCue], colIdx: Int, cueId: UUID, shiftAmount: CGFloat = 14) -> (offsetX: CGFloat, indicatorSide: Int) {
        guard let dragId = store.draggingCueId,
              let hoverId = store.dragHoverCueId,
              dragId != hoverId,
              let hoverIdx = cues.firstIndex(where: { $0.id == hoverId }) else {
            return (0, 0)
        }

        if let srcIdx = cues.firstIndex(where: { $0.id == dragId }) {
            // Dragging inside the same row
            if srcIdx < hoverIdx {
                let offset: CGFloat = (colIdx > srcIdx && colIdx <= hoverIdx) ? -shiftAmount : 0
                let side = (colIdx == hoverIdx) ? 1 : 0 // right edge of target
                return (offset, side)
            } else {
                let offset: CGFloat = (colIdx >= hoverIdx && colIdx < srcIdx) ? shiftAmount : 0
                let side = (colIdx == hoverIdx) ? -1 : 0 // left edge of target
                return (offset, side)
            }
        } else {
            // Dragging from another row into this row
            let offset: CGFloat = colIdx >= hoverIdx ? shiftAmount : 0
            let side = (colIdx == hoverIdx) ? -1 : 0
            return (offset, side)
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

            Button {
                store.openYouTubeImport(toRow: 0)
            } label: {
                Label("YouTube", systemImage: "play.rectangle.fill")
            }
            .help(store.lang == .vi ? "Nhúng link YouTube thành ô nhạc (⌘Y)" : "Embed YouTube Link (⌘Y)")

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
    let isLocked: Bool
    var cardWidth: CGFloat = 120
    var isBeingDragged: Bool = false
    var yieldOffsetX: CGFloat = 0
    var insertIndicatorSide: Int = 0 // -1 = left, +1 = right, 0 = none
    let progressModel: AudioProgressModel
    let triggerMode: TriggerMode
    let onSelect: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void
    let onTrim: () -> Void
    let onDelete: () -> Void
    let onSeparate: () -> Void
    var onDragStart: (() -> Void)? = nil
    var onDragEnd: (() -> Void)? = nil
    var onHoverTargeted: ((Bool) -> Void)? = nil
    let onDropCue: (UUID) -> Void

    @State private var isHovered = false
    @State private var isDropTargeted = false

    private var hasStatusBadges: Bool {
        cue.hasCustomEQ || cue.youtubeUrl != nil || isSeparating || cue.hasInstrumental || cue.loop
    }

    @ViewBuilder
    private func badgePillStrip(compact: Bool) -> some View {
        let eqSize: CGFloat = compact ? 8.5 : 9.5
        let ytSize: CGFloat = compact ? 8.5 : 10
        let beatSize: CGFloat = compact ? 8.5 : 10.5
        let hPad: CGFloat = compact ? 3.5 : 5
        let vPad: CGFloat = compact ? 1.5 : 2

        HStack(spacing: compact ? 2 : 3) {
            if cue.hasCustomEQ {
                Text("EQ")
                    .font(.system(size: eqSize, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, compact ? 3.5 : 4.5)
                    .padding(.vertical, vPad)
                    .background(cue.swiftUIColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(cue.swiftUIColor)
            }

            if cue.youtubeUrl != nil {
                Text("YT")
                    .font(.system(size: ytSize, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .background(Color.red.opacity(0.18), in: Capsule())
                    .foregroundStyle(.red)
            }

            if isSeparating {
                ProgressView()
                    .controlSize(.mini)
            } else if cue.hasInstrumental {
                Text(compact ? (cue.isKaraoke ? "KR" : "BT") : (cue.isKaraoke ? "KAO" : "BEAT"))
                    .font(.system(size: beatSize, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .background(
                        (cue.isKaraoke ? Color.purple : Color.green).opacity(0.2),
                        in: Capsule()
                    )
                    .foregroundStyle(cue.isKaraoke ? .purple : .green)
            }

            if cue.loop {
                Image(systemName: "repeat")
                    .font(.system(size: compact ? 9.5 : 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: true)
    }

    @ViewBuilder
    private var compactBadgeDots: some View {
        HStack(spacing: 3) {
            if cue.hasCustomEQ {
                Circle().fill(cue.swiftUIColor).frame(width: 6, height: 6)
            }
            if cue.youtubeUrl != nil {
                Circle().fill(Color.red).frame(width: 6, height: 6)
            }
            if isSeparating {
                ProgressView().controlSize(.mini)
            } else if cue.hasInstrumental {
                Circle().fill(cue.isKaraoke ? Color.purple : Color.green).frame(width: 6, height: 6)
            }
            if cue.loop {
                Image(systemName: "repeat")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: true)
    }

    var body: some View {
        let isCompact = cardWidth < 108
        let isUltraCompact = cardWidth < 88
        let innerPadding: CGFloat = isUltraCompact ? 7 : (isCompact ? 8 : 10)
        let keySize: CGFloat = isUltraCompact ? 20 : (isCompact ? 21 : 23)
        let cardHeight: CGFloat = isUltraCompact ? 114 : 124

        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cue.swiftUIColor.opacity(isPlaying ? 0.22 : (isSelected ? 0.14 : (isHovered ? 0.10 : 0.05))))

            if isPlaying || isPaused {
                PlayingCardProgressOverlay(
                    cueId: cue.id,
                    color: cue.swiftUIColor,
                    progressModel: progressModel
                )
            }

            VStack(alignment: .leading, spacing: isUltraCompact ? 5 : 6) {
                HStack(spacing: 4) {
                    if let key = keyLabel {
                        Text(key)
                            .font(.system(size: isUltraCompact ? 11.5 : 12.5, weight: .bold, design: .rounded))
                            .frame(width: keySize, height: keySize)
                            .background(
                                (isPlaying || isSelected) ? cue.swiftUIColor : Color.primary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .foregroundStyle((isPlaying || isSelected) ? .white : .primary)
                            .layoutPriority(2)
                    }

                    if hasStatusBadges {
                        ViewThatFits(in: .horizontal) {
                            badgePillStrip(compact: false)
                            badgePillStrip(compact: true)
                            compactBadgeDots
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: keySize)

                Text(cue.name)
                    .font(.system(size: isUltraCompact ? 12 : (isCompact ? 12.5 : 13.5), weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Group {
                    if isPlaying || isPaused {
                        PlayingWaveformBarsView(
                            peaks: cue.peaks,
                            color: cue.swiftUIColor,
                            cueId: cue.id,
                            progressModel: progressModel
                        )
                    } else {
                        StaticWaveformBarsView(peaks: cue.peaks, color: cue.swiftUIColor)
                            .equatable()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: isUltraCompact ? 24 : 28)

                HStack(spacing: 3) {
                    Text(cue.playMode.shortLabel)
                        .font(.system(size: isUltraCompact ? 9.5 : 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    Text(formatTime(cue.duration))
                        .font(.system(size: isUltraCompact ? 10 : 11.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
            }
            .padding(innerPadding)

            // Instant AppKit mouseDown + drag-reorder layer
            InstantClickOverlay(
                triggerMode: triggerMode,
                dragPayload: isLocked ? nil : "XAS_CUE:\(cue.id.uuidString)",
                onSingleClick: onSelect,
                onTrigger: onTrigger,
                onDragStart: onDragStart,
                onDragEnd: onDragEnd
            )

            if isLocked {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.86))
                    .overlay {
                        VStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.orange)
                            Text("Bản Pro")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : (isSelected ? cue.swiftUIColor : (isPlaying ? cue.swiftUIColor.opacity(0.75) : Color.primary.opacity(0.08))),
                    lineWidth: (isSelected || isDropTargeted) ? 2.5 : 1
                )
        )
        .overlay(alignment: insertIndicatorSide >= 0 ? .trailing : .leading) {
            if insertIndicatorSide != 0 {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: cardHeight - 28)
                    .shadow(color: Color.accentColor.opacity(0.55), radius: 5)
                    .offset(x: insertIndicatorSide > 0 ? 5 : -5)
            }
        }
        .shadow(color: isPlaying ? cue.swiftUIColor.opacity(0.18) : .clear, radius: isPlaying ? 5 : 0, y: 1)
        .opacity(isBeingDragged ? 0.35 : 1.0)
        .offset(x: yieldOffsetX)
        .scaleEffect(isBeingDragged ? 0.94 : (isDropTargeted ? 1.02 : (isHovered ? 1.01 : 1.0)))
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: yieldOffsetX)
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: insertIndicatorSide)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, raw.hasPrefix("XAS_CUE:"),
                  let draggedId = UUID(uuidString: String(raw.dropFirst("XAS_CUE:".count))) else {
                return false
            }
            onDropCue(draggedId)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
            onHoverTargeted?(targeted)
        }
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
    let isPaused: Bool
    let isLocked: Bool
    let progressModel: AudioProgressModel
    let triggerMode: TriggerMode
    let onSelect: (_ isCommandPressed: Bool) -> Void
    let onTrigger: () -> Void
    let onTrim: () -> Void
    let onDelete: () -> Void
    let onDropCue: (UUID) -> Void

    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            HStack(spacing: 12) {
                if let key = keyLabel {
                    Text(key)
                        .font(.subheadline.bold())
                        .frame(width: 26, height: 26)
                        .background((isPlaying || isSelected) ? cue.swiftUIColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle((isPlaying || isSelected) ? .white : .primary)
                }

                Circle()
                    .fill(cue.swiftUIColor)
                    .frame(width: 8, height: 8)

                Text(cue.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .frame(minWidth: 120, alignment: .leading)

                Group {
                    if isPlaying || isPaused {
                        PlayingWaveformBarsView(
                            peaks: cue.peaks,
                            color: cue.swiftUIColor,
                            cueId: cue.id,
                            progressModel: progressModel
                        )
                    } else {
                        StaticWaveformBarsView(peaks: cue.peaks, color: cue.swiftUIColor)
                            .equatable()
                    }
                }
                .frame(maxWidth: 180)
                .frame(height: 22)

                Spacer()

                if cue.hasCustomEQ {
                    Text("EQ")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(cue.swiftUIColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(cue.swiftUIColor)
                }

                if cue.youtubeUrl != nil {
                    Text("YT")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.18), in: Capsule())
                        .foregroundStyle(.red)
                }

                if cue.hasInstrumental {
                    Text(cue.isKaraoke ? "KARAOKE" : "BEAT")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.purple.opacity(0.18), in: Capsule())
                        .foregroundStyle(.purple)
                }

                Text(cue.playMode.shortLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .trailing)

                Text(formatTime(cue.duration))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 50, alignment: .trailing)

                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }

                Button(action: onTrigger) {
                    Image(systemName: isLocked ? "lock.fill" : (isPlaying ? "stop.fill" : "play.fill"))
                        .frame(width: 20)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .opacity(isLocked ? 0.55 : 1.0)

            InstantClickOverlay(
                triggerMode: triggerMode,
                dragPayload: isLocked ? nil : "XAS_CUE:\(cue.id.uuidString)",
                onSingleClick: onSelect,
                onTrigger: onTrigger
            )
            .padding(.trailing, 34) // Leave play button clickable directly
        }
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? cue.swiftUIColor.opacity(0.14) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDropTargeted ? Color.accentColor : (isSelected ? cue.swiftUIColor : .clear), lineWidth: (isDropTargeted || isSelected) ? 1.5 : 0)
        )
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, raw.hasPrefix("XAS_CUE:"),
                  let draggedId = UUID(uuidString: String(raw.dropFirst("XAS_CUE:".count))) else {
                return false
            }
            onDropCue(draggedId)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .contextMenu {
            Button(isPlaying ? "Dừng / Stop" : "Phát / Play", action: onTrigger)
            Button("✂️ Cắt / Trim bài nhạc", action: onTrim)
            Divider()
            Button("Xóa / Delete", role: .destructive, action: onDelete)
        }
    }
}
