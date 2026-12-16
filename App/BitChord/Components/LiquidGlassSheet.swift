import BitChordCore
import SwiftUI

/// Appearance mode for modal bottom sheets presented across BitChord.
enum LiquidGlassSheetAppearance: Equatable {
    /// Adapts automatically to the active Light or Dark appearance mode.
    case adaptive
    /// Dark Liquid Glass treatment for dark-surface player drawers and share sheets.
    case playerDark
}

/// Applies native iOS 26+ Liquid Glass sheet chrome with accessibility fallbacks
/// (`Reduce Transparency` and `Reduce Dynamic Blur`), backwards-compatible frosted
/// material on iOS 17–25, preserved drag indicators, and hidden list/scroll backing.
struct LiquidGlassSheetModifier: ViewModifier {
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let appearance: LiquidGlassSheetAppearance
    let cornerRadius: CGFloat?

    var usesOpaqueFallback: Bool {
        Self.shouldUseOpaqueFallback(
            reduceTransparency: reduceTransparency,
            reduceDynamicBlur: settings?.reduceDynamicBlur ?? false
        )
    }

    static func shouldUseOpaqueFallback(reduceTransparency: Bool, reduceDynamicBlur: Bool) -> Bool {
        reduceTransparency || reduceDynamicBlur
    }

    func body(content: Content) -> some View {
        let base = content
            .presentationDragIndicator(.visible)
            .scrollContentBackground(.hidden)
            .modifier(OptionalSheetCornerRadiusModifier(cornerRadius: cornerRadius))

        switch appearance {
        case .adaptive:
            if usesOpaqueFallback {
                base.presentationBackground(Color(.systemBackground))
            } else if #available(iOS 26.0, *) {
                // Omitting a custom .presentationBackground lets iOS 26+ render the system
                // floating Liquid Glass platter natively with live refraction and edge highlights,
                // avoiding stacked blurs or opaque grey slabs.
                base
            } else {
                base.presentationBackground(.ultraThinMaterial)
            }
        case .playerDark:
            let darkBase = base.preferredColorScheme(.dark)
            if usesOpaqueFallback {
                darkBase.presentationBackground(Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x12 / 255))
            } else if #available(iOS 26.0, *) {
                darkBase
            } else {
                darkBase.presentationBackground(.ultraThinMaterial)
            }
        }
    }
}

private struct OptionalSheetCornerRadiusModifier: ViewModifier {
    let cornerRadius: CGFloat?

    func body(content: Content) -> some View {
        if let cornerRadius {
            content.presentationCornerRadius(cornerRadius)
        } else {
            content
        }
    }
}

extension View {
    /// Applies reusable native iOS Liquid Glass styling to a modal bottom sheet.
    func liquidGlassSheet(
        _ appearance: LiquidGlassSheetAppearance = .adaptive,
        cornerRadius: CGFloat? = nil
    ) -> some View {
        modifier(LiquidGlassSheetModifier(appearance: appearance, cornerRadius: cornerRadius))
    }
}
