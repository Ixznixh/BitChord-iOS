import BitChordCore
import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class LiquidGlassSheetTests: XCTestCase {
    func testOpaqueFallbackRespectsAccessibilityAndDynamicBlurPreferences() {
        XCTAssertFalse(
            LiquidGlassSheetModifier.shouldUseOpaqueFallback(reduceTransparency: false, reduceDynamicBlur: false),
            "Native Liquid Glass must stay active when transparency and dynamic blur are enabled"
        )
        XCTAssertTrue(
            LiquidGlassSheetModifier.shouldUseOpaqueFallback(reduceTransparency: true, reduceDynamicBlur: false),
            "Reduce Transparency must switch sheets to a readable solid fallback"
        )
        XCTAssertTrue(
            LiquidGlassSheetModifier.shouldUseOpaqueFallback(reduceTransparency: false, reduceDynamicBlur: true),
            "Reduce Dynamic Blur must switch sheets to a readable solid fallback"
        )
        XCTAssertTrue(LiquidGlassSheetModifier.shouldUseOpaqueFallback(reduceTransparency: true, reduceDynamicBlur: true))
    }

    func testLiquidGlassSheetWrapsViewsWithoutRequiringAppSettingsEnvironment() {
        let view = Text("Sheet")
            .liquidGlassSheet()
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 600)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertNotNil(host.view)

        let darkView = Text("Dark Drawer")
            .liquidGlassSheet(.playerDark, cornerRadius: 26)
            .environment(AppSettings(defaults: UserDefaults(suiteName: "liquid.glass.\(UUID().uuidString)")!))
        let darkHost = UIHostingController(rootView: darkView)
        darkHost.view.frame = CGRect(x: 0, y: 0, width: 393, height: 600)
        darkHost.view.setNeedsLayout()
        darkHost.view.layoutIfNeeded()
        XCTAssertNotNil(darkHost.view)
    }
}
