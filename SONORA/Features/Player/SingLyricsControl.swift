import SwiftUI

/// Apple Music-style Sing control used from the lyrics page. The slider is a
/// single continuous mix: -1 instrumental, 0 original, +1 vocals only.
struct SingLyricsControl: View {
    let song: Song
    @Environment(SoundStore.self) private var sound
    @Environment(StemModelManager.self) private var models
    @Environment(\.palette) private var palette
    @State private var expanded = false

    private var isCurrentProcessing: Bool {
        models.isProcessing && models.processingSongPath == song.url.path
    }

    private var label: String {
        let level = sound.settings.singLevel
        if level <= -0.85 { return "Instrumental" }
        if level >= 0.85 { return "Vocals only" }
        return "Original"
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } } label: {
                ZStack {
                    Circle()
                        .stroke(palette.onSurfaceVariant.opacity(0.22), lineWidth: 2)
                    if isCurrentProcessing {
                        Circle()
                            .trim(from: 0, to: max(0.02, models.processingProgress))
                            .stroke(palette.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Image(systemName: sound.settings.singLevel == 0 ? "mic" : "mic.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                }
                .frame(width: 38, height: 38)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sing")
            .accessibilityValue(label)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Sing").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(label).font(.caption.weight(.medium)).foregroundStyle(palette.onSurfaceVariant)
                    }
                    Slider(value: Binding(
                        get: { Double(sound.settings.singLevel) },
                        set: { sound.setSingLevel(Float($0)) }
                    ), in: -1...1)
                    HStack {
                        Text("Instrumental")
                        Spacer()
                        Text("Original")
                        Spacer()
                        Text("Vocals only")
                    }
                    .font(.caption2)
                    .foregroundStyle(palette.onSurfaceVariant)

                    if models.status(for: .sing) != .installed {
                        Button {
                            models.download(.sing)
                        } label: {
                            Label("Download Sing model", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else if isCurrentProcessing {
                        Text("Splitting stems… \(Int(models.processingProgress * 100))%")
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .padding(12)
                .frame(width: 250)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
            }
        }
    }
}
