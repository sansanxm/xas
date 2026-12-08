import SwiftUI

struct AudioDeviceSheet: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var audio: AudioEngineManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(
                    store.lang == .vi ? "Thiết bị âm thanh đầu ra" : "Audio Output Device",
                    systemImage: "hifispeaker.2.fill"
                )
                .font(.headline)
                Spacer()
                Button {
                    audio.refreshOutputDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(store.lang == .vi ? "Làm mới danh sách" : "Refresh")
            }

            Text(
                store.lang == .vi
                    ? "Chọn cổng ra âm thanh cho loa sân khấu, tai nghe hoặc soundcard ngoài:"
                    : "Choose the CoreAudio output device for stage speakers, headphones, or external audio interface:"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)

            List(audio.outputDevices) { device in
                HStack {
                    Image(systemName: device.id == audio.selectedDeviceId ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(device.id == audio.selectedDeviceId ? store.settings.accent.color : .secondary)
                    Text(device.name)
                        .font(.body)
                    Spacer()
                    if device.isDefault {
                        Text(store.lang == .vi ? "Mặc định" : "Default")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    audio.selectOutputDevice(device.id)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minHeight: 180, maxHeight: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button(store.lang == .vi ? "Xong" : "Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            audio.refreshOutputDevices()
        }
    }
}
