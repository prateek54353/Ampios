import XCTest

final class StageSettingsTests: XCTestCase {
    func testPresetSelectionUsesSafeDefaults() {
        var settings = StageSettings()
        settings.select(.stadium)

        XCTAssertEqual(settings.preset, .stadium)
        XCTAssertGreaterThan(settings.parameters.wetGain, 0)
        XCTAssertGreaterThan(settings.parameters.width, 1)
    }

    func testRepairClampsInvalidValues() {
        let repaired = StageSettings(
            enabled: true,
            preset: .club,
            parameters: StageParameters(
                dryGain: .infinity,
                wetGain: -1,
                roomSize: 4,
                damping: .nan,
                width: -2,
                preDelay: 1,
                diffusion: 2
            )
        ).repaired()

        XCTAssertEqual(repaired.parameters.dryGain, 1)
        XCTAssertEqual(repaired.parameters.wetGain, 0)
        XCTAssertEqual(repaired.parameters.roomSize, 1)
        XCTAssertEqual(repaired.parameters.damping, 0.8)
        XCTAssertEqual(repaired.parameters.width, 0)
        XCTAssertEqual(repaired.parameters.preDelay, 0.12)
        XCTAssertEqual(repaired.parameters.diffusion, 1)
    }

    func testLegacySoundSettingsDecodeWithoutStageOrSing() throws {
        let data = Data("{\"isEqEnabled\":true}".utf8)
        let settings = try JSONDecoder().decode(SoundSettings.self, from: data)

        XCTAssertEqual(settings.stage, StageSettings())
        XCTAssertEqual(settings.singMode, .original)
    }
}
