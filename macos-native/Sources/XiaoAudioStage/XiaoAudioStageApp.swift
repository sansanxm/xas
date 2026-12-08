import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak var mainWindow: NSWindow?
    weak var store: AppStore?
    private var pendingURLs: [URL] = []
    private var activeTrimmerWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func attachWindowIfNeeded(_ window: NSWindow) {
        if mainWindow == nil || mainWindow === window {
            mainWindow = window
            window.isReleasedWhenClosed = false
            window.delegate = self
        }
    }

    func bindStore(_ store: AppStore) {
        self.store = store
        store.presentTrimmerHandler = { [weak self] cue in
            self?.presentTrimmerSheet(for: cue)
        }
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs.removeAll()
            for url in urls where url.pathExtension.lowercased() == "xas" {
                store.openXASFile(from: url)
            }
        }
    }

    func presentTrimmerSheet(for cue: SoundCue) {
        guard let store = store,
              let hostWindow = mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.canBecomeKey }) else {
            store?.trimmerTargetCue = cue
            return
        }

        if let existing = activeTrimmerWindow {
            hostWindow.endSheet(existing)
            activeTrimmerWindow = nil
        }

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetWindow.isReleasedWhenClosed = false

        let root = AudioTrimmerSheet(cue: cue) { [weak self, weak hostWindow, weak sheetWindow] in
            guard let hostWindow, let sheetWindow else { return }
            hostWindow.endSheet(sheetWindow)
            self?.activeTrimmerWindow = nil
        }
        .environmentObject(store)
        .tint(store.settings.accent.color)
        .preferredColorScheme(store.settings.theme.colorScheme)

        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = .preferredContentSize
        sheetWindow.contentViewController = hosting
        activeTrimmerWindow = sheetWindow

        hostWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.activeTrimmerWindow = nil
        }
    }

    func bringMainWindowToFront() {
        let target = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeKey })
        if let win = target {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // Intercept red Close button (✕): hide window so music keeps playing & Dock click restores it
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    // Clicking app icon on Dock restores hidden window
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            bringMainWindowToFront()
        }
        return false
    }

    // Handle double-clicking .xas files in Finder without spawning a 2nd window
    func application(_ application: NSApplication, open urls: [URL]) {
        let xasURLs = urls.filter { $0.pathExtension.lowercased() == "xas" }
        guard !xasURLs.isEmpty else { return }

        bringMainWindowToFront()

        if let store = store {
            for url in xasURLs {
                store.openXASFile(from: url)
            }
        } else {
            pendingURLs.append(contentsOf: xasURLs)
        }
    }
}

struct WindowBindingHelper: NSViewRepresentable {
    let appDelegate: AppDelegate
    let store: AppStore

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let win = view.window {
                appDelegate.attachWindowIfNeeded(win)
            }
            appDelegate.bindStore(store)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let win = nsView.window {
                appDelegate.attachWindowIfNeeded(win)
            }
        }
    }
}

@main
struct XiaoAudioStageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("Xiao Audio Stage") {
            ContentView()
                .environmentObject(store)
                .environmentObject(store.audio)
                .tint(store.settings.accent.color)
                .preferredColorScheme(store.settings.theme.colorScheme)
                .frame(minWidth: 1020, minHeight: 640)
                .background(WindowBindingHelper(appDelegate: appDelegate, store: store))
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "xas" {
                        appDelegate.bringMainWindowToFront()
                        store.openXASFile(from: url)
                    }
                }
        }
        .handlesExternalEvents(matching: Set(arrayLiteral: "*"))
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(store.lang == .vi ? "Tạo chương trình mới" : "New Event Set") {
                    store.addSet()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(store.lang == .vi ? "Mở tệp .xas..." : "Open .xas File...") {
                    store.openXASFile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(store.lang == .vi ? "Thêm bài nhạc..." : "Import Audio...") {
                    store.importAudioFiles(toRow: 0)
                }
                .keyboardShortcut("i", modifiers: .command)
            }

            CommandGroup(replacing: .saveItem) {
                Button(store.lang == .vi ? "Lưu (.xas)" : "Save (.xas)") {
                    store.saveActiveSetToXAS(isSaveAs: false)
                }
                .keyboardShortcut("s", modifiers: .command)

                Button(store.lang == .vi ? "Lưu thành tệp mới..." : "Save As...") {
                    store.saveActiveSetToXAS(isSaveAs: true)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandMenu(store.lang == .vi ? "Phát nhạc" : "Playback") {
                Button(store.lang == .vi ? "Tạm dừng / Tiếp tục tất cả" : "Pause / Resume All") {
                    store.audio.togglePauseAll()
                }

                Button(store.lang == .vi ? "Giảm âm từ từ (Fade All)" : "Fade All Out") {
                    store.audio.fadeAll(duration: 2.0)
                }

                Button(store.lang == .vi ? "Dừng toàn bộ (Stop All)" : "Stop All") {
                    store.audio.stopAll()
                }

                Divider()

                Picker(
                    store.lang == .vi ? "Chế độ chuột" : "Mouse Trigger",
                    selection: Binding(
                        get: { store.settings.triggerMode },
                        set: { val in
                            store.settings.triggerMode = val
                            store.saveSettings()
                        }
                    )
                ) {
                    Text(store.lang == .vi ? "Nháy đúp để phát" : "Double Click to Play")
                        .tag(TriggerMode.doubleClick)
                    Text(store.lang == .vi ? "Nháy 1 lần để phát" : "Single Click to Play")
                        .tag(TriggerMode.singleClick)
                }

                Divider()

                Button(store.lang == .vi ? "Thiết bị âm thanh đầu ra..." : "Audio Output Device...") {
                    store.showAudioDeviceSheet = true
                }
            }

            CommandMenu(store.lang == .vi ? "Giao diện & Cài đặt" : "View & Preferences") {
                Picker(
                    store.lang == .vi ? "Chế độ hiển thị" : "Stage Layout",
                    selection: Binding(
                        get: { store.settings.viewMode },
                        set: { val in
                            store.settings.viewMode = val
                            store.saveSettings()
                        }
                    )
                ) {
                    Text(store.lang == .vi ? "Hiển thị dạng Lưới (Grid)" : "Grid View").tag(StageViewMode.grid)
                    Text(store.lang == .vi ? "Hiển thị dạng Danh sách (List)" : "List View").tag(StageViewMode.list)
                }

                Button(store.lang == .vi ? "Ẩn / Hiện cột Chi tiết (Inspector)" : "Toggle Inspector") {
                    store.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Divider()

                Picker(
                    store.lang == .vi ? "Giao diện sáng / tối" : "Appearance",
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
                    store.lang == .vi ? "Màu chủ đạo" : "Accent Color",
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
                    store.lang == .vi ? "Ngôn ngữ" : "Language",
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
            }
        }

        Settings {
            PreferencesView()
                .environmentObject(store)
                .tint(store.settings.accent.color)
                .preferredColorScheme(store.settings.theme.colorScheme)
        }
    }
}

struct PreferencesView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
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
                store.lang == .vi ? "Giao diện:" : "Appearance:",
                selection: Binding(
                    get: { store.settings.theme },
                    set: { val in
                        store.settings.theme = val
                        store.saveSettings()
                    }
                )
            ) {
                Text(store.lang == .vi ? "Theo hệ thống" : "System").tag(AppTheme.system)
                Text(store.lang == .vi ? "Sáng" : "Light").tag(AppTheme.light)
                Text(store.lang == .vi ? "Tối" : "Dark").tag(AppTheme.dark)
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
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 240)
    }
}
