import SwiftUI

/// Player-facing controls for the two on-device processing features.
struct StageAndSingSheet: View {
    @Environment(SoundStore.self) private var sound
    @Environment(StemModelManager.self) private var models
    @Environment(\.dismiss) private var dismiss
    @State private var pendingSingMode: SingMode?
    @State private var showsSingPowerWarning = false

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
        Binding(
            get: { sound.settings.singMode },
            set: { newMode in
                guard newMode != .original,
                      newMode != sound.settings.singMode,
                      sound.settings.singHeatWarningEnabled || sound.settings.singBatteryWarningEnabled else {
                    sound.setSingMode(newMode)
                    return
                }
                pendingSingMode = newMode
                showsSingPowerWarning = true
            }
        )
    }

    private var singModel: Binding<StemModelKind> {
        Binding(get: { sound.settings.singModel }, set: { sound.setSingModel($0) })
    }

    private var stageModel: Binding<StemModelKind> {
        Binding(get: { sound.settings.stageModel }, set: { sound.setStageModel($0) })
    }

    private var singHeatWarning: Binding<Bool> {
        Binding(get: { sound.settings.singHeatWarningEnabled }, set: { sound.setSingHeatWarning($0) })
    }

    private var singBatteryWarning: Binding<Bool> {
        Binding(get: { sound.settings.singBatteryWarningEnabled }, set: { sound.setSingBatteryWarning($0) })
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
                        singModel: singModel,
                        stageModel: stageModel,
                        singHeatWarning: singHeatWarning,
                        singBatteryWarning: singBatteryWarning,
                        singStatus: modelStatus(sound.settings.singModel),
                        stemStatus: modelStatus(sound.settings.stageModel),
                        onDownloadSing: { models.download(sound.settings.singModel) },
                        onDownloadStem: { models.download(sound.settings.stageModel) }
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
        .alert("Sing processing warning", isPresented: $showsSingPowerWarning) {
            Button("Continue") {
                if let pendingSingMode { sound.setSingMode(pendingSingMode) }
                pendingSingMode = nil
            }
            Button("Cancel", role: .cancel) { pendingSingMode = nil }
        } message: {
            Text(powerWarningMessage)
        }
    }

    private var powerWarningMessage: String {
        let model = models.metadata(for: sound.settings.singModel)
        let warnings = [
            sound.settings.singHeatWarningEnabled ? "may make the device warm" : nil,
            sound.settings.singBatteryWarningEnabled ? "can use noticeable battery" : nil
        ].compactMap { $0 }.joined(separator: " and ")
        return "(model.displayName) is an on-device neural model and (warnings). Long tracks can take time to prepare before playback."
    }

}
