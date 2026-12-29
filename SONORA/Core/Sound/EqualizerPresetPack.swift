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
