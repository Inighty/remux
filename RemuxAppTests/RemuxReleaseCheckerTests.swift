import XCTest
@testable import Remux

final class RemuxReleaseCheckerTests: XCTestCase {
    func testDistributionChannelDefaultsToSideload() {
        XCTAssertEqual(RemuxDistributionChannel(infoValue: nil), .sideload)
        XCTAssertEqual(RemuxDistributionChannel(infoValue: ""), .sideload)
        XCTAssertTrue(RemuxDistributionChannel(infoValue: nil).allowsSelfUpdate)
    }

    func testDistributionChannelDisablesSelfUpdateForStoreBuilds() {
        XCTAssertEqual(RemuxDistributionChannel(infoValue: "TestFlight"), .testFlight)
        XCTAssertFalse(RemuxDistributionChannel(infoValue: "TestFlight").allowsSelfUpdate)
        XCTAssertEqual(RemuxDistributionChannel(infoValue: "AppStore"), .appStore)
        XCTAssertFalse(RemuxDistributionChannel(infoValue: "AppStore").allowsSelfUpdate)
    }

    func testBuildTaggedVersionComparisons() {
        XCTAssertTrue(RemuxReleaseChecker.isNewer("v0.1.0-build.12", than: "v0.1.0-build.11"))
        XCTAssertFalse(RemuxReleaseChecker.isNewer("v0.1.0-build.11", than: "v0.1.0-build.11"))
        XCTAssertFalse(RemuxReleaseChecker.isNewer("v0.1.0-build.10", than: "v0.1.0-build.11"))
        XCTAssertTrue(RemuxReleaseChecker.isNewer("v0.1.0-build.12", than: "0.1.0"))
        XCTAssertTrue(RemuxReleaseChecker.isNewer("v0.2.0", than: "v0.1.0-build.12"))
        XCTAssertTrue(RemuxReleaseChecker.isNewer("v0.2.0-build.1", than: "v0.2.0"))
    }

    func testParseReleaseFindsIPAAsset() throws {
        let json = """
        {
          "tag_name": "v0.1.0-build.12",
          "html_url": "https://github.com/Inighty/remux/releases/tag/v0.1.0-build.12",
          "assets": [
            {
              "name": "checksums.txt",
              "browser_download_url": "https://example.com/checksums.txt"
            },
            {
              "name": "Remux.ipa",
              "browser_download_url": "https://github.com/Inighty/remux/releases/download/v0.1.0-build.12/Remux.ipa"
            }
          ]
        }
        """

        let release = try RemuxReleaseChecker.parseRelease(from: Data(json.utf8))
        XCTAssertEqual(release.tagName, "v0.1.0-build.12")
        XCTAssertEqual(release.displayVersion, "0.1.0 (Build 12)")
        XCTAssertEqual(
            release.ipaURL?.absoluteString,
            "https://github.com/Inighty/remux/releases/download/v0.1.0-build.12/Remux.ipa"
        )
    }

    func testMirroredURLRewritesReleaseAssetWhenConfigured() {
        let original = URL(string: "https://github.com/Inighty/remux/releases/download/v0.1.0-build.13/Remux.ipa")!
        XCTAssertEqual(RemuxReleaseChecker.mirroredURL(for: original, mirrorPrefix: ""), original)
        XCTAssertEqual(RemuxReleaseChecker.mirroredURL(for: original, mirrorPrefix: "   "), original)
        XCTAssertEqual(
            RemuxReleaseChecker.mirroredURL(for: original, mirrorPrefix: "https://gh.example.com").absoluteString,
            "https://gh.example.com/https://github.com/Inighty/remux/releases/download/v0.1.0-build.13/Remux.ipa"
        )
        XCTAssertEqual(
            RemuxReleaseChecker.mirroredURL(for: original, mirrorPrefix: "gh.example.com/").absoluteString,
            "https://gh.example.com/https://github.com/Inighty/remux/releases/download/v0.1.0-build.13/Remux.ipa"
        )
    }
}
