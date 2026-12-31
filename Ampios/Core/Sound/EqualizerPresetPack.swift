import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Versioned SONORA EQ preset exchange file. Only user-created presets are exported.
struct EqualizerPresetPack: Codable {
    static let format = "sonora-eq-presets"
    static let currentVersion = 1

    let formatName: String
    let version: Int
    let presets: [EqPreset]

    init(presets: [EqPreset]) {
        formatName = Self.format
        version = Self.currentVersion
        self.presets = presets
    }

    func validatedPresets() throws -> [EqPreset] {
        guard formatName == Self.format, version == Self.currentVersion else {
            throw PresetPackError.unsupportedFormat
        }
        guard !presets.isEmpty, presets.count <= 100 else { throw PresetPackError.invalidCount }
        return presets
    }
}

enum PresetPackError: LocalizedError {
    case unsupportedFormat, invalidCount

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "This preset file was made by an unsupported format version."
        case .invalidCount: "The preset file must contain between 1 and 100 presets."
        }
    }
}

struct EqualizerPresetPackDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var pack: EqualizerPresetPack

    init(pack: EqualizerPresetPack) { self.pack = pack }

    init(configuration: ReadConfiguration) throws {
        pack = try JSONDecoder().decode(EqualizerPresetPack.self, from: configuration.file.regularFileContents ?? Data())
        _ = try pack.validatedPresets()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(pack))
    }
}

/// Poweramp's exported preset files are JSON arrays with per-band `type`, `frequency`, `q`, and
/// `gain` fields. Unsupported per-channel routing is intentionally collapsed to the same curve
/// for both channels because SONORA's EQ does not expose left/right-specific filters.
enum PowerampPresetImporter {
    private struct Preset: Decodable {
        let name: String
        let parametric: Bool?
        let bands: [Band]
    }

    private struct Band: Decodable {
        let type: Int
        let channels: Int?
        let frequency: Double
        let q: Double
        let gain: Double
    }

    static func decode(_ data: Data) throws -> [EqPreset] {
        let presets = try JSONDecoder().decode([Preset].self, from: data)
        guard !presets.isEmpty, presets.count <= 100 else { throw PresetPackError.invalidCount }
        return presets.compactMap(convert)
    }

    private static func convert(_ preset: Preset) -> EqPreset? {
        let decoded = preset.bands.compactMap { band -> (frequency: Float, gain: Float, q: Float, type: FilterType)? in
            guard band.frequency.isFinite, band.gain.isFinite, band.q.isFinite,
                  band.frequency >= 20, band.frequency <= 18_000,
                  band.gain >= -15, band.gain <= 15 else { return nil }
            let filter: FilterType
            switch band.type {
            case 0, 4: filter = .lowShelf
            case 1, 5: filter = .highShelf
            default: filter = .peaking
            }
            return (Float(band.frequency), Float(band.gain), band.q > 0 ? Float(band.q).clamped(Equalizer.minQ, Equalizer.maxQ) : Equalizer.defaultQ, filter)
        }.sorted { $0.frequency < $1.frequency }
        // A few Poweramp exports can contain coincident filters. Keep the strongest at a
        // frequency so SONORA's ordered-band invariant and graphic interpolation stay stable.
        var source: [(frequency: Float, gain: Float, q: Float, type: FilterType)] = []
        for band in decoded {
            if let last = source.indices.last, abs(source[last].frequency - band.frequency) < 0.1 {
                if abs(band.gain) > abs(source[last].gain) { source[last] = band }
            } else {
                source.append(band)
            }
        }
        guard !source.isEmpty else { return nil }

        if preset.parametric == false {
            let gains = Equalizer.graphicFrequencies.map { frequency -> Float in
                interpolate(frequency, from: source)
            }
            return EqPreset(id: "poweramp_\(UUID().uuidString.lowercased())", name: preset.name,
                            bandGains: gains, bandFrequencies: Equalizer.graphicFrequencies,
                            bandQs: Array(repeating: Equalizer.defaultQ, count: Equalizer.bandCount),
                            filterTypes: Array(repeating: .peaking, count: Equalizer.bandCount), isCustom: true, mode: .smartGraphic)
        }

        let selected = Array(source.sorted { abs($0.gain) > abs($1.gain) }.prefix(Equalizer.bandCount))
        var bands = selected
        for frequency in Equalizer.bandFrequencies where bands.count < Equalizer.bandCount {
            if bands.allSatisfy({ abs(log2($0.frequency / frequency)) > 0.08 }) {
                bands.append((frequency, 0, Equalizer.defaultQ, .peaking))
            }
        }
        bands.sort { $0.frequency < $1.frequency }
        guard bands.count == Equalizer.bandCount else { return nil }
        return EqPreset(id: "poweramp_\(UUID().uuidString.lowercased())", name: preset.name,
                        bandGains: bands.map(\.gain), bandFrequencies: bands.map(\.frequency),
                        bandQs: bands.map(\.q), filterTypes: bands.map(\.type), isCustom: true, mode: .parametric)
    }

    private static func interpolate(_ target: Float, from bands: [(frequency: Float, gain: Float, q: Float, type: FilterType)]) -> Float {
        guard let first = bands.first, let last = bands.last else { return 0 }
        if target <= first.frequency { return first.gain.clamped(Equalizer.minGainDb, Equalizer.maxGainDb) }
        if target >= last.frequency { return last.gain.clamped(Equalizer.minGainDb, Equalizer.maxGainDb) }
        guard let upper = bands.firstIndex(where: { $0.frequency >= target }), upper > 0 else { return 0 }
        let lowerBand = bands[upper - 1], upperBand = bands[upper]
        let position = (log(Double(target)) - log(Double(lowerBand.frequency))) /
            (log(Double(upperBand.frequency)) - log(Double(lowerBand.frequency)))
        let gain = Double(lowerBand.gain) + Double(upperBand.gain - lowerBand.gain) * position
        return Float(gain).clamped(Equalizer.minGainDb, Equalizer.maxGainDb)
    }
}
