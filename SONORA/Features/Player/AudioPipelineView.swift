import SwiftUI

/// A compact, live view of the path from the current file through SONORA and iOS output.
struct AudioPipelineView: View {
    @Environment(PlayerController.self) private var player
    @Environment(SoundStore.self) private var sound
    @Environment(StemModelManager.self) private var stemModels
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var output: OutputDiagnostics?
    @State private var showsDetails = false

    private var song: Song? { player.state.currentSong }
    private var decoderName: String {
        guard let song else { return "Unavailable" }
        return DecodedAudioSource.requiresDecoder(song.url)
            ? "Xiph Ogg decoder → PCM cache → Core Audio" : "Core Audio file reader"
    }
    private var runtime: EqRuntimeState { sound.runtimeState }
    private var eq: EqStage { DspDiagnostics.eqStage(runtime, settings: sound.settings) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(palette.outline.opacity(0.35))
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    StageControlsView(
                        isEnabled: Binding(
                            get: { sound.settings.stage.enabled },
                            set: { sound.setStageEnabled($0) }
                        ),
                        preset: Binding(
                            get: { StageControlsView.RoomPreset(rawValue: sound.settings.stage.preset.rawValue) ?? .studio },
                            set: { sound.setStagePreset(StagePreset(rawValue: $0.rawValue) ?? .studio) }
                        ),
                        singModel: Binding(get: { sound.settings.singModel }, set: { sound.setSingModel($0) }),
                        stageModel: Binding(get: { sound.settings.stageModel }, set: { sound.setStageModel($0) }),
                        singHeatWarning: Binding(get: { sound.settings.singHeatWarningEnabled }, set: { sound.setSingHeatWarning($0) }),
                        singBatteryWarning: Binding(get: { sound.settings.singBatteryWarningEnabled }, set: { sound.setSingBatteryWarning($0) }),
                        singStatus: modelStatus(for: sound.settings.singModel),
                        stemStatus: modelStatus(for: sound.settings.stageModel),
                        onDownloadSing: { stemModels.download(sound.settings.singModel) },
                        onDownloadStem: { stemModels.download(sound.settings.stageModel) }
                    )
                    stage("Track Info", icon: "doc", rows: trackRows)
                    stage("Decoder", icon: "cpu", rows: decoderRows)
                    stage("Resampler", icon: "slider.horizontal.3", rows: resamplerRows)
                    stage("DSP", icon: "waveform", rows: dspRows)
                    stage("Output Device", icon: "speaker.wave.2", rows: outputRows)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 22)
            }
            .scrollIndicators(.visible)
            Divider().overlay(palette.outline.opacity(0.35))
            Button(L("Done")) { dismiss() }
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.onSurface)
                .frame(maxWidth: .infinity, minHeight: 66)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
        .background(palette.surface.ignoresSafeArea())
        .foregroundStyle(palette.onSurface)
        .task {
            while !Task.isCancelled {
                let next = OutputDiagnostics.current()
                if output != next { output = next }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .sheet(isPresented: $showsDetails) {
            AudioDetailsView()
                .preferredColorScheme(.dark)
        }
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 5) {
                Text(L("Audio Pipeline")).font(.title2.weight(.bold))
                Text(L("Live signal path, decoder to output"))
                    .font(.subheadline).foregroundStyle(palette.onSurfaceVariant)
            }
            HStack {
                Spacer()
                Menu {
                    Button(L("Full audio details"), systemImage: "doc.text.magnifyingglass") {
                        showsDetails = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("More audio information"))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 28)
        .padding(.bottom, 22)
    }

    private var trackRows: [PipelineDatum] {
        guard let song else { return [.init("Track", "Nothing playing")] }
        return [
            .init("Source", "Local library"),
            .init("Format", song.codec ?? song.url.pathExtension.uppercased(), available: song.codec != nil || !song.url.pathExtension.isEmpty),
            .init("Bit Depth", song.bitDepth > 0 ? "\(song.bitDepth)-bit" : nil),
            .init("Sample Rate", song.sampleRate > 0 ? MediaFormats.sampleRateText(song.sampleRate) : nil),
            .init("Bitrate", song.bitrate > 0 ? MediaFormats.bitrateText(song.bitrate) : nil),
            .init("Channels", song.channels > 0 ? MediaFormats.channelsText(song.channels) : nil)
        ]
    }

    private var decoderRows: [PipelineDatum] {
        [
            .init("Decoder Name", decoderName),
            .init("Format", pcmFormatText(player.engine.decodedFormat))
        ]
    }

    private var resamplerRows: [PipelineDatum] {
        let sourceRate = player.engine.decodedFormat.map { Int($0.sampleRate.rounded()) }
        let appRate = player.engine.outputFormat.map { Int($0.sampleRate.rounded()) }
        let ratePath: String? = {
            guard let sourceRate, let appRate else { return nil }
            return "\(MediaFormats.sampleRateText(sourceRate)) → \(MediaFormats.sampleRateText(appRate))"
        }()
        let conversion = sourceRate.flatMap { source in appRate.map { abs(source - $0) > 10 } }
        return [
            .init("I/O Rate", ratePath),
            .init("Type", conversion.map { $0 ? "App output format differs" : "No rate change reported" }),
            .init("System Conversion", output?.sampleRateHz.map { MediaFormats.sampleRateText($0) })
        ]
    }

    private var dspRows: [PipelineDatum] {
        let preset = sound.settings.allPresets.first { $0.id == sound.settings.activePresetId }?.name
        let eqState = player.engine.bitPerfectEnabled ? "Bypassed (Bit-Perfect)" : eq.status.rawValue
        let transition = player.engine.bitPerfectEnabled ? "Bypassed" : (player.engine.isCrossfading ? "Crossfading" : "Unity")
        let stage = player.engine.bitPerfectEnabled || !sound.settings.stage.enabled
            ? "Off"
            : sound.settings.stage.preset.displayName
        return [
            .init("PCM Format", pcmFormatText(player.engine.outputFormat)),
            .init("Sample Rate", player.engine.outputFormat.map { MediaFormats.sampleRateText(Int($0.sampleRate.rounded())) }),
            .init("Equalizer", eqState),
            .init("EQ Preset", preset),
            .init("Stage", stage),
            .init("Sing", sound.settings.singMode.displayName),
            .init("Transition", transition),
            .init("Bit-Perfect", player.engine.bitPerfectEnabled ? "On" : "Off")
        ]
    }

    private var outputRows: [PipelineDatum] {
        guard let output else { return [.init("Route", "Reading audio route…")] }
        let first = output.route.first
        let route = output.route.map(\.typeName).joined(separator: ", ")
        return [
            .init("Device Name", first?.name),
            .init("Route", route.isEmpty ? nil : route),
            .init("Sample Rate", output.sampleRateHz.map(MediaFormats.sampleRateText)),
            .init("Channels", output.channels.map(MediaFormats.channelsText)),
            .init("Latency", output.latencyMs.map { String(format: "%.0f ms", $0) }),
            .init("Bluetooth", output.route.first(where: { $0.typeName.hasPrefix("Bluetooth") })?.typeName),
            .init("Spatial Audio", output.spatialAudio ? "On (system)" : "Off")
        ]
    }

    private func modelStatus(for kind: StemModelKind) -> StageControlsView.ModelStatus {
        switch stemModels.status[kind] ?? .checking {
        case .notInstalled:
            let bytes = StemModelMetadata.metadata(for: kind).approximateSizeBytes
            return .notDownloaded(size: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        case .checking:
            return .downloading(
                progress: nil,
                downloadedBytes: stemModels.downloadedBytes[kind] ?? 0,
                expectedBytes: stemModels.expectedBytes[kind] ?? StemModelMetadata.metadata(for: kind).approximateSizeBytes
            )
        case .downloading:
            return .downloading(
                progress: stemModels.progress[kind],
                downloadedBytes: stemModels.downloadedBytes[kind] ?? 0,
                expectedBytes: stemModels.expectedBytes[kind] ?? StemModelMetadata.metadata(for: kind).approximateSizeBytes
            )
        case .installed:
            return .ready
        case .failed(let message):
            return .failed(message: message)
        }
    }

    private func stage(_ title: String, icon: String, rows: [PipelineDatum]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(palette.background, in: Circle())
                    .overlay(Circle().strokeBorder(palette.outline.opacity(0.5), lineWidth: 1))
                Text(L(title)).font(.title3.weight(.semibold))
            }
            VStack(spacing: 10) {
                ForEach(rows) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(L(item.label))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Text(item.value ?? L("Unavailable"))
                            .foregroundStyle(item.value == nil ? palette.onSurfaceVariant : palette.onSurface)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 15))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, 47)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PipelineDatum: Identifiable {
    let label: String
    let value: String?
    var id: String { label }

    init(_ label: String, _ value: String?, available: Bool = true) {
        self.label = label
        self.value = available ? value : nil
    }
}
