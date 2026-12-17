import SwiftUI
import AppKit

struct NativePushButton: NSViewRepresentable {
    let title: String
    let systemImage: String
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @MainActor @objc func tapped(_ sender: Any?) { action() }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> NSButton {
        let btn = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        btn.bezelStyle = .rounded
        btn.controlSize = .regular
        btn.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
        btn.imagePosition = .imageLeading
        btn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return btn
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
        nsView.title = title
        nsView.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
    }
}

struct InspectorPlayButton: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager
    let sound: SoundCue

    var body: some View {
        Button {
            store.triggerSound(sound)
        } label: {
            Label(
                audio.isPlaying(sound.id)
                    ? (store.lang == .vi ? "Dừng" : "Stop")
                    : (store.lang == .vi ? "Phát thử" : "Test Play"),
                systemImage: audio.isPlaying(sound.id) ? "stop.fill" : "play.fill"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

struct InspectorView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.selectedSoundIds.count > 1 {
                    batchInspector(store.selectedSounds)
                } else if let sound = store.selectedSound {
                    soundInspector(sound)
                } else if let set = store.activeSet {
                    setInspector(set)
                } else {
                    ContentUnavailableView(
                        store.lang == .vi ? "Chưa chọn mục nào" : "No Selection",
                        systemImage: "slider.horizontal.3",
                        description: Text(store.lang == .vi ? "Chọn một bài nhạc để tùy chỉnh chi tiết." : "Select a track to edit its properties.")
                    )
                    .padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Multi-Selection Batch Inspector

    @ViewBuilder
    private func batchInspector(_ sounds: [SoundCue]) -> some View {
        HStack {
            Label(
                store.lang == .vi ? "Đã chọn nhiều bài" : "Multiple Selection",
                systemImage: "checklist"
            )
            .font(.headline)
            Spacer()
            Text(store.lang == .vi ? "\(sounds.count) bài" : "\(sounds.count) tracks")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }

        VStack(alignment: .leading, spacing: 8) {
            Text(
                store.lang == .vi
                    ? "Giữ phím ⌘ + Click để chọn hoặc bỏ chọn thêm bài. Nhấn Delete để xóa nhanh."
                    : "Hold ⌘ + Click to toggle tracks. Press Delete to remove selected tracks."
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Divider()

            ForEach(sounds) { s in
                HStack(spacing: 8) {
                    Circle()
                        .fill(s.swiftUIColor)
                        .frame(width: 8, height: 8)
                    Text(s.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    Text(formatTime(s.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .inspectorCard()

        Button(role: .destructive) {
            store.deleteSelectedSounds()
        } label: {
            Label(
                store.lang == .vi ? "Xóa \(sounds.count) bài đã chọn (Delete)" : "Delete \(sounds.count) Selected Tracks",
                systemImage: "trash.fill"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .controlSize(.large)
    }

    // MARK: - Sound Inspector

    @ViewBuilder
    private func soundInspector(_ sound: SoundCue) -> some View {
        HStack {
            Label(
                store.lang == .vi ? "Chi tiết bài nhạc" : "Track Inspector",
                systemImage: "waveform.circle.fill"
            )
            .font(.headline)
            Spacer()
            if sound.duration > 0 {
                Text(formatTime(sound.duration))
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
        }

        // Name & Row
        VStack(alignment: .leading, spacing: 10) {
            Text(store.lang == .vi ? "Tên bài hát" : "Track Name")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(
                "",
                text: Binding(
                    get: { sound.name },
                    set: { val in store.updateSelectedSound { $0.name = val } }
                )
            )
            .textFieldStyle(.roundedBorder)

            Text(store.lang == .vi ? "Hàng phím tắt" : "Keyboard Row")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            Picker(
                "",
                selection: Binding(
                    get: { sound.row },
                    set: { val in
                        if val != sound.row {
                            store.moveSound(id: sound.id, toRow: val)
                        }
                    }
                )
            ) {
                ForEach(0..<4, id: \.self) { row in
                    let lockSuffix = (!store.isLicensed && row > 0) ? " 🔒" : ""
                    Text(KeyboardRows.rowTitle(row, lang: store.lang) + lockSuffix).tag(row)
                }
            }
            .labelsHidden()

            Spacer().frame(height: 2)

            NativePushButton(
                title: store.lang == .vi ? "Cắt / Trim bài nhạc" : "Trim / Cut Audio",
                systemImage: "scissors"
            ) {
                store.openTrimmer(for: sound)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)

            if let ytUrl = sound.youtubeUrl, !ytUrl.isEmpty {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(.red)
                    Text(ytUrl)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(store.lang == .vi ? "Mở YT" : "Open") {
                        if let u = URL(string: ytUrl) {
                            NSWorkspace.shared.open(u)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
        .inspectorCard()

        // Color Picker
        VStack(alignment: .leading, spacing: 8) {
            Text(store.lang == .vi ? "Màu sắc" : "Track Color")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(colorPresets, id: \.self) { hex in
                    Button {
                        store.updateSelectedSound { $0.colorHex = hex }
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 22, height: 22)
                            .overlay {
                                if sound.colorHex.lowercased() == hex.lowercased() {
                                    Circle()
                                        .stroke(.primary, lineWidth: 2)
                                        .padding(-2)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .inspectorCard()

        // Playback Settings
        VStack(alignment: .leading, spacing: 12) {
            Text(store.lang == .vi ? "Chế độ phát (Playback)" : "Playback Mode")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker(
                "",
                selection: Binding(
                    get: { sound.playMode },
                    set: { val in store.updateSelectedSound { $0.playMode = val } }
                )
            ) {
                ForEach(PlayMode.allCases) { mode in
                    Text(mode.label(lang: store.lang)).tag(mode)
                }
            }
            .labelsHidden()

            Divider()

            // Volume
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(store.lang == .vi ? "Âm lượng" : "Volume")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(Int(sound.volume * 100))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { sound.volume },
                        set: { val in store.updateSelectedSound { $0.volume = val } }
                    ),
                    in: 0...1.5,
                    step: 0.05
                )
            }

            // Fade In
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fade In")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(String(format: "%.1fs", sound.fadeIn))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { sound.fadeIn },
                        set: { val in store.updateSelectedSound { $0.fadeIn = val } }
                    ),
                    in: 0...10,
                    step: 0.5
                )
            }

            // Fade Out
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fade Out")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(String(format: "%.1fs", sound.fadeOut))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { sound.fadeOut },
                        set: { val in store.updateSelectedSound { $0.fadeOut = val } }
                    ),
                    in: 0...10,
                    step: 0.5
                )
            }

            Toggle(
                store.lang == .vi ? "Lặp lại liên tục (Loop)" : "Continuous Loop",
                isOn: Binding(
                    get: { sound.loop },
                    set: { val in store.updateSelectedSound { $0.loop = val } }
                )
            )
            .toggleStyle(.switch)
            .font(.subheadline)
        }
        .inspectorCard()

        // AI Karaoke Vocal Separation Card
        karaokeCard(sound)

        // Actions
        HStack(spacing: 10) {
            InspectorPlayButton(sound: sound)

            Button(role: .destructive) {
                store.deleteSound(sound.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help(store.lang == .vi ? "Xóa bài này" : "Delete Track")
        }
    }

    @ViewBuilder
    private func karaokeCard(_ sound: SoundCue) -> some View {
        let isSep = store.separatingIds.contains(sound.id)
        let hasInst = sound.hasInstrumental

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "mic.slash.circle.fill")
                    .foregroundStyle(store.settings.accent.color)
                Text(store.lang == .vi ? "Tách Vocal / Beat (Karaoke AI)" : "Vocal Separation (AI Karaoke)")
                    .font(.subheadline.weight(.semibold))
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(isSep ? Color.orange : (hasInst ? Color.green : Color.secondary.opacity(0.5)))
                    .frame(width: 8, height: 8)
                Text(
                    isSep
                        ? (store.lang == .vi ? "Đang tách Vocal bằng AI..." : "Separating with Demucs AI...")
                        : (hasInst
                            ? (store.lang == .vi ? "Đã tách sẵn Beat Instrumental" : "Instrumental Beat Ready")
                            : (store.lang == .vi ? "Chưa tách Vocal cho bài này" : "Not separated yet"))
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Button {
                store.separateVocals(for: sound)
            } label: {
                HStack {
                    if isSep {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(
                        isSep
                            ? (store.lang == .vi ? "Đang xử lý..." : "Processing...")
                            : (hasInst
                                ? (store.lang == .vi ? "Tách lại Beat AI" : "Re-separate Beat AI")
                                : (store.lang == .vi ? "Tách Vocal & Beat bằng AI" : "Separate Vocals & Beat"))
                    )
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isSep)

            Toggle(
                store.lang == .vi ? "Bật chế độ Karaoke (Bỏ lời)" : "Karaoke Mode (Mute Vocals)",
                isOn: Binding(
                    get: { sound.isKaraoke },
                    set: { val in store.updateSelectedSound { $0.isKaraoke = val } }
                )
            )
            .toggleStyle(.switch)
            .font(.subheadline)
            .disabled(!hasInst)

            Divider()

            // Storage folder controls
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(
                        store.lang == .vi ? "Thư mục lưu file" : "Storage Folder",
                        systemImage: "folder"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Spacer()
                }

                Text(store.effectiveVocalDir)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    .onTapGesture {
                        DemucsService.shared.openDirectory(store.effectiveVocalDir)
                    }
                    .help(store.lang == .vi ? "Nhấn để mở thư mục" : "Click to open folder")

                HStack(spacing: 6) {
                    Button(store.lang == .vi ? "Thay đổi..." : "Change...") {
                        if let chosen = DemucsService.shared.chooseFolder() {
                            store.settings.customVocalDir = chosen
                            store.saveSettings()
                            store.showToast(
                                (store.lang == .vi ? "Đã đổi thư mục lưu: " : "Folder updated: ") + chosen,
                                style: .success
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(store.lang == .vi ? "Mặc định" : "Default") {
                        store.settings.customVocalDir = ""
                        store.saveSettings()
                        store.showToast(
                            store.lang == .vi ? "Đã khôi phục thư mục mặc định" : "Reset to default folder",
                            style: .info
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button {
                        DemucsService.shared.openDirectory(store.effectiveVocalDir)
                    } label: {
                        Label(store.lang == .vi ? "Mở" : "Open", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .inspectorCard()
    }

    // MARK: - Set Inspector

    @ViewBuilder
    private func setInspector(_ set: EventSet) -> some View {
        Label(
            store.lang == .vi ? "Cài đặt Chương trình" : "Event Set Settings",
            systemImage: "music.note.list"
        )
        .font(.headline)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    store.lang == .vi ? "Dự án .xas" : "Project File (.xas)",
                    systemImage: "doc.zipper"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Spacer()
                if let fname = set.savedFileName {
                    Text(fname)
                        .font(.caption2.monospaced())
                        .foregroundStyle(store.settings.accent.color)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                Button {
                    store.saveActiveSetToXAS(isSaveAs: false)
                } label: {
                    Label(store.lang == .vi ? "Lưu (⌘S)" : "Save (⌘S)", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    store.saveActiveSetToXAS(isSaveAs: true)
                } label: {
                    Label(store.lang == .vi ? "Lưu mới..." : "Save As...", systemImage: "doc.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .inspectorCard()

        VStack(alignment: .leading, spacing: 10) {
            Text(store.lang == .vi ? "Tên chương trình" : "Set Name")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(
                "",
                text: Binding(
                    get: { set.name },
                    set: { val in store.updateActiveSet { $0.name = val } }
                )
            )
            .textFieldStyle(.roundedBorder)

            Text(store.lang == .vi ? "Màu đại diện" : "Set Color")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            HStack(spacing: 8) {
                ForEach(colorPresets, id: \.self) { hex in
                    Button {
                        store.updateActiveSet { $0.colorHex = hex }
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 22, height: 22)
                            .overlay {
                                if set.colorHex.lowercased() == hex.lowercased() {
                                    Circle().stroke(.primary, lineWidth: 2).padding(-2)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .inspectorCard()

        VStack(alignment: .leading, spacing: 10) {
            Text(store.lang == .vi ? "Chế độ mặc định cho bài mới" : "Default Playback Mode")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker(
                "",
                selection: Binding(
                    get: { set.defaultPlayMode },
                    set: { val in store.updateActiveSet { $0.defaultPlayMode = val } }
                )
            ) {
                ForEach(PlayMode.allCases) { mode in
                    Text(mode.label(lang: store.lang)).tag(mode)
                }
            }
            .labelsHidden()

            HStack {
                Text(store.lang == .vi ? "Fade Out mặc định" : "Default Fade Out")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(String(format: "%.1fs", set.defaultFadeOut))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { set.defaultFadeOut },
                    set: { val in store.updateActiveSet { $0.defaultFadeOut = val } }
                ),
                in: 0...10,
                step: 0.5
            )
        }
        .inspectorCard()

        VStack(alignment: .leading, spacing: 8) {
            Text(store.lang == .vi ? "Kịch bản & Ghi chú sân khấu" : "Stage Cue Script & Notes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextEditor(
                text: Binding(
                    get: { set.notes },
                    set: { val in store.updateActiveSet { $0.notes = val } }
                )
            )
            .font(.body)
            .frame(minHeight: 140)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
        .inspectorCard()
    }
}

private extension View {
    func inspectorCard() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    .allowsHitTesting(false)
            )
    }
}
