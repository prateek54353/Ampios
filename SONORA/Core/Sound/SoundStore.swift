import Foundation
import Observation

/// The equaliser settings (Android's SoundRepositoryImpl): every change reaches the audio path at
/// once, and is saved when it settles (a slider drag is written once, with its final value).
@MainActor
@Observable
final class SoundStore {
    private(set) var settings: SoundSettings
    /// Lets playback prepare a cached Core ML render when Sing/Stage changes.
    var onAudioModelSettingsChanged: (() -> Void)?
    @ObservationIgnored private let kernel: EqKernel
    @ObservationIgnored private let stageKernel: StageKernel
    @ObservationIgnored private let singKernel: SingKernel
    @ObservationIgnored private let store = JSONStore<SoundSettings>(name: "sound.json")

    init(kernel: EqKernel, stageKernel: StageKernel = StageKernel(), singKernel: SingKernel = SingKernel()) {
        self.kernel = kernel
        self.stageKernel = stageKernel
        self.singKernel = singKernel
        settings = store.load()?.repaired() ?? SoundSettings()
        applyRuntimeSettings()
    }

    var runtimeState: EqRuntimeState { kernel.runtimeState(settings: settings) }

    func setEqEnabled(_ enabled: Bool) { change { $0.isEqEnabled = enabled } }

    func setStageEnabled(_ enabled: Bool) { change { $0.stage.enabled = enabled } }

    func setStagePreset(_ preset: StagePreset) {
        change { $0.stage.select(preset) }
    }

    func setSingMode(_ mode: SingMode) { change { $0.singMode = mode } }

    func setSingModel(_ model: StemModelKind) { change { $0.singModel = model } }

    func setStageModel(_ model: StemModelKind) { change { $0.stageModel = model } }

    func setSingHeatWarning(_ enabled: Bool) { change { $0.singHeatWarningEnabled = enabled } }

    func setSingBatteryWarning(_ enabled: Bool) { change { $0.singBatteryWarningEnabled = enabled } }

    func setMode(_ mode: EqualizerMode) { change { $0.mode = mode } }

    func setGraphicBandGain(_ index: Int, _ gainDb: Float) {
        guard settings.graphicGains.indices.contains(index) else { return }
        change { $0.graphicGains[index] = gainDb.clamped(Equalizer.minGainDb, Equalizer.maxGainDb); $0.activePresetId = "" }
    }

    func setBassGain(_ gainDb: Float) {
        change { $0.bassDb = gainDb.clamped(Equalizer.minToneDb, Equalizer.maxToneDb); $0.activePresetId = "" }
    }

    func setTrebleGain(_ gainDb: Float) {
        change { $0.trebleDb = gainDb.clamped(Equalizer.minToneDb, Equalizer.maxToneDb); $0.activePresetId = "" }
    }

    var automaticPreampDb: Float { EqKernel.automaticPreampDb(settings) }

    func setBandGain(_ index: Int, _ gainDb: Float) {
        guard settings.bands.indices.contains(index) else { return }
        change {
            $0.bands[index].gainDb = gainDb.clamped(Equalizer.minGainDb, Equalizer.maxGainDb)
            $0.activePresetId = ""
        }
    }

    func setBandFrequency(_ index: Int, _ hz: Float) {
        guard settings.bands.indices.contains(index) else { return }
        setBandFrequencyAndGain(index, hz, settings.bands[index].gainDb)
    }

    func setBandQ(_ index: Int, _ q: Float) {
        guard settings.bands.indices.contains(index) else { return }
        change {
            $0.bands[index].q = q.clamped(Equalizer.minQ, Equalizer.maxQ)
            $0.activePresetId = ""
        }
    }

    func setFilterType(_ index: Int, _ type: FilterType) {
        guard settings.bands.indices.contains(index) else { return }
        change {
            $0.bands[index].filterType = type
            $0.activePresetId = ""
        }
    }

    func setActiveBandCount(_ count: Int) {
        let safe = count.clamped(Equalizer.minBandCount, Equalizer.bandCount)
        change {
            $0.activeBandCount = safe
            $0.selectedBandIndex = $0.selectedBandIndex.clamped(0, safe - 1)
            for i in 1..<(safe - 1) where $0.bands.indices.contains(i) && $0.bands[i].filterType != .peaking {
                $0.bands[i].filterType = .peaking
            }
        }
    }

    /// Selecting a band is not a sound change: nothing is saved.
    func setSelectedBandIndex(_ index: Int) {
        settings.selectedBandIndex = index.clamped(0, settings.activeBandCount - 1)
    }

    /// Moves a band, pushing its neighbours along so the bands stay in order (5 % apart at least).
    func setBandFrequencyAndGain(_ index: Int, _ hz: Float, _ gainDb: Float) {
        guard settings.bands.indices.contains(index) else { return }
        change { settings in
            var bands = settings.bands
            bands[index].frequencyHz = hz.clamped(Equalizer.minFreqHz, Equalizer.maxFreqHz)
            bands[index].gainDb = gainDb.clamped(Equalizer.minGainDb, Equalizer.maxGainDb)
            let minRatio: Float = 1.05
            var i = index + 1
            while i < settings.activeBandCount {
                let minAllowed = min(bands[i - 1].frequencyHz * minRatio, Equalizer.maxFreqHz)
                if bands[i].frequencyHz < minAllowed { bands[i].frequencyHz = minAllowed }
                i += 1
            }
            i = index - 1
            while i >= 0 {
                let maxAllowed = max(bands[i + 1].frequencyHz / minRatio, Equalizer.minFreqHz)
                if bands[i].frequencyHz > maxAllowed { bands[i].frequencyHz = maxAllowed }
                i -= 1
            }
            settings.bands = bands
            settings.activePresetId = ""
        }
    }

