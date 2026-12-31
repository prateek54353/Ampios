import Foundation

enum EqualizerMode: String, CaseIterable, Codable { case parametric, smartGraphic }

enum SingMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case original
    case singAlong
    case vocalsOnly

    var displayName: String {
        switch self {
        case .original: "Original"
        case .singAlong: "Sing along"
        case .vocalsOnly: "Vocals only"
        }
    }

    var id: String { rawValue }
    var title: String { displayName }

    var level: Float {
        switch self {
        case .singAlong: -1
        case .original: 0
        case .vocalsOnly: 1
        }
    }

    init(level: Float) {
        if level <= -0.5 { self = .singAlong }
        else if level >= 0.5 { self = .vocalsOnly }
        else { self = .original }
    }
}

/// The equaliser's fixed layout (same as Android's CustomEqAudioProcessor).
enum Equalizer {
    static let bandCount = 8
    static let minBandCount = 4
    static let defaultQ: Float = 1.0
    static let minQ: Float = 0.5
    static let maxQ: Float = 5.0
    static let minFreqHz: Float = 20
    static let maxFreqHz: Float = 18_000
    static let minGainDb: Float = -15
    static let maxGainDb: Float = 15
    static let bandFrequencies: [Float] = [60, 150, 400, 1000, 2400, 6000, 12000, 16000]
    static let graphicFrequencies: [Float] = [60, 120, 250, 500, 1000, 2000, 4000, 8000]
    static let minToneDb: Float = -12
    static let maxToneDb: Float = 12
    static let bassShelfFrequency: Float = 110
    static let trebleShelfFrequency: Float = 8_000
    static let shelfQ: Float = 0.70710678
    static let preampHeadroomDb: Float = 0.5
    static let maxAutomaticPreampDb: Float = 24
    /// Above this share of the sample rate a band is skipped.
    static let maxBandToSampleRateRatio: Float = 0.45
}

struct BandConfig: Equatable, Codable {
    var frequencyHz: Float
    var gainDb: Float
    var q: Float = Equalizer.defaultQ
    var filterType: FilterType = .peaking
}

struct EqPreset: Equatable, Codable, Identifiable {
    let id: String
    var name: String
    var bandGains: [Float]
    var bandFrequencies: [Float] = Equalizer.bandFrequencies
    var bandQs: [Float] = Array(repeating: Equalizer.defaultQ, count: Equalizer.bandCount)
    var filterTypes: [FilterType] = Array(repeating: .peaking, count: Equalizer.bandCount)
    var isCustom = false
    var mode: EqualizerMode? = nil
    var bassDb: Float? = nil
    var trebleDb: Float? = nil

    static let flat = EqPreset(id: "preset_flat", name: "Flat", bandGains: [0, 0, 0, 0, 0, 0, 0, 0])
    static let bassBooster = EqPreset(id: "preset_bass_booster", name: "Bass Booster", bandGains: [4, 3, 2, 1, 0, 0, 0, 0])
    static let trebleBooster = EqPreset(id: "preset_treble_booster", name: "Treble Booster", bandGains: [0, 0, 0, 0, 1, 2, 3, 4])
    static let rock = EqPreset(id: "preset_rock", name: "Rock", bandGains: [3, 2, -1, -2, 0, 2, 3, 2])
    static let pop = EqPreset(id: "preset_pop", name: "Pop", bandGains: [-1, 1, 2, 3, 3, 2, 1, -1])
    static let jazz = EqPreset(id: "preset_jazz", name: "Jazz", bandGains: [2, 1, 0, 2, -1, 0, 2, 2])
    static let vocal = EqPreset(id: "preset_vocal", name: "Vocal", bandGains: [-2, 0, 2, 4, 3, 1, 0, -1])
    static let acoustic = EqPreset(id: "preset_acoustic", name: "Acoustic", bandGains: [2, 1, 0, 1, 2, 2, 1, 0])

    static let defaults = [flat, bassBooster, trebleBooster, rock, pop, jazz, vocal, acoustic]
}

struct SoundSettings: Equatable, Codable {
    var isEqEnabled = true
    var bands: [BandConfig] = SoundSettings.defaultBands()
    var activeBandCount = Equalizer.bandCount
    var selectedBandIndex = 0
    var activePresetId = EqPreset.flat.id
    var customPresets: [EqPreset] = []
    var mode: EqualizerMode = .parametric
    var graphicGains: [Float] = Array(repeating: 0, count: Equalizer.bandCount)
    var bassDb: Float = 0
    var trebleDb: Float = 0
    var stage = StageSettings()
    /// Continuous Apple Music-style Sing mix: -1 is instrumental, 0 is original, +1 is vocals only.
    var singLevel: Float = 0

