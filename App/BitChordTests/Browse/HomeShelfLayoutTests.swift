import BitChordCore
import Foundation
import XCTest
@testable import BitChord

final class HomeShelfLayoutTests: XCTestCase {
    private let shelves = ["Recents", "Listen again", "Top Picks for You", "Find Your Mood", "New releases"]
        .map { HomeShelf(title: $0, items: []) }

    func testDefaultKeepsSourceOrderAndSpeedDialMovesListenAgainToHead() {
        let layout = HomeShelfLayout()
        XCTAssertEqual(layout.ordered(shelves, speedDial: false), shelves)
        XCTAssertEqual(layout.ordered(shelves, speedDial: true).first?.title, "Listen again")
    }

    func testCustomOrderAndHiddenRowsPreserveUnknownNewShelves() {
        let layout = HomeShelfLayout(order: ["new releases", "recents", "recents", "missing"],
                                     hidden: ["listen again"])
        let visible = layout.visible(shelves, speedDial: true,
                                     hideRecents: false, hideTopPicks: true, hideMoods: true)
        XCTAssertEqual(visible.map(\.title), ["New releases", "Recents"])
        XCTAssertEqual(layout.ordered(shelves, speedDial: true).count, shelves.count)
    }

    func testRoundTripAndInvalidPayloadFallback() {
        let layout = HomeShelfLayout(order: ["recents"], hidden: ["listen again"])
        XCTAssertEqual(HomeShelfLayout.decode(layout.encoded), layout)
        XCTAssertEqual(HomeShelfLayout.decode(Data("invalid".utf8)), HomeShelfLayout())
    }

    func testAllHiddenDoesNotMutateOriginalFeed() {
        let layout = HomeShelfLayout(hidden: Set(shelves.map(\.feedKey)))
        XCTAssertTrue(layout.visible(shelves, speedDial: false,
                                     hideRecents: false, hideTopPicks: false, hideMoods: false).isEmpty)
        XCTAssertEqual(shelves.count, 5)
    }
}