    func applyPreset(_ id: String) {
        guard let preset = settings.allPresets.first(where: { $0.id == id }) else { return }
        change { settings in
            settings.activePresetId = id
            settings.mode = preset.mode ?? .parametric
            settings.activeBandCount = Equalizer.bandCount
            settings.selectedBandIndex = settings.selectedBandIndex.clamped(0, Equalizer.bandCount - 1)
            settings.graphicGains = preset.bandGains.map { $0.clamped(Equalizer.minGainDb, Equalizer.maxGainDb) }
            settings.bassDb = preset.bassDb ?? 0
            settings.trebleDb = preset.trebleDb ?? 0
            settings.bands = (0..<Equalizer.bandCount).map { i in
                BandConfig(
                    frequencyHz: preset.bandFrequencies.indices.contains(i) ? preset.bandFrequencies[i] : Equalizer.bandFrequencies[i],
                    gainDb: preset.bandGains.indices.contains(i) ? preset.bandGains[i] : 0,
                    q: preset.bandQs.indices.contains(i) ? preset.bandQs[i] : Equalizer.defaultQ,
                    filterType: preset.filterTypes.indices.contains(i) ? preset.filterTypes[i] : .peaking
                )
            }
        }
    }

    func resetToFlat() {
        change {
            $0.mode = .parametric
            $0.graphicGains = Array(repeating: 0, count: Equalizer.bandCount)
            $0.bassDb = 0
            $0.trebleDb = 0
            $0.bands = SoundSettings.defaultBands()
            $0.activeBandCount = Equalizer.bandCount
            $0.selectedBandIndex = 0
            $0.activePresetId = EqPreset.flat.id
        }
    }

    func saveCustomPreset(_ name: String) {
        let trimmed = name.trimmed
        if trimmed.isEmpty { return }
        let preset = EqPreset(
            id: "custom_\(UUID().uuidString.lowercased())",
            name: trimmed,
            bandGains: settings.mode == .smartGraphic ? settings.graphicGains : settings.bands.map(\.gainDb),
            bandFrequencies: settings.mode == .smartGraphic ? Equalizer.graphicFrequencies : settings.bands.map(\.frequencyHz),
            bandQs: settings.mode == .smartGraphic ? Array(repeating: Equalizer.defaultQ, count: Equalizer.bandCount) : settings.bands.map(\.q),
            filterTypes: settings.mode == .smartGraphic ? Array(repeating: .peaking, count: Equalizer.bandCount) : settings.bands.map(\.filterType),
            isCustom: true,
            mode: settings.mode,
            bassDb: settings.bassDb,
            trebleDb: settings.trebleDb
        )
        change {
            $0.customPresets.append(preset)
            $0.activePresetId = preset.id
        }
    }

    /// Imports a portable preset pack without replacing the current EQ or existing presets.
    @discardableResult
    func importCustomPresets(_ incoming: [EqPreset]) -> Int {
        let valid = incoming.prefix(100).compactMap { preset -> EqPreset? in
            let count = Equalizer.bandCount
            guard !preset.name.trimmed.isEmpty, preset.bandGains.count == count,
                  preset.bandFrequencies.count == count, preset.bandQs.count == count,
                  preset.filterTypes.count == count,
                  preset.bandGains.allSatisfy(\.isFinite), preset.bandFrequencies.allSatisfy(\.isFinite),
                  preset.bandQs.allSatisfy(\.isFinite), preset.bassDb.map(\.isFinite) ?? true,
                  preset.trebleDb.map(\.isFinite) ?? true else { return nil }
            let frequencies = preset.bandFrequencies.map { $0.clamped(Equalizer.minFreqHz, Equalizer.maxFreqHz) }
            guard zip(frequencies, frequencies.dropFirst()).allSatisfy({ pair in pair.0 < pair.1 }) else { return nil }
            return EqPreset(
                id: "custom_\(UUID().uuidString.lowercased())",
                name: String(preset.name.trimmed.prefix(64)),
                bandGains: preset.bandGains.map { $0.clamped(Equalizer.minGainDb, Equalizer.maxGainDb) },
                bandFrequencies: frequencies,
                bandQs: preset.bandQs.map { $0.clamped(Equalizer.minQ, Equalizer.maxQ) },
                filterTypes: preset.filterTypes,
                isCustom: true,
                mode: preset.mode,
                bassDb: preset.bassDb.map { $0.clamped(Equalizer.minToneDb, Equalizer.maxToneDb) },
                trebleDb: preset.trebleDb.map { $0.clamped(Equalizer.minToneDb, Equalizer.maxToneDb) }
            )
        }
        guard !valid.isEmpty else { return 0 }
        change { $0.customPresets.append(contentsOf: valid) }
        return valid.count
    }

    func deleteCustomPreset(_ id: String) {
        guard settings.customPresets.contains(where: { $0.id == id }) else { return }
        let wasActive = settings.activePresetId == id
        change {
            $0.customPresets.removeAll { $0.id == id }
            if wasActive { $0.activePresetId = EqPreset.flat.id }
        }
        if wasActive { applyPreset(EqPreset.flat.id) }
    }

    /// Saves at once (the app is going to the background).
    func persistNow() { store.saveNow(settings) }

    private func change(_ edit: (inout SoundSettings) -> Void) {
        edit(&settings)
        applyRuntimeSettings()
        store.save(settings)
        onAudioModelSettingsChanged?()
    }

    private func applyRuntimeSettings() {
        kernel.apply(settings)
        stageKernel.apply(settings.stage)
        singKernel.apply(SingKernel.Mode(rawValue: settings.singMode.rawValue) ?? .original)
    }
}
