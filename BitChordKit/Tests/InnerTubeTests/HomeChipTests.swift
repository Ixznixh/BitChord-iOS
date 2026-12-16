import XCTest
@testable import InnerTube

final class HomeChipTests: XCTestCase {
    func testOnlyHomeNavigationChipsAndUniqueParamsAreKept() throws {
        let json = try InnerTubeJSON.parse(#"""
        {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"header":{"chipCloudRenderer":{"chips":[
          {"chipCloudChipRenderer":{"text":{"runs":[{"text":"Focus"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"FEmusic_home","params":"abc"}}}},
          {"chipCloudChipRenderer":{"text":{"runs":[{"text":"Duplicate"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"FEmusic_home","params":"abc"}}}},
          {"chipCloudChipRenderer":{"text":{"runs":[{"text":"Other"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"OTHER","params":"def"}}}},
          {"chipCloudChipRenderer":{"text":{"runs":[{"text":"All"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"FEmusic_home"}}}}
        ]}}}}}}]}}}
        """#)
        let chips = InnerTubeParser.parseHomeChips(json)
        XCTAssertEqual(chips.map(\.title), ["Focus"])
        XCTAssertEqual(chips.map(\.params), ["abc"])
    }
}
