import SwiftUI
import CoreText
import UIKit
import QuartzCore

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
            .background { if onExpand != nil { CardSurface(colors: colors, shape: shape) } }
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
        let text = switch lookup {
        case .idle: "Lyrics unavailable"
        case .searching: "Looking for lyrics…"
        case .notFound: "No synced lyrics found · search online"
        case .instrumental: "Instrumental"
        case .offline: "Offline · synced lyrics couldn’t be checked"
        case .rateLimited, .failed: "No alternate lyrics available · search online"
        case .switching: "Checking another lyrics source…"
        case .usingFallback: "Lyrics unavailable · search online"
        }
        return Button(action: onExpand) {
            Text(text).font(.headline).foregroundStyle(palette.onSurfaceVariant)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
            if lookup.isSearching { ProgressView().tint(immersive ? .white : nil) }
            Text(info.0).font(.body)
                .foregroundStyle(immersive ? Color.white.opacity(0.76) : palette.onSurfaceVariant)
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
    @Environment(\.lyricsCompact) private var compact
    @Environment(\.lyricsImmersive) private var immersive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.playerInMotion) private var playerInMotion
    @Environment(\.visualWorkBudget) private var budget
    @State private var visible = true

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
                .onChange(of: currentLine) { _, line in
                    // Keep the scroll transition in step with the lyric emphasis. A slightly
                    // longer ease avoids the abrupt stop/start feel when lines are close together.
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                        proxy.scrollTo(max(line, 0), anchor: anchor)
                    }
                }
                .onAppear { proxy.scrollTo(max(currentLine, 0), anchor: anchor) }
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
        let text = line.text.isEmpty ? "♪" : line.text
        let wordTimed = isCurrent && !(line.words?.isEmpty ?? true)
        let vocalistAlignment: HorizontalAlignment = line.vocalist == 2 ? .trailing : .leading
        let vocalistFrameAlignment: Alignment = line.vocalist == 2 ? .trailing : .leading
        let fontSize: CGFloat = compact ? 17 : (immersive ? 30 : 22)
        let fontWeight: UIFont.Weight = .bold
        let font = UIFontMetrics(forTextStyle: compact ? .headline : .title2)
            .scaledFont(for: UIFont.systemFont(ofSize: fontSize, weight: fontWeight))
        let completedColor = UIColor(immersive ? .white : palette.onSurface)
        let activeColor = UIColor(immersive ? .white : palette.primary)
        // A word-timed line is still the active lyric before its first word
        // starts and between timed segments. Keep its pending text readable;
        // the completed/active overlays then add the stronger karaoke emphasis.
        let pendingColor: UIColor = {
            if immersive { return UIColor.white.withAlphaComponent(0.82) }
            return UIColor(palette.onSurface).withAlphaComponent(0.78)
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
        return VStack(alignment: vocalistAlignment, spacing: compact ? 2 : 5) {
            if wordTimed, let words = line.words {
                SyncedLyricWordText(
                    text: text,
                    words: words,
                    positionMs: position,
                    isPlaying: player.state.isPlaying && visible && scenePhase == .active && !playerInMotion,
                    nextLineTimeMs: lines.indices.contains(index + 1) ? lines[index + 1].timeMs : nil,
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
            if let translated = translations[index], !line.text.isEmpty {
                Text(translated)
                    .font(compact ? .subheadline.weight(.medium) : (immersive ? .system(size: 18, weight: .medium) : .callout.weight(.medium)))
                    .foregroundStyle(translationColor)
                    .lineSpacing(immersive ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: vocalistFrameAlignment)
        .blur(radius: lineBlur)
        .scaleEffect(isCurrent || compact || immersive ? 1 : 0.96, anchor: line.vocalist == 2 ? .trailing : .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isCurrent)
    }
}

/// Native Core Text renderer for enhanced-LRC words. Unlike rebuilding a SwiftUI Text for every
/// character, it lays out the lyric once and moves a sub-pixel clipping edge across each timed word.
private struct SyncedLyricWordText: UIViewRepresentable {
    let text: String
    let words: [LyricWord]
    let positionMs: Int64
    let isPlaying: Bool
    let nextLineTimeMs: Int64?
    let font: UIFont
    let tracking: CGFloat
    let alignment: NSTextAlignment
    let pendingColor: UIColor
    let completedColor: UIColor
    let activeColor: UIColor

    func makeUIView(context: Context) -> CoreTextLyricDrawingView {
        CoreTextLyricDrawingView()
    }

    func updateUIView(_ view: CoreTextLyricDrawingView, context: Context) {
        view.configure(
            text: text,
            words: words,
            positionMs: positionMs,
            isPlaying: isPlaying,
            nextLineTimeMs: nextLineTimeMs,
            font: font,
            tracking: tracking,
            alignment: alignment,
            pendingColor: pendingColor,
            completedColor: completedColor,
            activeColor: activeColor
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CoreTextLyricDrawingView, context: Context) -> CGSize {
        uiView.measure(width: proposal.width ?? 320)
    }
}

private final class CoreTextLyricDrawingView: UIView {
    private var lyricText = ""
    private var words: [LyricWord] = []
    private var reportedPositionMs: Int64 = 0
    private var isPlaying = false
    private var anchorPositionMs: Double = 0
    private var anchorUptime = CACurrentMediaTime()
    private var clockRate = 1.0
    private var displayLink: CADisplayLink?
    private var nextLineTimeMs: Int64?
    private var font = UIFont.systemFont(ofSize: 22, weight: .bold)
    private var tracking: CGFloat = 0
    private var alignment: NSTextAlignment = .left
    private var pendingColor = UIColor.secondaryLabel
    private var completedColor = UIColor.label
    private var activeColor = UIColor.systemBlue

    private var pendingFrame: CTFrame?
    private var completedFrame: CTFrame?
    private var activeFrame: CTFrame?
    private var cachedWidth: CGFloat = -1
    private var cachedTextKey = ""
    private var cachedMeasureKey = ""
    private var cachedMeasuredSize = CGSize.zero
    private var cachedWordBoxes: [[(rect: CGRect, rightToLeft: Bool)]] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        backgroundColor = .clear
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        text: String,
        words: [LyricWord],
        positionMs: Int64,
        isPlaying: Bool,
        nextLineTimeMs: Int64?,
        font: UIFont,
        tracking: CGFloat,
        alignment: NSTextAlignment,
        pendingColor: UIColor,
        completedColor: UIColor,
        activeColor: UIColor
    ) {
        let key = "\(text)|\(words.map(\.text).joined(separator: "\\u{1F}"))|\(font)|\(tracking)|\(alignment.rawValue)|\(bounds.width)|\(pendingColor.hash)|\(completedColor.hash)|\(activeColor.hash)"
        let layoutChanged = key != cachedTextKey
        updateClock(reportedPositionMs: positionMs, playing: isPlaying)
        self.lyricText = text
        self.words = words
        self.nextLineTimeMs = nextLineTimeMs
        self.font = font
        self.tracking = tracking
        self.alignment = alignment
        self.pendingColor = pendingColor
        self.completedColor = completedColor
        self.activeColor = activeColor
        if layoutChanged {
            cachedTextKey = key
            rebuildFrames(width: max(bounds.width, 1))
        }
        setNeedsDisplay()
    }

    deinit {
        displayLink?.invalidate()
    }

    private func updateClock(reportedPositionMs: Int64, playing: Bool) {
        let now = CACurrentMediaTime()
        if isPlaying && playing {
            let elapsed = max(now - anchorUptime, 0.001)
            let predicted = anchorPositionMs + elapsed * 1000 * clockRate
            let drift = Double(reportedPositionMs) - predicted
            if abs(drift) >= 750 {
                anchorPositionMs = Double(reportedPositionMs)
                clockRate = 1
            } else {
                // Follow the audio clock without snapping the highlight backwards for
                // ordinary report jitter. The rate estimate also follows playback-speed changes.
                let observedRate = (Double(reportedPositionMs) - anchorPositionMs) / (elapsed * 1000)
                if observedRate.isFinite && (0.5...2.5).contains(observedRate) {
                    clockRate = clockRate * 0.8 + observedRate * 0.2
                }
                anchorPositionMs = predicted + drift * 0.15
            }
        } else {
            anchorPositionMs = Double(reportedPositionMs)
            clockRate = 1
        }
        anchorUptime = now
        self.reportedPositionMs = reportedPositionMs
        isPlaying = playing
        syncDisplayLink()
    }

    private func currentPositionMs() -> Int64 {
        guard isPlaying else { return reportedPositionMs }
        let elapsed = max(CACurrentMediaTime() - anchorUptime, 0)
        return Int64((anchorPositionMs + elapsed * 1000 * clockRate).rounded())
    }

    private func syncDisplayLink() {
        if isPlaying && window != nil {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        guard isPlaying else { return }
        setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncDisplayLink()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(bounds.width - cachedWidth) > 0.5 {
            rebuildFrames(width: max(bounds.width, 1))
            setNeedsDisplay()
        }
    }

    func measure(width: CGFloat) -> CGSize {
        let key = "\(lyricText)|\(font)|\(tracking)|\(alignment.rawValue)|\(width)"
        if key == cachedMeasureKey { return cachedMeasuredSize }
        let framesetter = makeFramesetter(color: pendingColor)
        let constraint = CGSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            constraint,
            nil
        )
        let measured = CGSize(width: width, height: ceil(suggested.height + 2))
        cachedMeasureKey = key
        cachedMeasuredSize = measured
        return measured
    }

    private func makeFramesetter(color: UIColor) -> CTFramesetter {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .kern: tracking
        ]
        let attributed = NSAttributedString(string: lyricText, attributes: attributes)
        return CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
    }

    private func makeFrame(color: UIColor, width: CGFloat, height: CGFloat) -> CTFrame {
        let framesetter = makeFramesetter(color: color)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: height), transform: nil)
        return CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: 0),
            path,
            nil
        )
    }

    private func rebuildFrames(width: CGFloat) {
        cachedWidth = width
        let measured = measure(width: width)
        let height = max(measured.height, bounds.height, font.lineHeight)
        pendingFrame = makeFrame(color: pendingColor, width: width, height: height)
        completedFrame = makeFrame(color: completedColor, width: width, height: height)
        activeFrame = makeFrame(color: activeColor, width: width, height: height)

        // Cache each timed word's Core Text geometry. Display-link frames then only
        // update progress and clip paths; they do not reshape or remeasure the lyric.
        let lines = CTFrameGetLines(pendingFrame!) as! [CTLine]
        let origins = lineOrigins(for: pendingFrame!, count: lines.count)
        let string = lyricText as NSString
        var searchLocation = 0
        cachedWordBoxes = words.map { word in
            let needle = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty, searchLocation <= string.length else { return [] }
            let searchRange = NSRange(location: searchLocation, length: string.length - searchLocation)
            var range = string.range(of: needle, options: [], range: searchRange)
            if range.location == NSNotFound {
                range = string.range(of: word.text, options: [], range: searchRange)
            }
            guard range.location != NSNotFound else { return [] }
            searchLocation = NSMaxRange(range)
            return segmentBoxes(range: range, lines: lines, origins: origins)
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(),
              let pendingFrame,
              let completedFrame,
              let activeFrame else { return }

        // Core Text uses a bottom-left coordinate system; flip once for UIKit drawing.
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        CTFrameDraw(pendingFrame, context)

        // If Core Text cannot map even one non-empty timed word back to the
        // rendered string, the sweep has no reliable geometry to reveal.
        // Keep the active line readable instead of leaving the whole line in
        // its dim pending colour. Word timing can still be used on lines whose
        // word ranges were mapped successfully.
        let hasUnmappedTimedWord = words.enumerated().contains { index, word in
            !word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (!cachedWordBoxes.indices.contains(index) || cachedWordBoxes[index].isEmpty)
        }
        if hasUnmappedTimedWord {
            CTFrameDraw(activeFrame, context)
            context.restoreGState()
            return
        }

        let completedPath = CGMutablePath()
        let activePath = CGMutablePath()
        var featherStrips: [(rect: CGRect, rightToLeft: Bool)] = []
        let playbackPositionMs = currentPositionMs()

        for (wordIndex, word) in words.enumerated() {
            guard cachedWordBoxes.indices.contains(wordIndex) else { continue }
            let start = word.timeMs
            let end: Int64 = {
                if wordIndex + 1 < words.count, words[wordIndex + 1].timeMs > start {
                    return words[wordIndex + 1].timeMs
                }
                if let nextLineTimeMs, nextLineTimeMs > start { return nextLineTimeMs }
                return start + 650
            }()
            let progress = min(max(Double(playbackPositionMs - start) / Double(max(end - start, 1)), 0), 1)
            guard progress > 0 else { continue }

            let boxes = cachedWordBoxes[wordIndex]
            let totalWidth = boxes.reduce(CGFloat.zero) { $0 + $1.rect.width }
            guard totalWidth > 0 else { continue }
            var remaining = totalWidth * progress
            for box in boxes {
                let width = box.rect.width
                guard width > 0, remaining > 0 else { break }
                let revealed = min(width, remaining)
                if progress >= 1 {
                    completedPath.addRect(box.rect)
                } else {
                    let featherWidth = min(revealed, min(14, max(4, width * 0.3)))
                    let solidWidth = max(revealed - featherWidth, 0)
                    if solidWidth > 0 {
                        let solidRect = CGRect(
                            x: box.rightToLeft ? box.rect.maxX - solidWidth : box.rect.minX,
                            y: box.rect.minY,
                            width: solidWidth,
                            height: box.rect.height
                        )
                        activePath.addRect(solidRect)
                    }
                    let featherRect = CGRect(
                        x: box.rightToLeft ? box.rect.maxX - revealed : box.rect.minX + solidWidth,
                        y: box.rect.minY,
                        width: featherWidth,
                        height: box.rect.height
                    )
                    featherStrips.append((featherRect, box.rightToLeft))
                }
                remaining -= revealed
            }
            if progress >= 1 {
                // The entire word has completed; it remains brightly painted.
                for box in boxes { completedPath.addRect(box.rect) }
            }
        }

        if !completedPath.isEmpty {
            context.saveGState()
            context.addPath(completedPath)
            context.clip()
            CTFrameDraw(completedFrame, context)
            context.restoreGState()
        }
        if !activePath.isEmpty {
            context.saveGState()
            context.addPath(activePath)
            context.clip()
            CTFrameDraw(activeFrame, context)
            context.restoreGState()
        }
        // Feather only the moving edge. A short alpha ramp removes the hard
        // character-by-character boundary while keeping completed text crisp.
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [UIColor.white.cgColor, UIColor.clear.cgColor] as CFArray,
            locations: [0, 1]
        )
        if let gradient {
            for strip in featherStrips {
                let rect = strip.rect
                context.saveGState()
                context.clip(to: rect)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                CTFrameDraw(activeFrame, context)
                context.setBlendMode(.destinationIn)
                let start = CGPoint(x: strip.rightToLeft ? rect.maxX : rect.minX, y: rect.midY)
                let end = CGPoint(x: strip.rightToLeft ? rect.minX : rect.maxX, y: rect.midY)
                context.drawLinearGradient(gradient, start: start, end: end, options: [])
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    private func lineOrigins(for frame: CTFrame, count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        var origins = Array(repeating: CGPoint.zero, count: count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        return origins
    }

    private func segmentBoxes(
        range: NSRange,
        lines: [CTLine],
        origins: [CGPoint]
    ) -> [(rect: CGRect, rightToLeft: Bool)] {
        var result: [(CGRect, Bool)] = []
        let rangeEnd = NSMaxRange(range)
        for (index, line) in lines.enumerated() {
            let lineRange = CTLineGetStringRange(line)
            let lineStart = lineRange.location
            let lineEnd = lineStart + lineRange.length
            let lower = max(range.location, lineStart)
            let upper = min(rangeEnd, lineEnd)
            guard upper > lower, origins.indices.contains(index) else { continue }

            let first = CTLineGetOffsetForStringIndex(line, lower, nil)
            let last = CTLineGetOffsetForStringIndex(line, upper, nil)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let left = min(first, last)
            let right = max(first, last)
            let origin = origins[index]
            let height = max(ascent + descent, font.lineHeight)
            let top = origin.y - descent
            let rect = CGRect(x: left, y: top, width: min(right - left, lineWidth), height: height)
            result.append((rect, last < first))
        }
        return result
    }
}
