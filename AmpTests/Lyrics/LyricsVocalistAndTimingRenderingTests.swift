import XCTest
@testable import Amp

final class LyricsVocalistAndTimingRenderingTests: XCTestCase {
    func testVocalistPrefixesAreParsedAsLanesAndRemovedFromDisplayedText() {
        guard case .synced(let lines)? = LyricsParser.parse("""
        [00:10.00]v1: First vocalist
        [00:10.00]v2: Second vocalist
        """) else { return XCTFail("Expected synchronized lyrics") }

        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.map(\\.vocalist), [1, 2])
        XCTAssertEqual(lines.map(\\.text), ["First vocalist", "Second vocalist"])
        XCTAssertEqual(lines.map(\\.timeMs), [10_000, 10_000])
    }

    func testVocalistPrefixDoesNotBreakEnhancedWordTimestamps() {
        guard case .synced(let lines)? = LyricsParser.parse(
            "[00:10.00]v2: <00:10.00>Hello <00:10.50>there"
        ) else { return XCTFail("Expected enhanced synchronized lyrics") }

        XCTAssertEqual(lines.first?.vocalist, 2)
        XCTAssertEqual(lines.first?.text, "Hello there")
        XCTAssertEqual(lines.first?.words?.map(\\.text), ["Hello ", "there"])
        XCTAssertEqual(lines.first?.words?.map(\\.timeMs), [10_000, 10_500])
    }

    func testLineSyncedLyricsDoNotClaimWordTiming() {
        guard case .synced(let lines)? = LyricsParser.parse(
            "[00:10.00]A complete line\n[00:12.00]Another complete line"
        ) else { return XCTFail("Expected line-synced lyrics") }
        XCTAssertTrue(lines.allSatisfy { $0.words == nil })
        XCTAssertFalse(Lyrics.synced(lines).hasWordTiming)
    }
}