    var singMode: SingMode {
        get { SingMode(level: singLevel) }
        set { singLevel = newValue.level }
    }

    private enum CodingKeys: String, CodingKey {
        case isEqEnabled, bands, activeBandCount, selectedBandIndex, activePresetId, customPresets
        case mode, graphicGains, bassDb, trebleDb, stage, singMode, singLevel
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEqEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEqEnabled) ?? true
        bands = try c.decodeIfPresent([BandConfig].self, forKey: .bands) ?? Self.defaultBands()
        activeBandCount = try c.decodeIfPresent(Int.self, forKey: .activeBandCount) ?? Equalizer.bandCount
        selectedBandIndex = try c.decodeIfPresent(Int.self, forKey: .selectedBandIndex) ?? 0
        activePresetId = try c.decodeIfPresent(String.self, forKey: .activePresetId) ?? EqPreset.flat.id
        customPresets = try c.decodeIfPresent([EqPreset].self, forKey: .customPresets) ?? []
        mode = (try? c.decodeIfPresent(EqualizerMode.self, forKey: .mode)) ?? .parametric
        graphicGains = try c.decodeIfPresent([Float].self, forKey: .graphicGains) ?? Array(repeating: 0, count: Equalizer.bandCount)
        bassDb = try c.decodeIfPresent(Float.self, forKey: .bassDb) ?? 0
        trebleDb = try c.decodeIfPresent(Float.self, forKey: .trebleDb) ?? 0
        stage = (try? c.decodeIfPresent(StageSettings.self, forKey: .stage)) ?? StageSettings()
        if let level = try? c.decode(Float.self, forKey: .singLevel) {
            singLevel = level
        } else if let mode = try? c.decode(SingMode.self, forKey: .singMode) {
            singLevel = mode.level
        } else {
            singLevel = 0
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isEqEnabled, forKey: .isEqEnabled)
        try c.encode(bands, forKey: .bands)
        try c.encode(activeBandCount, forKey: .activeBandCount)
        try c.encode(selectedBandIndex, forKey: .selectedBandIndex)
        try c.encode(activePresetId, forKey: .activePresetId)
        try c.encode(customPresets, forKey: .customPresets)
        try c.encode(mode, forKey: .mode)
        try c.encode(graphicGains, forKey: .graphicGains)
        try c.encode(bassDb, forKey: .bassDb)
        try c.encode(trebleDb, forKey: .trebleDb)
        try c.encode(stage, forKey: .stage)
        try c.encode(singLevel, forKey: .singLevel)
    }

    var allPresets: [EqPreset] { EqPreset.defaults + customPresets }

    static func defaultBands() -> [BandConfig] {
        Equalizer.bandFrequencies.map { BandConfig(frequencyHz: $0, gainDb: 0) }
    }

    /// Anything a stored file could hold that the app could not have produced is repaired
    /// (Android's PersistedSoundSettings.toSoundSettings).
    func repaired() -> SoundSettings {
        let count = Equalizer.bandCount
        let customs = customPresets
            .filter { $0.bandGains.count == count && !$0.id.isBlank }
            .map { preset -> EqPreset in
                var p = preset
                if p.bandFrequencies.count != count { p.bandFrequencies = Equalizer.bandFrequencies }
                if p.bandQs.count != count { p.bandQs = Array(repeating: Equalizer.defaultQ, count: count) }
                if p.filterTypes.count != count { p.filterTypes = Array(repeating: .peaking, count: count) }
                p.isCustom = true
                return p
            }
        var out = self
        out.bands = bands.count == count ? bands : SoundSettings.defaultBands()
        out.customPresets = customs
        out.graphicGains = graphicGains.count == count ? graphicGains.map { $0.clamped(Equalizer.minGainDb, Equalizer.maxGainDb) } : Array(repeating: 0, count: count)
        out.bassDb = bassDb.clamped(Equalizer.minToneDb, Equalizer.maxToneDb)
        out.trebleDb = trebleDb.clamped(Equalizer.minToneDb, Equalizer.maxToneDb)
        out.singLevel = singLevel.clamped(-1, 1)
        out.stage = stage.repaired()
        out.activeBandCount = activeBandCount.clamped(Equalizer.minBandCount, count)
        out.selectedBandIndex = selectedBandIndex.clamped(0, out.activeBandCount - 1)
        let known = Set((EqPreset.defaults + customs).map(\.id))
        if !known.contains(activePresetId) { out.activePresetId = EqPreset.flat.id }
        return out
    }
}
