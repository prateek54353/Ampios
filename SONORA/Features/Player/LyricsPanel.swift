import SwiftUI
import UIKit

/// The playing song's lyrics: synced lines follow the music (the current line bright, its words lit
/// as they are sung when the lyrics time them), a tap on a line seeks to it; plain lyrics scroll.
/// Without lyrics it shows what the online lookup is doing, never invented text. It sits on a
/// surface in the artwork's colours, with text colours checked for contrast against it.
struct LyricsPanel: View {
    let song: Song
    /// Set for Now Playing's card (Android's LyricsPanel): a "Lyrics" heading with this expand
    /// button, smaller lines, on the artwork-coloured card. Nil: the full-screen lyrics, with the
    /// source and the lyrics options, drawn on whatever is behind.
    var onExpand: (() -> Void)?
    /// Editorial full-screen layout with large typography, smooth active-line highlight, and soft depth blur.
    var immersive = false
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    @State private var artworkPalette = ArtworkPaletteState()
    @State private var artworkRevision = 0

    var body: some View {
        let colors = LyricsColors(artworkPalette.palette(for: song.url), scheme: scheme)
        let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
        LyricsPanelContent(song: song, onExpand: onExpand, immersive: immersive)
            .environment(\.palette, palette.lyrics(colors))
            .environment(\.lyricsColors, colors)
            .environment(\.lyricsCompact, onExpand != nil)
            .environment(\.lyricsImmersive, immersive)
            .background {
                if onExpand != nil {
                    CardSurface(colors: colors, shape: shape)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: onExpand != nil ? Radius.large : 0, style: .continuous))
            .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
                if note.object as? String == song.url.path { artworkRevision += 1 }
            }
            .task(id: "\(song.url.path)|\(artworkRevision)") {
                // Resolve cached colours synchronously; this task only fills a cold or edited cover.
                let revision = ArtworkLoader.shared.revision(for: song.url.path)
                let next = await LyricsPaletteCache.shared.palette(for: song.url)
                guard !Task.isCancelled else { return }
                artworkPalette.set(next, for: song.url, revision: revision)
            }
    }
}

/// Now Playing's card material (Android's carouselCardSurface without glass): the artwork's card
/// gradient falling from the top-leading corner, with a rim bright along the top.
struct CardSurface<S: InsettableShape>: View {
    let colors: LyricsColors
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(LinearGradient(colors: colors.cardGradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: colors.rim.opacity(0.5), location: 0),
                .init(color: colors.rim.opacity(0.12), location: 0.5),
                .init(color: .black.opacity(0.22), location: 1),
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}

private struct LyricsCompactKey: EnvironmentKey {
    static let defaultValue = false
}

private struct LyricsImmersiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Lyrics set for the small card in Now Playing: smaller lines, the current one nearer the top.
    var lyricsCompact: Bool {
        get { self[LyricsCompactKey.self] }
        set { self[LyricsCompactKey.self] = newValue }
    }

    /// Editorial full-screen lyrics mode with large white-lit active line and soft depth-of-field blur.
    var lyricsImmersive: Bool {
        get { self[LyricsImmersiveKey.self] }
        set { self[LyricsImmersiveKey.self] = newValue }
    }
}

extension AppPalette {
    /// This palette with the lyrics colours for text: current line, other lines, the timed word.
    func lyrics(_ colors: LyricsColors) -> AppPalette {
        AppPalette(primary: colors.accent, onPrimary: colors.surface, background: background, surface: colors.surface,
                   surfaceVariant: colors.content.opacity(0.12), onSurface: colors.content,
                   onSurfaceVariant: colors.secondary, outline: colors.secondary.opacity(0.4))
    }
}

/// Reusable lyrics options menu with a custom label (used for standard headers and seamless immersive Title/Artist tap).
struct LyricsOptionsMenu<LabelContent: View>: View {
    let song: Song
    var onClose: (() -> Void)? = nil
    @ViewBuilder let label: () -> LabelContent
    @Environment(LyricsStore.self) private var store
    @Environment(AppSettings.self) private var settings: AppSettings?
    @State private var searching = false
    @State private var timingContext: LyricsTimingContext?
    @State private var searchText = ""

