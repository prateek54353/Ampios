import Foundation

/// The app's long-lived objects (Android's Hilt singletons).
@MainActor
final class AppServices {
    private(set) static var shared = AppServices()
    let databaseOpenError: String?

    static func retryDatabase() throws -> AppServices {
        let database = try LibraryDatabase.open()
        let recovered = AppServices(database: database)
        shared = recovered
        return recovered
    }

    let database: LibraryDatabase
    let library: LibraryStore
    let transitions: TransitionSettingsStore
    let player: PlayerController
    let mixes: MixStore
    let actions: LibraryActions
    let search: SearchStore
    let router: AppRouter
    let settings: AppSettings
    let sound: SoundStore
    let stemModels: StemModelManager
    let lyrics: LyricsStore
    let transfer: WifiTransferStore
    let fixTags: FixTagsStore
    let artwork: ArtworkFetcherStore
    let waveforms: WaveformStore
    let animatedArtwork: AnimatedArtworkStore
    let lastFM: LastFMScrobbler

    private init(database suppliedDatabase: LibraryDatabase? = nil) {
        do {
            database = try suppliedDatabase ?? LibraryDatabase.open()
            databaseOpenError = nil
        } catch {
            // A placeholder satisfies service dependencies, but the app shows a blocking recovery
            // screen and intents refuse commands. It is never offered as a usable library.
            database = try! LibraryDatabase.inMemory()
            databaseOpenError = error.localizedDescription
            LifecycleLog.record("library open failed: \(error)")
        }
        settings = AppSettings()
        library = LibraryStore(database: database, excludeVideoFiles: settings.excludeVideoFiles)
        transitions = TransitionSettingsStore()
        animatedArtwork = AnimatedArtworkStore()
        lastFM = LastFMScrobbler()
        stemModels = StemModelManager()
        player = PlayerController(database: database, transitions: transitions, settings: settings,
                                  animatedArtworkStore: animatedArtwork, lastFM: lastFM,
                                  stemModels: stemModels)
        let libraryRef = library
        player.continuousContinuation = { current, existingIds, shuffled in
            ContinuousPlayback.remaining(after: current, in: libraryRef.songs, facts: libraryRef.browseFacts,
                                         excluding: existingIds, shuffled: shuffled)
        }
        mixes = MixStore(database: database)
        actions = LibraryActions(database: database, player: player, mixes: mixes)
        search = SearchStore(library: library)
        sound = SoundStore(kernel: player.engine.eqKernel, stageKernel: player.engine.stageKernel, singKernel: player.engine.singKernel)
        player.setStemModelConfiguration(StemProcessingConfiguration(singMode: sound.settings.singMode,
                                                                       stage: sound.settings.stage,
                                                                       singModel: sound.settings.singModel,
                                                                       stageModel: sound.settings.stageModel))
        sound.onAudioModelSettingsChanged = { [weak player, weak sound] in
            guard let sound else { return }
            player?.setStemModelConfiguration(StemProcessingConfiguration(singMode: sound.settings.singMode,
                                                                           stage: sound.settings.stage,
                                                                           singModel: sound.settings.singModel,
                                                                           stageModel: sound.settings.stageModel))
        }
        stemModels.onModelAvailabilityChanged = { [weak player, weak sound] in
            guard let player, let sound else { return }
            player.setStemModelConfiguration(StemProcessingConfiguration(singMode: sound.settings.singMode,
                                                                          stage: sound.settings.stage,
                                                                          singModel: sound.settings.singModel,
                                                                          stageModel: sound.settings.stageModel))
        }
        lyrics = LyricsStore(database: database,
                             repository: OnlineLyricsRepository(providers: [LrclibProvider(), NetEaseLyricsProvider(), LyricsOvhProvider()],
                                 cache: FileOnlineLyricsCache(folder: LibraryPaths.cachesFolder.appending(path: "online-lyrics")),
                                 downloads: FileOnlineLyricsCache(folder: LibraryPaths.supportFolder.appending(path: "lyrics-downloads")),
                                 legacy: FileOnlineLyricsCache()))
        router = AppRouter()
        transfer = WifiTransferStore(library: library)
        fixTags = FixTagsStore(library: library)
        artwork = ArtworkFetcherStore(library: library, service: fixTags.service)
        waveforms = WaveformStore(database: database)
        artwork.startAutomaticMatching()
    }
}
