import SwiftUI

/// Official Spotify brand mark (green `#1ED760` circle with three curved sound-wave bars),
/// shared across Library → Import Spotify playlist, Account & integrations, and Spotify screens.
struct SpotifyLogo: View {
    static let brandGreen = Color(red: 30.0 / 255.0, green: 215.0 / 255.0, blue: 96.0 / 255.0)

    var size: CGFloat = 24
    var color: Color = Self.brandGreen

    var body: some View {
        SpotifyLogoMark()
            .fill(color, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Vector path matching Spotify's circular brand proportions on a 24x24 viewBox.
private struct SpotifyLogoMark: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let originX = rect.midX - side / 2
        let originY = rect.midY - side / 2
        let scale = side / 24.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: originX + x * scale, y: originY + y * scale)
        }

        var path = Path()
        // Outer circle (center 12,12 radius 12)
        path.addEllipse(in: CGRect(x: originX, y: originY, width: side, height: side))

        // Three curved sound-wave arcs (cut out via even-odd fill), stroked & converted to filled paths.
        var arcs = Path()
        // Top arc
        arcs.move(to: pt(5.35, 9.25))
        arcs.addQuadCurve(to: pt(19.15, 10.65), control: pt(12.25, 7.15))
        // Middle arc
        arcs.move(to: pt(6.55, 13.05))
        arcs.addQuadCurve(to: pt(17.75, 14.20), control: pt(12.15, 11.35))
        // Bottom arc
        arcs.move(to: pt(7.80, 16.65))
        arcs.addQuadCurve(to: pt(16.25, 17.55), control: pt(12.05, 15.30))

        // Stroked widths matching official Spotify mark proportions (thickest top, slimmest bottom).
        let topArc = strokeArc(from: pt(5.35, 9.25), control: pt(12.25, 7.15), to: pt(19.15, 10.65), width: 2.05 * scale)
        let midArc = strokeArc(from: pt(6.55, 13.05), control: pt(12.15, 11.35), to: pt(17.75, 14.20), width: 1.65 * scale)
        let botArc = strokeArc(from: pt(7.80, 16.65), control: pt(12.05, 15.30), to: pt(16.25, 17.55), width: 1.35 * scale)

        path.addPath(topArc)
        path.addPath(midArc)
        path.addPath(botArc)
        return path
    }

    private func strokeArc(from start: CGPoint, control: CGPoint, to end: CGPoint, width: CGFloat) -> Path {
        var arc = Path()
        arc.move(to: start)
        arc.addQuadCurve(to: end, control: control)
        return arc.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}
