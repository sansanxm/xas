import SwiftUI
import AppKit

struct YouTubeEmbedSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var targetRow: Int
    @State private var urlText: String = ""
    @State private var isDownloading: Bool = false
    @State private var statusMessage: String = ""
    @State private var errorMessage: String = ""

    init(initialRow: Int = 0) {
        _targetRow = State(initialValue: max(0, min(3, initialRow)))
    }

    private var parsedURLs: [String] {
        YouTubeService.parseURLList(from: urlText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.lang == .vi ? "Nhúng nhạc từ YouTube" : "Embed Music from YouTube")
                        .font(.title3.bold())
                    Text(
                        store.lang == .vi
                            ? "Tự rút trích & lưu âm thanh M4A chất lượng gốc vào ô nhạc (không quảng cáo, dùng được khi mất mạng)."
                            : "Automatically extracts & caches original M4A audio into a stage pad (ad-free & offline ready)."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            HStack {
                Text(store.lang == .vi ? "Chèn vào hàng:" : "Target row:")
                    .font(.subheadline.weight(.semibold))
                Picker("", selection: $targetRow) {
                    ForEach(0..<4, id: \.self) { r in
                        let locked = !store.isLicensed && r > 0
                        Text(KeyboardRows.rowTitle(r, lang: store.lang) + (locked ? " 🔒" : "")).tag(r)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(store.lang == .vi ? "Dán 1 hoặc nhiều link YouTube (mỗi dòng 1 link):" : "Paste YouTube URL(s) (one per line):")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(store.lang == .vi ? "Dán từ Clipboard" : "Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string) {
                            if urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                urlText = clip
                            } else {
                                urlText += "\n" + clip
                            }
                        }
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                    .disabled(isDownloading)
                }

                TextEditor(text: $urlText)
                    .font(.system(.subheadline, design: .monospaced))
                    .frame(height: 92)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                    .disabled(isDownloading)

                Text(
                    parsedURLs.isEmpty
                        ? (store.lang == .vi ? "Hỗ trợ youtube.com/watch?v=..., youtu.be/..., youtube.com/shorts/..." : "Supports youtube.com/watch?v=..., youtu.be/..., shorts/...")
                        : (store.lang == .vi ? "Nhận diện \(parsedURLs.count) link YouTube hợp lệ" : "Detected \(parsedURLs.count) valid YouTube link(s)")
                )
                .font(.caption)
                .foregroundStyle(parsedURLs.isEmpty ? Color.secondary : Color.green)
            }

            if isDownloading || !statusMessage.isEmpty {
                HStack(spacing: 10) {
                    if isDownloading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.vertical, 4)
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(store.lang == .vi ? "Đóng" : "Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isDownloading)

                Button {
                    startImport()
                } label: {
                    Label(
                        isDownloading
                            ? (store.lang == .vi ? "Đang tải..." : "Downloading...")
                            : (store.lang == .vi ? "Tải & Nhúng vào ô" : "Download & Embed"),
                        systemImage: "arrow.down.circle.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isDownloading || parsedURLs.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func startImport() {
        if !store.isLicensed && targetRow > 0 {
            store.openLicenseModal()
            dismiss()
            return
        }
        isDownloading = true
        errorMessage = ""
        statusMessage = store.lang == .vi ? "Đang chuẩn bị tải từ YouTube..." : "Preparing YouTube download..."

        let raw = urlText
        let row = targetRow
        Task {
            let result = await store.importYouTubeURLs(raw, toRow: row) { msg in
                Task { @MainActor in
                    self.statusMessage = msg
                }
            }
            await MainActor.run {
                self.isDownloading = false
                if result.added > 0 && result.errors.isEmpty {
                    dismiss()
                } else if !result.errors.isEmpty {
                    self.errorMessage = result.errors.joined(separator: "\n")
                    self.statusMessage = result.added > 0
                        ? (store.lang == .vi ? "Đã thêm \(result.added) bài, một số link gặp lỗi." : "Added \(result.added), some links failed.")
                        : ""
                }
            }
        }
    }
}
