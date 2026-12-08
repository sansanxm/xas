import SwiftUI
import AppKit

struct SidebarModalHost: View {
    @EnvironmentObject var store: AppStore
    let modal: SidebarUtilityModal

    var body: some View {
        switch modal {
        case .update:
            UpdateCheckerSheet()
                .environmentObject(store)
        case .license:
            LicenseSheet()
                .environmentObject(store)
        case .shortcuts:
            ShortcutsGuideSheet()
                .environmentObject(store)
        case .systemSettings:
            SystemSettingsSheet()
                .environmentObject(store)
        }
    }
}

// MARK: - 1. Update Checker Sheet

struct UpdateCheckerSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var isChecking = true
    @State private var isDownloading = false
    @State private var downloadProgress: Double = 0
    @State private var statusText = ""
    @State private var errorText: String? = nil
    @State private var manifest: UpdateManifest? = nil

    private var currentVersion: String {
        UpdateManager.currentVersion
    }

    private var hasNewerVersion: Bool {
        guard let m = manifest else { return false }
        return UpdateManager.isNewerThanCurrent(m.version)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(store.settings.accent.color)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Xiao Audio Stage")
                        .font(.headline)
                    Text(
                        store.lang == .vi
                            ? "Phiên bản hiện tại: v\(currentVersion) • © 2026 Xiao System"
                            : "Current version: v\(currentVersion) • © 2026 Xiao System"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            if isChecking {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(store.lang == .vi ? "Đang kiểm tra bản mới từ GitHub (sansanxm/xas)..." : "Checking GitHub (sansanxm/xas) for updates...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(statusText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(hasNewerVersion ? store.settings.accent.color : .primary)

                    if let m = manifest, !m.release_date.isEmpty {
                        Text((store.lang == .vi ? "Ngày phát hành: " : "Release date: ") + m.release_date)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let notes = manifest?.notes, !notes.isEmpty {
                        ScrollView {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 110)
                        .padding(8)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if isDownloading {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: downloadProgress)
                                .progressViewStyle(.linear)
                            Text(
                                store.lang == .vi
                                    ? "Đang tải & xác thực SHA-256... \(Int(downloadProgress * 100))%"
                                    : "Downloading & verifying SHA-256... \(Int(downloadProgress * 100))%"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                    }

                    if let err = errorText {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack {
                let pageUrlStr = (manifest?.release_page_url.isEmpty == false)
                    ? manifest!.release_page_url
                    : UpdateManager.releasesPageUrl
                if let url = URL(string: pageUrlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label(
                            store.lang == .vi ? "Mở GitHub" : "GitHub",
                            systemImage: "arrow.up.right.square"
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(isDownloading)
                }

                Spacer()

                Button(store.lang == .vi ? "Kiểm tra lại" : "Check Again") {
                    Task { await checkUpdates() }
                }
                .buttonStyle(.bordered)
                .disabled(isChecking || isDownloading)

                if hasNewerVersion, let m = manifest, !m.mac_zip_url.isEmpty {
                    Button {
                        Task { await installUpdate(manifest: m) }
                    } label: {
                        Label(
                            store.lang == .vi ? "Cập nhật & Mở lại" : "Update & Relaunch",
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDownloading)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(store.lang == .vi ? "Đóng" : "Close") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDownloading)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            await checkUpdates()
        }
    }

    private func checkUpdates() async {
        isChecking = true
        errorText = nil
        do {
            let m = try await UpdateManager.fetchManifest()
            manifest = m
            if UpdateManager.isNewerThanCurrent(m.version) {
                store.availableUpdateManifest = m
                statusText = store.lang == .vi
                    ? "🎉 Đã có phiên bản mới: v\(m.version)"
                    : "🎉 New version available: v\(m.version)"
            } else {
                store.availableUpdateManifest = nil
                statusText = store.lang == .vi
                    ? "✓ Bạn đang dùng phiên bản mới nhất (v\(currentVersion))."
                    : "✓ You are using the latest version (v\(currentVersion))."
            }
        } catch {
            statusText = store.lang == .vi
                ? "Phiên bản hiện tại: v\(currentVersion)"
                : "Current version: v\(currentVersion)"
            errorText = error.localizedDescription
        }
        isChecking = false
    }

    private func installUpdate(manifest: UpdateManifest) async {
        isDownloading = true
        downloadProgress = 0
        errorText = nil
        do {
            let zipURL = try await UpdateManager.downloadVerifiedZip(
                url: manifest.mac_zip_url,
                expectedSha256: manifest.mac_sha256
            ) { progress in
                Task { @MainActor in
                    self.downloadProgress = progress
                }
            }
            try UpdateManager.applySelfBundleUpdate(zipURL: zipURL)
        } catch {
            isDownloading = false
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 2. Shortcuts & Quick Guide Sheet

struct ShortcutsGuideSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var shortcuts: [(key: String, descVi: String, descEn: String)] {
        [
            ("1 → 0, Q → P, A → L, Z → M", "Phát / Dừng nhanh bài hát theo vị trí hàng phím", "Trigger / Stop track by keyboard row slot"),
            ("Space", "Tạm dừng / Tiếp tục tất cả bài đang phát", "Pause / Resume all playing tracks"),
            ("F", "Giảm âm lượng từ từ rồi tắt (Fade All)", "Fade all tracks out smoothly"),
            ("Esc", "Dừng toàn bộ âm thanh ngay lập tức", "Stop all audio immediately"),
            ("Delete / Backspace", "Xóa các bài nhạc đang được chọn", "Delete selected track(s)"),
            ("⌘ + Click", "Chọn hoặc bỏ chọn nhiều bài cùng lúc", "Select or toggle multiple tracks"),
            ("⌘S / ⇧⌘S", "Lưu nhanh / Lưu mới tệp dự án .xas", "Save / Save As .xas project file"),
            ("⌘O / ⌘I", "Mở tệp .xas / Thêm bài nhạc từ máy", "Open .xas file / Import audio tracks"),
            ("⌥⌘I", "Ẩn / Hiện cột Chi tiết bên phải", "Toggle right Inspector panel")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    store.lang == .vi ? "Phím tắt & Hướng dẫn nhanh" : "Keyboard Shortcuts & Guide",
                    systemImage: "keyboard"
                )
                .font(.headline)
                Spacer()
                Text("Xiao Audio Stage")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 8) {
                ForEach(shortcuts, id: \.key) { item in
                    HStack(spacing: 12) {
                        Text(item.key)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                            .frame(minWidth: 170, alignment: .leading)

                        Text(store.lang == .vi ? item.descVi : item.descEn)
                            .font(.subheadline)
                            .foregroundStyle(.primary)

                        Spacer()
                    }
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Text("© 2026 Xiao System")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(store.lang == .vi ? "Đóng" : "Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

// MARK: - 3. System Settings Sheet

struct SystemSettingsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(
                    store.lang == .vi ? "Cài đặt hệ thống" : "System Settings",
                    systemImage: "gearshape.fill"
                )
                .font(.headline)
                Spacer()
            }

            Form {
                Picker(
                    store.lang == .vi ? "Chế độ chuột:" : "Mouse Trigger:",
                    selection: Binding(
                        get: { store.settings.triggerMode },
                        set: { val in
                            store.settings.triggerMode = val
                            store.saveSettings()
                        }
                    )
                ) {
                    Text(store.lang == .vi ? "Nháy đúp để phát" : "Double Click to Play").tag(TriggerMode.doubleClick)
                    Text(store.lang == .vi ? "Nháy 1 lần để phát" : "Single Click to Play").tag(TriggerMode.singleClick)
                }

                Picker(
                    store.lang == .vi ? "Giao diện sáng / tối:" : "Appearance:",
                    selection: Binding(
                        get: { store.settings.theme },
                        set: { val in
                            store.settings.theme = val
                            store.saveSettings()
                        }
                    )
                ) {
                    Text(store.lang == .vi ? "Theo hệ thống" : "System").tag(AppTheme.system)
                    Text(store.lang == .vi ? "Sáng (Light)" : "Light").tag(AppTheme.light)
                    Text(store.lang == .vi ? "Tối (Dark)" : "Dark").tag(AppTheme.dark)
                }

                Picker(
                    store.lang == .vi ? "Màu chủ đạo:" : "Accent Color:",
                    selection: Binding(
                        get: { store.settings.accent },
                        set: { val in
                            store.settings.accent = val
                            store.saveSettings()
                        }
                    )
                ) {
                    ForEach(AccentPreset.allCases) { preset in
                        Text(preset.name(lang: store.lang)).tag(preset)
                    }
                }

                Picker(
                    store.lang == .vi ? "Ngôn ngữ:" : "Language:",
                    selection: Binding(
                        get: { store.settings.language },
                        set: { val in
                            store.settings.language = val
                            store.saveSettings()
                        }
                    )
                ) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }

                LabeledContent(store.lang == .vi ? "Thư mục tách Vocal:" : "Vocal Output Folder:") {
                    HStack(spacing: 6) {
                        Text(store.effectiveVocalDir)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 170, alignment: .trailing)

                        Button(store.lang == .vi ? "Đổi..." : "Change...") {
                            if let chosen = DemucsService.shared.chooseFolder() {
                                store.settings.customVocalDir = chosen
                                store.saveSettings()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 250)

            HStack {
                Button {
                    dismiss()
                    DispatchQueue.main.async {
                        store.showAudioDeviceSheet = true
                    }
                } label: {
                    Label(
                        store.lang == .vi ? "Thiết bị đầu ra..." : "Audio Output...",
                        systemImage: "hifispeaker"
                    )
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(store.lang == .vi ? "Xong" : "Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
