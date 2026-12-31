import SwiftUI

/// Bounded controls for the Stage and Sing processing features.
///
/// This view deliberately owns no audio state. The player parent supplies bindings and
/// download actions, which keeps the UI usable while the audio/model services are being
/// wired into `AppServices`.
struct StageControlsView: View {
    enum RoomPreset: String, CaseIterable, Identifiable, Codable {
        case onStage
        case studio
        case club
        case concertHall
        case arena
        case stadium
        case openAir

        var id: String { rawValue }

        var title: String {
            switch self {
            case .onStage: "On stage"
            case .studio: "Studio"
            case .club: "Club"
            case .concertHall: "Concert hall"
            case .arena: "Arena"
            case .stadium: "Stadium"
            case .openAir: "Open air"
            }
        }

        var subtitle: String {
            switch self {
            case .onStage: "Among the band"
            case .studio: "Dry, no room"
            case .club: "Small, lively room"
            case .concertHall: "Wide hall reflections"
            case .arena: "Large, open space"
            case .stadium: "Very large, diffuse space"
            case .openAir: "Open-air ambience"
            }
        }

        var symbol: String {
            switch self {
            case .onStage: "person.3.fill"
            case .studio: "headphones"
            case .club: "music.note.house.fill"
            case .concertHall: "building.columns.fill"
            case .arena: "dot.radiowaves.left.and.right"
            case .stadium: "sportscourt.fill"
            case .openAir: "sun.max.fill"
            }
        }
    }

    enum ModelStatus: Equatable {
        case unavailable
        case notDownloaded(size: String)
        case downloading(progress: Double?, downloadedBytes: Int64, expectedBytes: Int64)
        case ready
        case failed(message: String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }

        var buttonTitle: String {
            switch self {
            case .unavailable: "Unavailable"
            case .notDownloaded: "Download"
            case .downloading: "Downloading"
            case .ready: "Ready"
            case .failed: "Retry"
            }
        }

        var detail: String {
            switch self {
            case .unavailable: return "Model service is not configured"
            case .notDownloaded(let size): return "On-device model · \(size)"
            case let .downloading(_, downloadedBytes, expectedBytes):
                let downloaded = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
                let total = ByteCountFormatter.string(fromByteCount: max(expectedBytes, downloadedBytes), countStyle: .file)
                guard expectedBytes > 0 else { return "Downloaded \(downloaded) / \(total)" }
                let downloadedPercent = min(max(Int(Double(downloadedBytes) / Double(expectedBytes) * 100), 0), 100)
                let remainingBytes = max(expectedBytes - downloadedBytes, 0)
                let remaining = ByteCountFormatter.string(fromByteCount: remainingBytes, countStyle: .file)
                let remainingPercent = max(100 - downloadedPercent, 0)
                return "\(downloaded) / \(total) · \(downloadedPercent)% downloaded · \(remaining) left (\(remainingPercent)%)"
            case .ready: return "Available offline"
            case .failed(let message): return message
            }
        }

        var tint: Color {
            switch self {
            case .ready: .green
            case .failed: .orange
            default: .secondary
            }
        }
    }

    @Binding var isEnabled: Bool
    @Binding var preset: RoomPreset
    @Binding var singMode: SingMode
    @Binding var singModel: StemModelKind
    @Binding var stageModel: StemModelKind
    @Binding var singHeatWarning: Bool
    @Binding var singBatteryWarning: Bool

    let singStatus: ModelStatus
    let stemStatus: ModelStatus
    let onDownloadSing: () -> Void
    let onDownloadStem: () -> Void

