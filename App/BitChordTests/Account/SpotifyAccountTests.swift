import BitChordCore
import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class SpotifyAccountTests: XCTestCase {

    func testLoginHostAllowlistAcceptsOnlySpotifyAndIdentityProviders() {
        XCTAssertTrue(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "https://accounts.spotify.com/login")))
        XCTAssertTrue(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "https://open.spotify.com/")))
        XCTAssertTrue(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "https://accounts.google.com/o/oauth2")))
        XCTAssertTrue(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "https://appleid.apple.com/auth")))
        XCTAssertFalse(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "http://accounts.spotify.com/login")))
        XCTAssertFalse(SpotifySessionCleaner.isAllowedLoginHost(URL(string: "https://evil-spotify.com/phish")))
        XCTAssertFalse(SpotifySessionCleaner.isAllowedLoginHost(nil))
    }

    func testExtractsNonEmptySpDcCookie() {
        let other = HTTPCookie(properties: [
            .name: "sp_t", .value: "abc", .domain: ".spotify.com", .path: "/",
        ])!
        let blank = HTTPCookie(properties: [
            .name: "sp_dc", .value: "   ", .domain: ".spotify.com", .path: "/",
        ])!
        let valid = HTTPCookie(properties: [
            .name: "sp_dc", .value: "AQC12345", .domain: ".spotify.com", .path: "/",
        ])!
        XCTAssertNil(SpotifySessionCleaner.extractSpDcCookie(from: [other, blank]))
        XCTAssertEqual(SpotifySessionCleaner.extractSpDcCookie(from: [other, valid]), "AQC12345")
    }

    func testSpotifyBrandColorMatchesOfficialGreen() {
        let uiColor = UIColor(SpotifyLogo.brandGreen)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 30.0 / 255.0, accuracy: 0.01)
        XCTAssertEqual(g, 215.0 / 255.0, accuracy: 0.01)
        XCTAssertEqual(b, 96.0 / 255.0, accuracy: 0.01)
    }

    func testSpotifyStringsAndRouteExist() {
        XCTAssertEqual(AppRoute.spotify, .spotify)
        XCTAssertEqual(L10n.spotify, "Spotify")
        XCTAssertFalse(L10n.spotifyConnectSubtitle.isEmpty)
        XCTAssertFalse(L10n.spotifySignIn.isEmpty)
        XCTAssertFalse(L10n.spotifyUseSpdcToken.isEmpty)
    }
}
