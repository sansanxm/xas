import SwiftUI
import AppKit

struct LicenseSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var keyInput: String = ""
    @State private var feedbackMessage: String = ""
    @State private var feedbackIsError: Bool = false

    private var eval: XASLicenseEvaluation { store.licenseEval }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: eval.isActivated ? "checkmark.shield.fill" : "lock.shield.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(eval.isActivated ? .green : .orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.lang == .vi ? "Bản quyền Xiao Audio Stage" : "Xiao Audio Stage License")
                        .font(.title3.bold())
                    Text(eval.statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(eval.isActivated ? .green : .orange)
                }
                Spacer()
            }

            Divider()

            // Status Summary Card
            VStack(alignment: .leading, spacing: 6) {
                Text(eval.statusDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if eval.isActivated {
                    HStack(spacing: 14) {
                        Label(eval.customerName, systemImage: "person.fill")
                        Label(eval.planDisplayName, systemImage: "crown.fill")
                        Label(eval.expiresDisplay, systemImage: "clock.fill")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.top, 2)
                } else {
                    Text(
                        store.lang == .vi
                            ? "• Bản miễn phí: Dùng tối đa 3 bài nhạc ở Hàng 1 (các ô còn lại và Hàng 2, 3, 4 bị khóa).\n• Bản Pro (1 tháng / 1 năm / Vĩnh viễn): Mở khóa đủ 4 hàng × 10 bài (40 bài/set), kéo thả tự do."
                            : "• Free plan: Up to 3 tracks in Row 1 (extra slots & Rows 2–4 locked).\n• Pro plan (1 Month / 1 Year / Lifetime): Unlocks all 4 rows × 10 tracks (40 per set)."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                HStack {
                    Text(store.lang == .vi ? "Mã máy của bạn (HWID):" : "Device Hardware ID:")
                        .font(.subheadline.weight(.semibold))
                    Text(eval.hardwareId)
                        .font(.system(.subheadline, design: .monospaced).bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    Button(store.lang == .vi ? "Sao chép" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(eval.hardwareId, forType: .string)
                        feedbackMessage = store.lang == .vi ? "Đã sao chép Mã máy!" : "Copied HWID!"
                        feedbackIsError = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((eval.isActivated ? Color.green : Color.orange).opacity(0.08))
            )

            // Payment & Owner Contact Card
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    store.lang == .vi ? "Thông tin Chủ sở hữu & Thanh toán bản quyền" : "License Owner & Payment Contact",
                    systemImage: "creditcard.fill"
                )
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.blue)

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(store.lang == .vi ? "Chủ sở hữu:" : "Owner:")
                                .foregroundStyle(.secondary)
                            Text(LicenseManager.ownerName)
                                .fontWeight(.bold)
                        }
                        HStack(spacing: 6) {
                            Text(store.lang == .vi ? "Điện thoại / Zalo:" : "Phone / Zalo:")
                                .foregroundStyle(.secondary)
                            Text(LicenseManager.ownerPhone)
                                .font(.system(.subheadline, design: .monospaced).bold())
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(LicenseManager.ownerPhone, forType: .string)
                                feedbackMessage = store.lang == .vi ? "Đã sao chép SĐT 0971986343!" : "Copied phone number!"
                                feedbackIsError = false
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                        HStack(spacing: 6) {
                            Text("Email:")
                                .foregroundStyle(.secondary)
                            Text(LicenseManager.ownerEmail)
                                .font(.system(.subheadline, design: .monospaced).bold())
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(LicenseManager.ownerEmail, forType: .string)
                                feedbackMessage = store.lang == .vi ? "Đã sao chép Email!" : "Copied email!"
                                feedbackIsError = false
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .font(.subheadline)

                    Spacer()

                    VStack(alignment: .trailing, spacing: 3) {
                        Text(store.lang == .vi ? "Các gói thời hạn:" : "Available plans:")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("• 1 Tháng (30 ngày)\n• 1 Năm (365 ngày)\n• Vĩnh viễn")
                            .font(.caption)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.blue.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.blue.opacity(0.20), lineWidth: 0.8))

            // Key Input
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(store.lang == .vi ? "Mã kích hoạt (XAS1...):" : "License Key (XAS1...):")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(store.lang == .vi ? "Dán từ Clipboard" : "Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string) {
                            keyInput = clip
                        }
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                }

                TextEditor(text: $keyInput)
                    .font(.system(.subheadline, design: .monospaced))
                    .frame(height: 76)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
            }

            if !feedbackMessage.isEmpty || !eval.errorMessage.isEmpty {
                let text = !feedbackMessage.isEmpty ? feedbackMessage : eval.errorMessage
                let isErr = !feedbackMessage.isEmpty ? feedbackIsError : !eval.errorMessage.isEmpty
                Text(text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isErr ? .red : .green)
            }

            HStack {
                if eval.isActivated {
                    Button(role: .destructive) {
                        store.deactivateLicense()
                        keyInput = ""
                        feedbackMessage = store.lang == .vi ? "Đã gỡ bản quyền khỏi máy này." : "License removed."
                        feedbackIsError = false
                    } label: {
                        Text(store.lang == .vi ? "Gỡ bản quyền" : "Deactivate")
                    }
                }
                Spacer()
                Button(store.lang == .vi ? "Đóng" : "Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(store.lang == .vi ? "Kích hoạt ngay" : "Activate Now") {
                    let res = store.activateLicense(keyInput)
                    feedbackMessage = res.message
                    feedbackIsError = !res.ok
                }
                .buttonStyle(.borderedProminent)
                .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear {
            if keyInput.isEmpty {
                keyInput = LicenseManager.shared.getStoredKey()
            }
        }
    }
}
