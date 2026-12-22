import Foundation
import XCTest

@testable import Remux

final class TmuxControlInboundNormalizerTests: XCTestCase {
    private func normalizeAll(_ chunks: [String]) -> String {
        var normalizer = TmuxControlInboundNormalizer()
        var output = Data()
        for chunk in chunks {
            output.append(normalizer.normalize(Data(chunk.utf8)))
        }
        return String(decoding: output, as: UTF8.self)
    }

    func testRewritesTopLevelWindowCloseNotification() {
        XCTAssertEqual(
            normalizeAll(["%window-close @1\n"]),
            "%unlinked-window-close @1\n"
        )
        XCTAssertEqual(
            normalizeAll(["%session-window-changed $0 @0\n%window-close @1\n"]),
            "%session-window-changed $0 @0\n%unlinked-window-close @1\n"
        )
    }

    func testPreservesCRLFLineEndingWhenRewriting() {
        XCTAssertEqual(
            normalizeAll(["%window-close @42\r\n"]),
            "%unlinked-window-close @42\r\n"
        )
        XCTAssertEqual(
            normalizeAll(["%window-close @42\r", "\n"]),
            "%unlinked-window-close @42\r\n"
        )
    }

    func testHandlesArbitrarySingleByteStreamingSplits() {
        let input = "%begin 1 2 1\n%window-close @9\n%end 1 2 1\n%window-renamed @0 bash\n%window-close @1\n%output %0 hi\n"
        let expected = "%begin 1 2 1\n%window-close @9\n%end 1 2 1\n%window-renamed @0 bash\n%unlinked-window-close @1\n%output %0 hi\n"

        let byteChunks = input.utf8.map { String(decoding: [$0], as: UTF8.self) }
        XCTAssertEqual(normalizeAll(byteChunks), expected)
    }

    func testDoesNotRewriteWindowCloseInsideCommandBlocks() {
        let stream = [
            "%begin 10 3 1\n",
            "%window-close @1\n",
            "%end 99 99 1\n",
            "%window-close @2\n",
            "%end 10 3 1\n",
            "%window-close @1\n",
            "%begin 11 4 1\n",
            "%window-close @3\n",
            "%error 11 4 1\n",
            "%window-close @3\n",
        ]
        let expected =
            "%begin 10 3 1\n"
            + "%window-close @1\n"
            + "%end 99 99 1\n"
            + "%window-close @2\n"
            + "%end 10 3 1\n"
            + "%unlinked-window-close @1\n"
            + "%begin 11 4 1\n"
            + "%window-close @3\n"
            + "%error 11 4 1\n"
            + "%unlinked-window-close @3\n"

        XCTAssertEqual(normalizeAll(stream), expected)
    }

    func testPreservesOtherWindowNotificationsAndSplitPrefixes() {
        let chunks = [
            "%output %0 hello\n%window-",
            "renamed @0 bash\n%window-",
            "add @2\n%window-",
            "pane-changed @2 %5\n%unlinked-window-close @3\n",
        ]
        XCTAssertEqual(normalizeAll(chunks), chunks.joined())
    }

    func testPreservesMalformedWindowCloseLinesUnchanged() {
        let lines = [
            "%window-close\n",
            "%window-close 1\n",
            "%window-close @\n",
            "%window-close @+1\n",
            "%window-close @1 extra\n",
            "%window-close @99999999999999999999\n",
            "%window-close @1\rfoo\n",
            "%\n",
        ]
        for line in lines {
            XCTAssertEqual(normalizeAll([line]), line, "Malformed line should pass through unchanged: \(line)")
        }
    }

    func testPassesThroughImmediatelyWhenControlFramingBreaks() {
        var normalizer = TmuxControlInboundNormalizer()
        let invalid = Data("not-control-mode".utf8)
        XCTAssertEqual(normalizer.normalize(invalid), invalid)
        let subsequent = Data("\n%window-close @1\n".utf8)
        XCTAssertEqual(normalizer.normalize(subsequent), subsequent)
    }

    func testPassesThroughAfterMalformedBeginGuard() {
        let input = "%begin invalid\n%window-close @1\n"
        XCTAssertEqual(normalizeAll([input]), input)
    }

    func testResetClearsPendingState() {
        var normalizer = TmuxControlInboundNormalizer()
        XCTAssertEqual(normalizer.normalize(Data("%window-".utf8)), Data())
        normalizer.reset()
        XCTAssertEqual(
            normalizer.normalize(Data("%window-close @7\n".utf8)),
            Data("%unlinked-window-close @7\n".utf8)
        )
    }
}
