import AppKit
import CruftlessCore
import SwiftUI

/// The status item's label: the sheep template image, with a request mark cut into its top-right corner.
struct MenuBarGlyph: View {
    let badge: AgentRequestBadge

    var body: some View {
        Image(nsImage: MenuBarGlyphImage.image(for: badge))
            .accessibilityLabel(badge.accessibilityLabel)
    }
}

/// Template images for each badge, composited once from the asset so the system keeps tinting them.
@MainActor
enum MenuBarGlyphImage {
    static let side: CGFloat = 18

    private static let plain = base()
    private static let staged = badged(.staged)
    private static let deleting = badged(.deleting)

    static func image(for badge: AgentRequestBadge) -> NSImage {
        switch badge {
        case .none: plain
        case .staged: staged
        case .deleting: deleting
        }
    }

    private static func base() -> NSImage {
        let image = NSImage(named: "MenuBarIcon")?.copy() as? NSImage
            ?? NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil)
            ?? NSImage()
        image.size = NSSize(width: side, height: side)
        image.isTemplate = true
        image.accessibilityDescription = AgentRequestBadge.none.accessibilityLabel
        return image
    }

    /// The base glyph with a clear ring cut around the mark, so the mark reads on any menu bar tint.
    private static func badged(_ badge: AgentRequestBadge) -> NSImage {
        let glyph = base()
        let image = NSImage(size: glyph.size, flipped: true) { rect in
            glyph.draw(in: rect)
            let center = CGPoint(x: rect.maxX - 3.5, y: rect.minY + 3.5)
            guard let context = NSGraphicsContext.current else { return true }
            context.compositingOperation = .clear
            circle(center, radius: 5).fill()
            context.compositingOperation = .sourceOver
            NSColor.black.set()
            switch badge {
            case .staged:
                circle(center, radius: 3).fill()
            case .deleting:
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: 2.6, startAngle: -60, endAngle: 240, clockwise: false)
                arc.lineWidth = 1.5
                arc.lineCapStyle = .round
                arc.stroke()
            case .none:
                break
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = badge.accessibilityLabel
        return image
    }

    private static func circle(_ center: CGPoint, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

#if DEBUG
    #Preview("Menu bar glyph: badges") {
        let badges: [AgentRequestBadge] = [.none, .staged, .deleting]
        VStack(spacing: 12) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                HStack(spacing: 18) {
                    ForEach(badges, id: \.accessibilityLabel) { badge in
                        MenuBarGlyph(badge: badge)
                        MenuBarGlyph(badge: badge).scaleEffect(3).frame(width: 60, height: 60)
                    }
                }
                .padding(10)
                .background(scheme == .dark ? Color.black.opacity(0.85) : Color.white)
                .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                .environment(\.colorScheme, scheme)
            }
            HStack(spacing: 18) {
                ForEach(badges, id: \.accessibilityLabel) { badge in
                    MenuBarGlyph(badge: badge).scaleEffect(3).frame(width: 60, height: 60)
                }
            }
            .padding(10)
            .background(Color.teal)
            .foregroundStyle(.white)
        }
        .padding()
    }
#endif
