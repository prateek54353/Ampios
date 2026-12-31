import SwiftUI
import UIKit

/// A small, self-contained Apple Music-style lyrics card composer.
struct LyricsShareSheet: View {
    let song: Song
    let lyrics: Lyrics?
    let positionMs: Int64
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lyricsColors) private var lyricColors
    @State private var selected = IndexSet()
    @State private var artwork: UIImage?
    @State private var shareImage: UIImage?
    @State private var isRendering = false

    private var lines: [String] {
        switch lyrics {
        case .synced(let lines): return lines.map(\.text).filter { !$0.trimmed.isEmpty }
        case .plain(let lines): return lines.filter { !$0.trimmed.isEmpty }
        case nil: return []
        }
    }

    private var selectedLines: [String] {
        selected.sorted().compactMap { lines.indices.contains($0) ? lines[$0] : nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    LyricsShareCardCanvas(artwork: artwork, song: song, lines: selectedLines, colors: lyricColors)
                        .frame(height: 430)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)

                    if lines.isEmpty {
                        ContentUnavailableView("No lyrics to share", systemImage: "quote.bubble")
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Choose up to six lines")
                                .font(.headline)
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Button {
                                    toggle(index)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected.contains(index) ? (lyricColors?.accent ?? .accentColor) : .secondary)
                                        Text(line)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(.primary)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }
                }
                .padding(18)
            }
            .navigationTitle("Share lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        renderAndShare()
                    } label: {
                        if isRendering { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                    }
                    .disabled(selectedLines.isEmpty || isRendering)
                }
            }
        }
        .task {
            artwork = await ArtworkLoader.shared.image(for: song.url, maxPixels: 1_600)
            if selected.isEmpty, !lines.isEmpty {
                let current: Int = {
                    guard case .synced(let timed) = lyrics else { return 0 }
                    return max(0, timed.lineAt(positionMs))
                }()
                let start = min(current, max(lines.count - 1, 0))
                selected = IndexSet(integersIn: start...min(start + 2, lines.count - 1))
            }
        }
        .sheet(isPresented: Binding(get: { shareImage != nil }, set: { if !$0 { shareImage = nil } })) {
            if let shareImage { LyricsImageActivitySheet(image: shareImage) }
        }
    }

    private func toggle(_ index: Int) {
        if selected.contains(index) { selected.remove(index) }
        else if selected.count < 6 { selected.insert(index) }
    }

    @MainActor
    private func renderAndShare() {
        guard !selectedLines.isEmpty else { return }
        isRendering = true
        let canvas = LyricsShareCardCanvas(artwork: artwork, song: song, lines: selectedLines, colors: lyricColors)
            .frame(width: 1_080, height: 1_920)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        shareImage = renderer.uiImage
        isRendering = false
    }
}

struct LyricsShareCardCanvas: View {
    let artwork: UIImage?
    let song: Song
    let lines: [String]
    let colors: LyricsColors?

    var body: some View {
        ZStack {
            LinearGradient(colors: colors?.gradient ?? [.black, .gray, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let artwork {
                Image(uiImage: artwork).resizable().scaledToFill().opacity(0.34).blur(radius: 18)
            }
            LinearGradient(colors: [.black.opacity(0.12), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 58, weight: .bold, design: .rounded))
                    .foregroundStyle(colors?.content ?? .white)
                    .lineSpacing(10)
                    .minimumScaleFactor(0.55)
                Spacer().frame(height: 34)
                Text(song.title)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(colors?.content ?? .white)
                Text([song.artist, song.album].filter { !$0.trimmed.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(colors?.secondary ?? .white.opacity(0.78))
                Text("AMPIOS")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .tracking(3)
                    .foregroundStyle(colors?.accent ?? .white.opacity(0.85))
                    .padding(.top, 24)
            }
            .padding(76)
        }
        .clipped()
    }
}

struct LyricsImageActivitySheet: UIViewControllerRepresentable {
    let image: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
