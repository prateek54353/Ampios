import Foundation

/// Room and spatial presentation presets for the Stage processor.
///
/// The values intentionally describe the presentation rather than a particular
/// audio unit. This keeps the settings portable between the real-time kernel,
/// a future stem renderer, and persisted app settings.
enum StagePreset: String, Codable, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case studio
    case club
    case concertHall
    case arena
    case stadium
    case openAir
    case onStage

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .studio: return "Studio"
        case .club: return "Club"
        case .concertHall: return "Concert hall"
        case .arena: return "Arena"
        case .stadium: return "Stadium"
        case .openAir: return "Open air"
        case .onStage: return "On stage"
        }
    }

    /// Factory values used when a preset is selected or settings are repaired.
    var parameters: StageParameters {
        switch self {
        case .studio:
            return StageParameters(dryGain: 1.0, wetGain: 0.0, roomSize: 0.08, damping: 0.80, width: 1.0, preDelay: 0.0, diffusion: 0.10)
        case .club:
            return StageParameters(dryGain: 0.92, wetGain: 0.22, roomSize: 0.34, damping: 0.58, width: 1.10, preDelay: 0.012, diffusion: 0.46)
        case .concertHall:
            return StageParameters(dryGain: 0.86, wetGain: 0.34, roomSize: 0.68, damping: 0.42, width: 1.18, preDelay: 0.028, diffusion: 0.70)
        case .arena:
            return StageParameters(dryGain: 0.84, wetGain: 0.38, roomSize: 0.82, damping: 0.34, width: 1.30, preDelay: 0.040, diffusion: 0.78)
        case .stadium:
            return StageParameters(dryGain: 0.80, wetGain: 0.43, roomSize: 1.0, damping: 0.28, width: 1.42, preDelay: 0.055, diffusion: 0.86)
        case .openAir:
            return StageParameters(dryGain: 0.94, wetGain: 0.16, roomSize: 0.48, damping: 0.52, width: 1.26, preDelay: 0.020, diffusion: 0.58)
        case .onStage:
            return StageParameters(dryGain: 0.90, wetGain: 0.27, roomSize: 0.42, damping: 0.48, width: 1.55, preDelay: 0.016, diffusion: 0.62)
        }
    }
}

/// Bounded parameters consumed by the Stage DSP.
struct StageParameters: Codable, Equatable, Hashable, Sendable {
    var dryGain: Float
    var wetGain: Float
    var roomSize: Float
    var damping: Float
    var width: Float
    var preDelay: Float
    var diffusion: Float

    init(
        dryGain: Float = 1.0,
        wetGain: Float = 0.0,
        roomSize: Float = 0.08,
        damping: Float = 0.80,
        width: Float = 1.0,
        preDelay: Float = 0.0,
        diffusion: Float = 0.10
    ) {
        self.dryGain = dryGain
        self.wetGain = wetGain
        self.roomSize = roomSize
        self.damping = damping
        self.width = width
        self.preDelay = preDelay
        self.diffusion = diffusion
    }

    private enum CodingKeys: String, CodingKey {
        case dryGain
        case wetGain
        case roomSize
        case damping
        case width
        case preDelay
        case diffusion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            dryGain: try container.decodeIfPresent(Float.self, forKey: .dryGain) ?? 1.0,
            wetGain: try container.decodeIfPresent(Float.self, forKey: .wetGain) ?? 0.0,
            roomSize: try container.decodeIfPresent(Float.self, forKey: .roomSize) ?? 0.08,
            damping: try container.decodeIfPresent(Float.self, forKey: .damping) ?? 0.80,
            width: try container.decodeIfPresent(Float.self, forKey: .width) ?? 1.0,
            preDelay: try container.decodeIfPresent(Float.self, forKey: .preDelay) ?? 0.0,
            diffusion: try container.decodeIfPresent(Float.self, forKey: .diffusion) ?? 0.10
        )
    }

    /// Returns a safe copy without mutating the caller's value.
    func repaired() -> StageParameters {
        StageParameters(
            dryGain: stageClamped(dryGain, lower: 0.0, upper: 1.25, fallback: 1.0),
            wetGain: stageClamped(wetGain, lower: 0.0, upper: 0.85, fallback: 0.0),
            roomSize: stageClamped(roomSize, lower: 0.0, upper: 1.0, fallback: 0.08),
            damping: stageClamped(damping, lower: 0.0, upper: 1.0, fallback: 0.80),
            width: stageClamped(width, lower: 0.0, upper: 2.0, fallback: 1.0),
            preDelay: stageClamped(preDelay, lower: 0.0, upper: 0.12, fallback: 0.0),
            diffusion: stageClamped(diffusion, lower: 0.0, upper: 1.0, fallback: 0.10)
        )
    }
}

/// Persisted Stage state. The explicit decoder keeps older sound settings
/// files valid when the Stage feature is introduced.
struct StageSettings: Codable, Equatable, Hashable, Sendable {
    var enabled: Bool
    var preset: StagePreset
    var parameters: StageParameters

    init(enabled: Bool = false, preset: StagePreset = .studio, parameters: StageParameters? = nil) {
        self.enabled = enabled
        self.preset = preset
        self.parameters = (parameters ?? preset.parameters).repaired()
    }

    /// Selects a preset and resets its parameters to the preset's defaults.
    mutating func select(_ preset: StagePreset) {
        self.preset = preset
        self.parameters = preset.parameters
    }

    /// Repairs a whole settings value without changing the selected preset.
    func repaired() -> StageSettings {
        StageSettings(enabled: enabled, preset: preset, parameters: parameters.repaired())
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case preset
        case parameters
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawPreset = (try? container.decode(String.self, forKey: .preset)) ?? ""
        let preset = StagePreset(rawValue: rawPreset) ?? .studio
        let parameters = try container.decodeIfPresent(StageParameters.self, forKey: .parameters)
        self.init(
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            preset: preset,
            parameters: parameters
        )
    }
}

/// Pure repair helper for callers that receive settings from persistence or UI.
func repairStageSettings(_ settings: StageSettings) -> StageSettings {
    settings.repaired()
}

private func stageClamped(_ value: Float, lower: Float, upper: Float, fallback: Float) -> Float {
    guard value.isFinite else { return fallback }
    return min(max(value, lower), upper)
}