    init(
        isEnabled: Binding<Bool>,
        preset: Binding<RoomPreset>,
        singMode: Binding<SingMode> = .constant(.original),
        singModel: Binding<StemModelKind> = .constant(.singLight),
        stageModel: Binding<StemModelKind> = .constant(.stageSixStem),
        singHeatWarning: Binding<Bool> = .constant(true),
        singBatteryWarning: Binding<Bool> = .constant(true),
        singStatus: ModelStatus = .notDownloaded(size: "490 MB"),
        stemStatus: ModelStatus = .notDownloaded(size: "150 MB"),
        onDownloadSing: @escaping () -> Void = {},
        onDownloadStem: @escaping () -> Void = {}
    ) {
        _isEnabled = isEnabled
        _preset = preset
        _singMode = singMode
        _singModel = singModel
        _stageModel = stageModel
        _singHeatWarning = singHeatWarning
        _singBatteryWarning = singBatteryWarning
        self.singStatus = singStatus
        self.stemStatus = stemStatus
        self.onDownloadSing = onDownloadSing
        self.onDownloadStem = onDownloadStem
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            roomPicker
            singModePicker
            modelPicker(
                title: "Sing model",
                selection: $singModel,
                options: [.singLight, .sing, .singStemsHQ]
            )
            modelCard(
                title: singModel.displayName,
                subtitle: StemModelMetadata.metadata(for: singModel).purpose,
                icon: "waveform.and.mic",
                status: singStatus,
                action: onDownloadSing
            )
            modelPicker(
                title: "Stage model",
                selection: $stageModel,
                options: [.stageSixStem]
            )
            modelCard(
                title: stageModel.displayName,
                subtitle: StemModelMetadata.metadata(for: stageModel).purpose,
                icon: "slider.vertical.3",
                status: stemStatus,
                action: onDownloadStem
            )
            thermalWarnings
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.16), in: Circle())
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("Stage & Sing")
                    .font(.headline)
                Text("Room processing and on-device models")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Toggle("Stage", isOn: $isEnabled)
                .labelsHidden()
                .tint(.accentColor)
                .accessibilityLabel("Stage processing")
        }
    }

    private var roomPicker: some View {
        Menu {
            ForEach(RoomPreset.allCases) { option in
                Button {
                    preset = option
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(option.title)
                            Text(option.subtitle)
                        }
                    } icon: {
                        Image(systemName: option.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: preset.symbol)
                    .frame(width: 28)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Room")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(preset.title)
                        .font(.body.weight(.semibold))
                    Text(preset.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel("Room preset")
        .accessibilityValue(preset.title)
    }

    private var singModePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sing mode")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Sing mode", selection: $singMode) {
                ForEach(SingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func modelPicker(
        title: String,
        selection: Binding<StemModelKind>,
        options: [StemModelKind]
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    VStack(alignment: .leading) {
                        Text(option.displayName)
                        Text(ByteCountFormatter.string(fromByteCount: StemModelMetadata.metadata(for: option).approximateSizeBytes, countStyle: .file))
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "cpu.fill")
                    .frame(width: 28)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(selection.wrappedValue.displayName)
                        .font(.body.weight(.semibold))
                    Text(ByteCountFormatter.string(fromByteCount: StemModelMetadata.metadata(for: selection.wrappedValue).approximateSizeBytes, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var thermalWarnings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Power & thermals")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 13)
                .padding(.top, 13)
            Toggle("Warn about heat", isOn: $singHeatWarning)
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
            Divider().padding(.leading, 13)
            Toggle("Warn about battery drain", isOn: $singBatteryWarning)
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
            Text("High-quality separation can use significant CPU/GPU power, especially on long tracks.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 13)
                .padding(.bottom, 13)
        }
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private func modelCard(
        title: String,
        subtitle: String,
        icon: String,
        status: ModelStatus,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                statusAction(status, action: action)
            }

            HStack(spacing: 7) {
                Circle()
                    .fill(status.tint)
                    .frame(width: 7, height: 7)
                Text(status.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if case .downloading(let progress, _, _) = status, let progress, progress >= 0 {
                ProgressView(value: min(progress, 1))
                    .tint(.accentColor)
                    .accessibilityValue(Text("\(Int(min(progress, 1) * 100)) percent"))
            }
        }
        .padding(13)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    @ViewBuilder
    private func statusAction(_ status: ModelStatus, action: @escaping () -> Void) -> some View {
        if status.isReady {
            Label("Ready", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        } else if status.isDownloading {
            ProgressView()
                .controlSize(.small)
                .frame(width: 72, height: 30)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .accessibilityLabel("Downloading model")
        } else {
            Button(action: action) {
                Text(status.buttonTitle)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled({
                if case .unavailable = status { return true }
                return false
            }())
            .accessibilityLabel("Download \(status.isReady ? "" : "model")")
        }
    }
}

#Preview {
    StageControlsPreview()
        .padding()
        .preferredColorScheme(.dark)
}

private struct StageControlsPreview: View {
    @State private var enabled = true
    @State private var preset: StageControlsView.RoomPreset = .concertHall

    var body: some View {
        StageControlsView(
            isEnabled: $enabled,
            preset: $preset,
            singMode: .constant(.original),
            singStatus: .notDownloaded(size: "490 MB"),
            stemStatus: .downloading(progress: 0.46, downloadedBytes: 69_000_000, expectedBytes: 150_000_000)
        )
    }
}