    var body: some View {
        let lyrics = store.current?.songId == song.id ? store.current : nil
        Menu {
            if store.canEmbed {
                Button { store.embedLyrics() } label: {
                    Label(L("Embed lyrics in file"), systemImage: "arrow.down.doc")
                }
                .disabled(store.embeddingLyrics)
            }
            if store.canDownload {
                Button { store.downloadLyrics() } label: { Label(L("Download lyrics"), systemImage: "arrow.down.circle") }
                    .disabled(store.savingLyrics)
            }
            if let saved = store.savedLyrics {
                Button(role: .destructive) { store.removeDownloadedLyrics() } label: {
                    Label(saved.explicitDownload == true ? L("Remove downloaded lyrics") : L("Remove previously saved lyrics"), systemImage: "trash")
                }.disabled(store.savingLyrics)
            }
            if let lyrics, case .synced? = lyrics.parsed {
                Button {
                    timingContext = LyricsTimingContext(song: song, lyrics: lyrics)
                } label: { Label(L("Adjust timing…"), systemImage: "timer") }
            }
            Divider()
            Button { store.refresh() } label: { Label(L("Refresh online lyrics"), systemImage: "arrow.clockwise") }
            Button {
                searchText = "\(song.title) \(song.artist)"
                searching = true
            } label: { Label(L("Search online…"), systemImage: "magnifyingglass") }
            if let lyrics, lyrics.hasFileLyrics, lyrics.origin != .file {
                Button { store.useFileLyrics() } label: { Label(L("Use the file's lyrics"), systemImage: "doc.text") }
            }
            if let settings {
                Button {
                    settings.lyricsTranslationEnabled.toggle()
                } label: {
                    Label(
                        settings.lyricsTranslationEnabled ? L("Hide translation") : L("Translate lyrics"),
                        systemImage: "character.bubble"
                    )
                }
                Menu {
                    Button {
                        settings.lyricsTranslationLanguage = .system
                        settings.lyricsTranslationEnabled = true
                    } label: {
                        Label(L("System default"), systemImage: settings.lyricsTranslationLanguage == .system ? "checkmark" : "")
                    }
                    ForEach(AppLanguage.supportedLanguages) { lang in
                        Button {
                            settings.lyricsTranslationLanguage = lang
                            settings.lyricsTranslationEnabled = true
                        } label: {
                            Label(lang.nativeName, systemImage: settings.lyricsTranslationLanguage == lang ? "checkmark" : "")
                        }
                    }
                } label: {
                    Label(L("Target language"), systemImage: "globe")
                }
            }
            if let onClose {
                Divider()
                Button(action: onClose) {
                    Label(L("Close lyrics"), systemImage: "chevron.down")
                }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Lyrics options")
        .sheet(item: $timingContext) { context in
            if let lyrics = store.current, LyricsTimingContext(song: song, lyrics: lyrics) == context {
                LyricsTimingEditor(song: song, lyrics: lyrics, context: context, preferences: store.timingPreferences)
            }
        }
        .sheet(isPresented: $searching, onDismiss: { store.closeSearch() }) {
            LyricsSearchSheet(searchText: $searchText, onDismiss: { searching = false })
                .task { if !searchText.isBlank { store.search(searchText) } }
        }
        .onChange(of: song.id) { _, _ in timingContext = nil }
        .onChange(of: store.current?.sourceID) { _, _ in timingContext = nil }
    }
}

/// Reusable lyrics options menu button for standard lyrics headers.
struct LyricsOptionsButton: View {
    let song: Song
    var floatingStyle = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette

    var body: some View {
        LyricsOptionsMenu(song: song) {
            if floatingStyle {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassCircle(enabled: settings.glassEnabled, interactive: true)
                    .environment(\.colorScheme, .dark)
            } else {
                Image(systemName: "ellipsis.circle").font(.body.weight(.semibold)).foregroundStyle(palette.onSurface)
                    .frame(width: 44, height: 32).contentShape(Rectangle())
            }
        }
    }
}

private struct LyricsPanelContent: View {
    let song: Song
    let onExpand: (() -> Void)?
    let immersive: Bool
    @Environment(LyricsStore.self) private var store
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.palette) private var palette
    @Environment(\.lyricsCompact) private var compact
    @State private var translator = LyricsTranslationStore.shared
    @State private var searching = false
    @State private var timingContext: LyricsTimingContext?
    @State private var searchText = ""

    var body: some View {
        let lyrics = store.current?.songId == song.id ? store.current : nil
        let translationEnabled = settings?.lyricsTranslationEnabled ?? false
        let targetLang = settings?.lyricsTranslationLanguage ?? .system
        let activeTranslations: [Int: String] = (
            translationEnabled
            && translator.activeSongId == song.id
            && !translator.isSameLanguage
        ) ? translator.translatedLines : [:]
        VStack(spacing: 0) {
            if let onExpand {
                cardHeader(lyrics, onExpand)
            } else if !immersive {
                header(lyrics)
                if let lyrics, case .synced? = lyrics.parsed {
                    Button("Not synced? Adjust timing") {
                        timingContext = LyricsTimingContext(song: song, lyrics: lyrics)
                    }
                    .font(.caption).foregroundStyle(palette.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.heroGutter).padding(.vertical, Spacing.sm)
                }
            }
            if let notice = store.embedNotice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(immersive ? .white.opacity(0.92) : palette.onSurface)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background((immersive ? Color.white.opacity(0.16) : palette.surfaceVariant), in: Capsule())
                    .padding(.vertical, Spacing.xs)
            }
            if let error = store.downloadError {
                Text(error).font(.footnote)
                    .foregroundStyle(immersive ? Color.white.opacity(0.8) : .secondary)
                    .padding(.horizontal)
            }
            if !immersive, let notice = lyrics?.syncedServiceNotice {
                Text(notice).font(.caption).foregroundStyle(palette.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? Spacing.lg : Spacing.heroGutter)
                    .padding(.vertical, Spacing.xs)
            }
            if translationEnabled, lyrics?.parsed != nil, translator.activeSongId == song.id {
                if translator.isTranslating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(immersive ? .white : nil)
                        Text(L("Translating lyrics…"))
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(immersive ? Color.white.opacity(0.8) : palette.onSurfaceVariant)
                    .padding(.vertical, 4)
                } else if translator.translationFailed {
                    Text(L("Translation unavailable right now"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(immersive ? Color.white.opacity(0.72) : palette.onSurfaceVariant)
                        .padding(.vertical, 4)
                }
            }
            if let lyrics, let parsed = lyrics.parsed {
                switch parsed {
                case .synced(let lines):
                    SyncedLyricsView(lyrics: parsed, lines: lines,
                                     offsetMs: store.timingPreferences.offset(for: LyricsTimingContext(song: song, lyrics: lyrics)),
                                     translations: activeTranslations)
                case .plain(let lines): plain(lines, translations: activeTranslations)
                }
            } else if let onExpand {
                lookupLine(lyrics?.lookup ?? .searching, onExpand)
            } else {
                status(lyrics?.lookup ?? .searching)
            }
        }
        .sheet(item: $timingContext) { context in
            if let lyrics = store.current, LyricsTimingContext(song: song, lyrics: lyrics) == context {
                LyricsTimingEditor(song: song, lyrics: lyrics, context: context, preferences: store.timingPreferences)
            }
        }
        .onChange(of: song.id) { _, _ in timingContext = nil }
        .onChange(of: store.current?.sourceID) { _, _ in timingContext = nil }
        .task(id: song.id) { store.shown(song) }
        .task(id: "\(song.id)|\(translationEnabled)|\(targetLang.rawValue)|\(LyricsTranslationStore.stableHash(lyrics?.text ?? ""))") {
            guard translationEnabled, let parsed = lyrics?.parsed else {
                if !translationEnabled { translator.clear() }
                return
            }
            let lyricLines: [LyricLine]
            switch parsed {
            case .synced(let lines): lyricLines = lines
            case .plain(let lines): lyricLines = lines.map { LyricLine(timeMs: 0, text: $0) }
            }
            translator.prepare(songId: song.id, lines: lyricLines, targetLanguage: targetLang)
        }
        .sheet(isPresented: $searching, onDismiss: { store.closeSearch() }) {
            LyricsSearchSheet(searchText: $searchText, onDismiss: { searching = false })
                .task { if !searchText.isBlank { searchLyrics(searchText) } }
        }
    }

    private func cardHeader(_ lyrics: SongLyrics?, _ onExpand: @escaping () -> Void) -> some View {
        let plain = if case .plain? = lyrics?.parsed { true } else { false }
        return HStack {
            Text(plain ? "Lyrics · not synced" : "Lyrics").font(.subheadline.weight(.semibold)).foregroundStyle(palette.onSurface)
            Spacer()
            Button(action: onExpand) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.onSurface)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand lyrics")
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.xs)
        .padding(.top, Spacing.xs)
    }

