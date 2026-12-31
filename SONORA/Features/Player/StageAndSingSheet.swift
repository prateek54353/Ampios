import SwiftUI

/// Player-facing controls for the two on-device processing features.
struct StageAndSingSheet: View {
    @Environment(SoundStore.self) private var sound
    @Environment(StemModelManager.self) private var models
    @Environment(\.dismiss) private var dismiss

    private var stageEnabled: Binding<Bool> {
        Binding(get: { sound.settings.stage.enabled }, set: { sound.setStageEnabled($0) })
    }

    private var roomPreset: Binding<StageControlsView.RoomPreset> {
        Binding(
            get: { StageControlsView.RoomPreset(rawValue: sound.settings.stage.preset.rawValue) ?? .studio },
            set: { sound.setStagePreset(StagePreset(rawValue: $0.rawValue) ?? .studio) }
        )
    }

    private var singMode: Binding<SingMode> {
        Binding(get: { sound.settings.singMode }, set: { sound.setSingMode($0) })
    }

    private func modelStatus(_ kind: StemModelKind) -> StageControlsView.ModelStatus {
        switch models.status[kind] ?? .notInstalled {
        case .notInstalled:
            let bytes = models.metadata(for: kind).approximateSizeBytes
            return .notDownloaded(size: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        case .checking:
            return .downloading(
                progress: nil,
                downloadedBytes: models.downloadedBytes[kind] ?? 0,
                expectedBytes: models.expectedBytes[kind] ?? models.metadata(for: kind).approximateSizeBytes
            )
        case .downloading:
            return .downloading(
                progress: models.progress[kind],
                downloadedBytes: models.downloadedBytes[kind] ?? 0,
                expectedBytes: models.expectedBytes[kind] ?? models.metadata(for: kind).approximateSizeBytes
            )
        case .installed:
            return .ready
        case .failed(let message):
            return .failed(message: message)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StageControlsView(
                        isEnabled: stageEnabled,
                        preset: roomPreset,
                        singMode: singMode,
                        singStatus: modelStatus(.sing),
                        stemStatus: modelStatus(.stageSixStem),
                        onDownloadSing: { models.download(.sing) },
                        onDownloadStem: { models.download(.stageSixStem) }
                    )

                }
                .padding(.horizontal, 18)
                .padding(.vertical, 20)
            }
            .navigationTitle("Sing & Stage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

}