    /// No lyrics text (yet) in the card: what the lookup is doing, never invented lyrics.
    private func lookupLine(_ lookup: LyricsLookup, _ onExpand: @escaping () -> Void) -> some View {
        let info = statusText(lookup)
        return Button(action: onExpand) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: lookup.isSearching ? "waveform" : "text.quote")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primary)
                Text(info.0)
                    .font(.headline)
                    .foregroundStyle(palette.onSurface)
                Text(lookup.isSearching ? "Lyrics will appear here when they are ready." : "Tap to open lyrics tools and search for another version.")
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Spacing.lg)
            .background(palette.surfaceVariant.opacity(0.42), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func header(_ lyrics: SongLyrics?) -> some View {
        HStack {
            Text(origin(lyrics)).font(.caption.weight(.semibold)).foregroundStyle(palette.onSurfaceVariant).lineLimit(1)
            Spacer()
            LyricsOptionsButton(song: song, floatingStyle: false)
        }
        .padding(.horizontal, Spacing.heroGutter)
    }

    private func origin(_ lyrics: SongLyrics?) -> String {
        guard let lyrics, lyrics.text != nil else { return "Lyrics" }
        switch lyrics.origin {
        case .file: return lyrics.parsed.map { if case .plain = $0 { "Lyrics · not synced" } else { "Lyrics · embedded" } } ?? "Lyrics"
        case .online, .onlineSaved:
            return "From \(lyrics.provider ?? "online") · \(lyrics.timing?.label ?? "")" + (store.currentIsDownloaded ? " · downloaded" : (lyrics.origin == .onlineSaved ? " · cached" : ""))
        }
    }

    private func plain(_ lines: [String], translations: [Int: String] = [:]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: immersive ? Spacing.md : Spacing.sm) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.isEmpty ? " " : line)
                            .font(compact ? .headline : (immersive ? .system(size: 24, weight: .bold) : .title3.weight(.semibold)))
                            .foregroundStyle(immersive ? Color.white.opacity(0.92) : palette.onSurface)
                        if let translated = translations[index], !line.isEmpty {
                            Text(translated)
                                .font(compact ? .subheadline : (immersive ? .system(size: 16, weight: .medium) : .callout.weight(.medium)))
                                .foregroundStyle(immersive ? palette.primary.opacity(0.88) : palette.primary.opacity(0.9))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, compact ? Spacing.lg : (immersive ? 24 : Spacing.heroGutter))
            .padding(.trailing, compact ? Spacing.lg : (immersive ? 76 : Spacing.heroGutter))
            .padding(.top, Spacing.lg)
            .padding(.bottom, immersive ? 120 : Spacing.lg)
        }
        .scrollIndicators(.hidden)
    }

    private func status(_ lookup: LyricsLookup) -> some View {
        let info = statusText(lookup)
        return VStack(spacing: Spacing.md) {
            Spacer()
            ZStack {
                Circle()
                    .fill(immersive ? Color.white.opacity(0.12) : palette.surfaceVariant)
                    .frame(width: 64, height: 64)
                if lookup.isSearching {
                    ProgressView().tint(immersive ? .white : palette.primary)
                } else {
                    Image(systemName: statusIcon(lookup))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(immersive ? .white : palette.primary)
                }
            }
            Text(info.0).font(.headline)
                .foregroundStyle(immersive ? Color.white.opacity(0.92) : palette.onSurface)
                .multilineTextAlignment(.center)
            Text(info.1 ? "Try again or search for a different lyrics source." : "Lyrics are shown here when they are available.")
                .font(.subheadline)
                .foregroundStyle(immersive ? Color.white.opacity(0.68) : palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
            if !lookup.isSearching {
                HStack(spacing: Spacing.sm) {
                    if info.1 { Button(L("Retry")) { store.refresh() }.buttonStyle(.bordered) }
                    Button(L("Search online…")) {
                        searchText = "\(song.title) \(song.artist)"
                        searching = true
                    }
                    .foregroundStyle(immersive ? .white : palette.primary)
                }
                if let url = LyricsWebSearch.url(for: "\(song.title) \(song.artist)") {
                    Link(L("Search the web"), destination: url)
                        .foregroundStyle(immersive ? Color.white.opacity(0.8) : palette.primary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, Spacing.xl)
        .frame(maxWidth: .infinity)
    }

    private func statusText(_ lookup: LyricsLookup) -> (String, Bool) {
        switch lookup {
        case .searching: return ("Looking for lyrics online…", false)
        case .notFound: return ("No matching synced lyrics found. Search online for available versions.", false)
        case .instrumental: return ("This track is instrumental.", false)
        case .offline: return ("Synced lyrics couldn’t be checked while offline.", true)
        case .rateLimited, .failed: return ("No alternate lyrics could be loaded. Search online for other versions.", true)
        case .switching: return ("Looking for lyrics from another source…", false)
        case .usingFallback: return ("No alternate lyrics could be loaded.", true)
        case .idle: return ("No synced lyrics available. Search online for other versions.", false)
        }
    }

    private func statusIcon(_ lookup: LyricsLookup) -> String {
        switch lookup {
        case .notFound: return "text.magnifyingglass"
        case .instrumental: return "music.note"
        case .offline: return "wifi.slash"
        case .rateLimited, .failed, .usingFallback: return "exclamationmark.triangle"
        case .switching: return "arrow.triangle.2.circlepath"
        case .idle, .searching: return "text.quote"
        }
    }

    private func searchLyrics(_ query: String) {
        SearchHistoryStore.shared.remember(query, in: "lyrics")
        store.search(query)
    }
}

struct LyricsSearchSheet: View {
    @Binding var searchText: String
    let onDismiss: () -> Void
    @Environment(LyricsStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var searchFocused = false

    var body: some View {
        NavigationStack {
            List {
                if searchText.isBlank, !SearchHistoryStore.shared.entries("lyrics").isEmpty {
                    Section {
                        RecentSearchesView(scope: "lyrics") {
                            searchText = $0
                            searchLyrics($0)
                        }
                    }.toolSectionAppearance()
                }
                Section {
                    Button {
                        searchLyrics(searchText)
                        searchFocused = false
                    } label: {
                        Label(L("Search"), systemImage: "magnifyingglass")
                            .foregroundStyle(searchText.isBlank ? palette.onSurfaceVariant : palette.primary)
                    }
                    .disabled(searchText.isBlank)
                    if let url = LyricsWebSearch.url(for: searchText) {
                        Link(destination: url) {
                            Label(L("Search the web"), systemImage: "safari")
                                .foregroundStyle(palette.primary)
                        }
                    }
                } footer: {
                    Text(L("Opens in your browser."))
                }.toolSectionAppearance()
                Section {
                    switch store.current?.search ?? .idle {
                    case .idle: EmptyView()
                    case .searching: ProgressView().frame(maxWidth: .infinity)
                    case .error(let message): Text(message).foregroundStyle(palette.onSurfaceVariant)
                    case .results(let candidates): searchResults(candidates)
                    case .resultsWithNotice(let candidates, let notice):
                        Text(notice).font(.caption).foregroundStyle(palette.onSurfaceVariant)
                        searchResults(candidates)
                    }
                }.toolSectionAppearance()
            }
            .modifier(ToolPageAppearance())
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                GlassSearchField(
                    text: $searchText,
                    prompt: L("Title and artist"),
                    focused: $searchFocused,
                    close: { searchFocused = false; searchText = "" },
                    identifier: "lyricsSearchField",
                    historyScope: "lyrics"
                )
                .onSubmit { searchLyrics(searchText) }
                .padding(.horizontal, Spacing.gutter)
                .padding(.vertical, Spacing.sm)
                .background(palette.background.opacity(0.92))
            }
            .navigationTitle(L("Search lyrics online"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { onDismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func searchResults(_ candidates: [LyricsCandidate]) -> some View {
        if candidates.isEmpty { Text(L("No results.")).foregroundStyle(palette.onSurfaceVariant) }
        ForEach(candidates) { candidate in
            Button {
                store.choose(candidate)
                onDismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.trackName).foregroundStyle(palette.onSurface)
                    Text([candidate.artistName, candidate.provider, candidate.timing.label].joined(separator: " · "))
                        .font(.caption).foregroundStyle(palette.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
    }

    private func searchLyrics(_ query: String) {
        SearchHistoryStore.shared.remember(query, in: "lyrics")
        store.search(query)
    }
}

/// Time-synced lines that follow playback.
struct SyncedLyricsView: View {
    let lyrics: Lyrics
    let lines: [LyricLine]
    var offsetMs: Int64 = 0
    var translations: [Int: String] = [:]
    @Environment(PlayerController.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.lyricsColors) private var colors
    @Environment(\.lyricsCompact) private var compact
    @Environment(\.lyricsImmersive) private var immersive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.playerInMotion) private var playerInMotion
    @Environment(\.visualWorkBudget) private var budget
    @State private var visible = true
    @State private var followsPlayback = true

    var body: some View {
        // The list only needs to reconsider its active line at 30 Hz. Each word renderer owns
        // a separate display-link clock and paints at the display's native refresh cadence.
        let interval = 1.0 / 30.0
        TimelineView(.animation(minimumInterval: interval,
                                paused: !player.state.isPlaying || !visible || scenePhase != .active || playerInMotion)) { _ in
            let position = LyricsTimingPreferences.lyricsPosition(playbackMs: player.displayPositionMs(), offsetMs: offsetMs)
            let currentLine = lyrics.lineAt(position)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: compact ? Spacing.md : (immersive ? 22 : Spacing.lg)) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Button { player.seek(to: LyricsTimingPreferences.playbackPosition(lyricMs: line.timeMs, offsetMs: offsetMs)) } label: {
                                lineText(line, index: index, current: currentLine, position: position)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .id(index)
                        }
                    }
                    .padding(.leading, compact ? Spacing.lg : (immersive ? 24 : Spacing.heroGutter))
                    .padding(.trailing, compact ? Spacing.lg : (immersive ? 76 : Spacing.heroGutter))
                    .padding(.top, compact ? Spacing.lg : (immersive ? 18 : 120))
                    .padding(.bottom, compact ? 200 : (immersive ? 140 : 120))
                }
                .scrollIndicators(.hidden)
                .mask {
                    if immersive {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.00),
                            .init(color: .white.opacity(0.6), location: 0.08),
                            .init(color: .white, location: 0.16),
                            .init(color: .white, location: 0.84),
                            .init(color: .clear, location: 1.00),
                        ], startPoint: .top, endPoint: .bottom)
                    } else {
                        Rectangle()
                    }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in followsPlayback = false }
                )
                .onChange(of: currentLine) { _, line in
                    // Keep the scroll transition in step with the lyric emphasis. A slightly
                    // longer ease avoids the abrupt stop/start feel when lines are close together.
                    guard followsPlayback else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                        proxy.scrollTo(max(line, 0), anchor: anchor)
                    }
                }
                .onAppear { proxy.scrollTo(max(currentLine, 0), anchor: anchor) }
                .overlay(alignment: .bottom) {
                    if !followsPlayback && currentLine >= 0 {
                        Button {
                            followsPlayback = true
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                                proxy.scrollTo(currentLine, anchor: anchor)
                            }
                        } label: {
                            Label("Follow playback", systemImage: "dot.radiowaves.left.and.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(immersive ? .white : palette.onSurface)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(immersive ? Color.black.opacity(0.42) : palette.surface, in: Capsule())
                                .overlay(Capsule().stroke(immersive ? Color.white.opacity(0.18) : palette.outline.opacity(0.4), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .padding(.bottom, compact ? 18 : 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .reportsScrollVisibility { visible = $0 }
    }

    private var anchor: UnitPoint {
        if compact { return UnitPoint(x: 0.5, y: 0.25) }
        return immersive ? UnitPoint(x: 0.5, y: 0.24) : .center
    }

    private func lineText(_ line: LyricLine, index: Int, current: Int, position: Int64) -> some View {
        let isCurrent = current >= 0 && lines.indices.contains(current) && line.timeMs == lines[current].timeMs
        let distance = abs(index - current)
        let bracketed = BracketedLyricContent.split(text: line.text, words: line.words)
        let text = bracketed.primary.isEmpty ? "♪" : bracketed.primary
        let wordTimed = isCurrent && !(bracketed.words?.isEmpty ?? true)
        let vocalistAlignment: HorizontalAlignment = line.vocalist == 2 ? .trailing : .leading
        let vocalistFrameAlignment: Alignment = line.vocalist == 2 ? .trailing : .leading
        let fontSize: CGFloat = compact ? 17 : (immersive ? 30 : 22)
        let fontWeight: UIFont.Weight = .bold
        let font = UIFontMetrics(forTextStyle: compact ? .headline : .title2)
            .scaledFont(for: UIFont.systemFont(ofSize: fontSize, weight: fontWeight))
        let completedColor = UIColor(immersive ? Color.white.opacity(0.92) : palette.onSurface)
        // Use a neutral high-luminance active word instead of the artwork accent, which can
        // become dark on a bright cover. Keep the full active line equally readable.
        let activeColor = UIColor(immersive ? .white : palette.onSurface)
        // A word-timed line is still the active lyric before its first word
        // starts and between timed segments. Keep its pending text readable;
        // the completed/active overlays then add the stronger karaoke emphasis.
        let pendingColor: UIColor = {
            // Keep the full active word-synced line as bright as the line-synced renderer.
            if immersive { return UIColor(Color.white.opacity(0.88)) }
            return UIColor(palette.onSurface.opacity(0.86))
        }()
        let inactiveColor: Color = {
            if immersive {
                let opacity: Double
                if index == current - 1 { opacity = 0.28 }
                else if index == current + 1 { opacity = 0.44 }
                else if distance == 2 { opacity = 0.28 }
                else { opacity = 0.18 }
                return Color.white.opacity(opacity)
            }
            let fade = compact ? 1 : max(1 - Double(distance) * 0.15, 0.45)
            return palette.onSurfaceVariant.opacity(fade)
        }()
        let translationColor: Color = {
            if immersive {
                if isCurrent { return palette.primary.opacity(0.95) }
                let opacity: Double = index == current - 1 ? 0.24 : (index == current + 1 ? 0.36 : (distance == 2 ? 0.24 : 0.16))
                return Color.white.opacity(opacity)
            }
            return isCurrent ? palette.primary : palette.onSurfaceVariant.opacity(compact ? 0.8 : max(0.85 - Double(distance) * 0.14, 0.35))
        }()
        let lineBlur: CGFloat = {
            guard immersive, !isCurrent, !reduceMotion, budget.allowsDecorativeMotion else { return 0 }
            if distance == 1 { return 0.4 }
            if distance == 2 { return 1.0 }
            return 1.8
        }()
        let lyricContent = VStack(alignment: vocalistAlignment, spacing: compact ? 2 : 5) {
            if wordTimed, let words = bracketed.words {
                SyncedLyricWordText(
                    text: text,
                    words: words,
                    isPlaying: player.state.isPlaying && visible && scenePhase == .active && !playerInMotion,
                    nextLineTimeMs: lines.indices.contains(index + 1) ? lines[index + 1].timeMs : nil,
                    offsetMs: offsetMs,
                    font: font,
                    tracking: immersive ? -0.4 : 0,
                    alignment: line.vocalist == 2 ? .right : .left,
                    pendingColor: pendingColor,
                    completedColor: completedColor,
                    activeColor: activeColor
                )
                .frame(maxWidth: .infinity, alignment: vocalistFrameAlignment)
                .accessibilityLabel(text)
            } else {
                Text(text)
                    .font(compact ? .headline : (immersive ? .system(size: 30, weight: .bold) : .title2.weight(.bold)))
                    .tracking(immersive ? -0.4 : 0)
                    .lineSpacing(immersive ? 1 : 0)
                    .foregroundStyle(isCurrent ? (immersive ? Color.white : palette.onSurface) : inactiveColor)
                    .multilineTextAlignment(line.vocalist == 2 ? .trailing : .leading)
            }
            if !bracketed.aside.isEmpty {
                Text(bracketed.aside)
                    .font(compact ? .system(size: 13, weight: .medium)
                          : (immersive ? .system(size: 19, weight: .semibold) : .callout.weight(.medium)))
                    .foregroundStyle(isCurrent ? (immersive ? Color.white.opacity(0.74) : palette.onSurfaceVariant) : inactiveColor)
                    .multilineTextAlignment(line.vocalist == 2 ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: vocalistFrameAlignment)
            }
            if let translated = translations[index], !line.text.isEmpty {
                Text(translated)
                    .font(compact ? .subheadline.weight(.medium) : (immersive ? .system(size: 18, weight: .medium) : .callout.weight(.medium)))
                    .foregroundStyle(translationColor)
                    .lineSpacing(immersive ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: vocalistFrameAlignment)

        return lyricContent
            .padding(.horizontal, isCurrent && immersive ? 16 : 0)
            .padding(.vertical, isCurrent && immersive ? 13 : 0)
            .background {
                if isCurrent && immersive {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(colors?.activeLineFill ?? palette.surface.opacity(0.56))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(colors?.activeLineStroke ?? palette.primary.opacity(0.55), lineWidth: 1)
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: vocalistFrameAlignment)
            .blur(radius: lineBlur)
            .scaleEffect(isCurrent || compact || immersive ? 1 : 0.96, anchor: line.vocalist == 2 ? .trailing : .leading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isCurrent)
    }
}

/// Moves parenthetical and square/curly bracket ad-libs beneath their lyric line. Enhanced-LRC
/// timestamps stay attached to the words in the main line; the aside follows its parent line.
private struct BracketedLyricContent {
    let primary: String
    let aside: String
    let words: [LyricWord]?

    static func split(text: String, words: [LyricWord]?) -> Self {
        var inside: Character?
        var primary = ""
        var aside = ""

        func append(_ fragment: String, to result: inout String, and asideResult: inout String, inside: inout Character?) {
            for character in fragment {
                if let closing = inside.flatMap(closeFor) {
                    if character == closing { inside = nil }
                    else { asideResult.append(character) }
                    continue
                }
                if isOpening(character) { inside = character }
                else { result.append(character) }
            }
        }

        let mainWords: [LyricWord]? = words.map { timedWords in
            timedWords.compactMap { word in
                var wordPrimary = ""
                append(word.text, to: &wordPrimary, and: &aside, inside: &inside)
                guard !wordPrimary.isBlank else { return nil }
                return LyricWord(timeMs: word.timeMs, text: wordPrimary)
            }
        }
        if words == nil { append(text, to: &primary, and: &aside, inside: &inside) }
        else { primary = mainWords?.map(\.text).joined() ?? "" }
        return Self(primary: primary.trimmed, aside: aside.trimmed, words: mainWords)
    }

    private static func isOpening(_ character: Character) -> Bool { character == "(" || character == "[" || character == "{" }
    private static func closeFor(_ character: Character) -> Character? {
        switch character {
        case "(": ")"
        case "[": "]"
        case "{": "}"
        default: nil
        }
    }
}

/// SwiftUI text renderer for enhanced-LRC words.
///
/// Keeping the lyric as a native Text view is deliberate: the previous UIKit/Core Text
/// bridge could report a zero-height layout during SwiftUI's lazy-list updates, making the
/// entire active line disappear. Native Text owns measurement, wrapping and drawing, so the
/// active line always retains the same layout as the surrounding lyric lines.
private struct SyncedLyricWordText: View {
    let text: String
    let words: [LyricWord]
    let isPlaying: Bool
    let nextLineTimeMs: Int64?
    let offsetMs: Int64
    let font: UIFont
    let tracking: CGFloat
    let alignment: NSTextAlignment
    let pendingColor: UIColor
    let completedColor: UIColor
    let activeColor: UIColor
    @Environment(PlayerController.self) private var player

    private func renderedText(at positionMs: Int64) -> Text {
        var result = Text("")
        for index in words.indices {
            let word = words[index]
            let start = word.timeMs
            let end: Int64 = {
                if index + 1 < words.count, words[index + 1].timeMs > start {
                    return words[index + 1].timeMs
                }
                if let nextLineTimeMs, nextLineTimeMs > start { return nextLineTimeMs }
                return start + 650
            }()
            let color: UIColor
            if positionMs >= end {
                color = completedColor
            } else if positionMs >= start {
                // Reveal each sung word from the pending line tint into full white. Completed
                // words keep nearly all of their luminance, so the line never goes muddy.
                let duration = max(end - start, 1)
                let progress = min(max(Double(positionMs - start) / Double(duration), 0), 1)
                let eased = 1 - pow(1 - progress, 2)
                color = Self.blend(pendingColor, activeColor, amount: eased)
            } else {
                color = pendingColor
            }
            result = result + Text(word.text).foregroundColor(Color(uiColor: color))
        }
        return result
    }

    private static func blend(_ from: UIColor, _ to: UIColor, amount: Double) -> UIColor {
        let t = CGFloat(amount.clamped(0, 1))
        var fr: CGFloat = 0, fg: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        from.getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
        to.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
        return UIColor(
            red: fr + (tr - fr) * t,
            green: fg + (tg - fg) * t,
            blue: fb + (tb - fb) * t,
            alpha: fa + (ta - fa) * t
        )
    }

    var body: some View {
        // Request ProMotion's full 120 Hz cadence when the device and system allow it;
        // 60 Hz displays naturally deliver at their own refresh rate.
        TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !isPlaying)) { _ in
            let livePosition = LyricsTimingPreferences.lyricsPosition(
                playbackMs: player.displayPositionMs(), offsetMs: offsetMs
            )
            renderedText(at: livePosition)
                .font(Font(font))
                .tracking(tracking)
                .multilineTextAlignment(alignment == .right ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(text)
                .shadow(color: .white.opacity(0.12), radius: 3)
        }
    }
}
