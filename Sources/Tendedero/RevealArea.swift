import Foundation
import CoreGraphics

/// A stretch of the menu bar, as fractions of its width so it means the same
/// on every screen.
struct Span: Equatable {
    var from: CGFloat
    var to: CGFloat
}

/// Where in the menu bar resting the pointer brings the line down, chosen
/// under Bring the line down. The notch is left out unless you say otherwise,
/// drawn areas included: apps of their own live there now.
enum RevealArea: Equatable {
    /// The middle third of the menu bar. The default.
    case middle
    /// The middle sixth, for a line that opens less easily.
    case smallMiddle
    case whole
    /// A sliver at the very corner, where the pointer stops on its own.
    case topLeft
    case topRight
    /// Only the Tendedero icon, a small target nobody rests on by accident.
    case icon
    /// Drawn over the menu bar with Custom…: one or more stretches, apart
    /// or not.
    case custom([Span])

    /// The ready-made ones offered in the menu, in order.
    static let fixed: [RevealArea] = [.middle, .smallMiddle, .whole, .topLeft, .topRight, .icon]

    /// How wide the corners are, in points.
    static let cornerWidth: CGFloat = 8
    /// The narrowest a drawn area can be, in points.
    static let minimumWidth: CGFloat = 24

    // MARK: Kept across launches

    static var current: RevealArea {
        get {
            let defaults = UserDefaults.standard
            switch defaults.string(forKey: "revealArea") {
            case "smallMiddle": return .smallMiddle
            case "whole": return .whole
            case "topLeft": return .topLeft
            case "topRight": return .topRight
            case "icon": return .icon
            case "custom": return drawn ?? .middle
            default: return .middle
            }
        }
        set {
            let defaults = UserDefaults.standard
            defaults.set(newValue.key, forKey: "revealArea")
            if case let .custom(spans) = newValue {
                defaults.set(spans.map { [Double($0.from), Double($0.to)] }, forKey: "revealAreaSpans")
            }
        }
    }

    /// The drawn area stays on offer after picking another, so it is not lost.
    static var drawn: RevealArea? {
        let stored = UserDefaults.standard.array(forKey: "revealAreaSpans") as? [[Double]] ?? []
        let spans = merged(stored.compactMap { $0.count == 2 ? Span(from: $0[0], to: $0[1]) : nil })
        return spans.isEmpty ? nil : .custom(spans)
    }

    private var key: String {
        switch self {
        case .middle: return "middle"
        case .smallMiddle: return "smallMiddle"
        case .whole: return "whole"
        case .topLeft: return "topLeft"
        case .topRight: return "topRight"
        case .icon: return "icon"
        case .custom: return "custom"
        }
    }

    /// How long the pointer has to rest, still, before the line comes down.
    /// The shortest is the wait there always was.
    static let delays: [TimeInterval] = [0.25, 0.5, 1, 2]

    static var delay: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: "revealDelay")
            return delays.contains(stored) ? stored : delays[0]
        }
        set { UserDefaults.standard.set(newValue, forKey: "revealDelay") }
    }

    /// Whether the notch is left out of the area, whichever it is. On out of the box.
    static var leavesOutNotch: Bool {
        get { !UserDefaults.standard.bool(forKey: "revealOverNotch") }
        set { UserDefaults.standard.set(!newValue, forKey: "revealOverNotch") }
    }

    /// How far the pointer may drift and still count as resting, in points.
    static let stillness: CGFloat = 6

    // MARK: Geometry

    /// The parts of a menu bar that bring the line down, in screen
    /// coordinates. `notch` is the camera housing, when it is left out;
    /// `icon` is where the Tendedero icon sits, used only by `.icon`.
    func rects(bar: CGRect, notch: CGRect?, icon: CGRect?) -> [CGRect] {
        var area: CGRect?
        switch self {
        case .middle: area = Self.centred(in: bar, fraction: 1.0 / 3)
        case .smallMiddle: area = Self.centred(in: bar, fraction: 1.0 / 6)
        case .whole: area = bar
        case .topLeft: area = CGRect(x: bar.minX, y: bar.minY, width: Self.cornerWidth, height: bar.height)
        case .topRight: area = CGRect(x: bar.maxX - Self.cornerWidth, y: bar.minY, width: Self.cornerWidth, height: bar.height)
        case .icon:
            guard let icon, icon.intersects(bar) else { return [] }
            return [icon.intersection(bar)]
        case let .custom(spans): return spans.flatMap { Self.cut(notch, from: Self.span(in: bar, from: $0.from, to: $0.to)) }
        }
        return area.map { Self.cut(notch, from: $0) } ?? []
    }

    /// The drawn span, kept inside the bar and never narrower than the minimum.
    static func span(in bar: CGRect, from: CGFloat, to: CGFloat) -> CGRect {
        let lo = max(0, min(from, to)), hi = min(1, max(from, to))
        var x = bar.minX + bar.width * lo
        var width = max(bar.width * (hi - lo), minimumWidth)
        if x + width > bar.maxX { x = bar.maxX - width }
        width = min(width, bar.width)
        return CGRect(x: x, y: bar.minY, width: width, height: bar.height)
    }

    /// The area as stretches of the bar, for drawing one of your own to start from.
    func spans(bar: CGRect) -> [Span] {
        let corner = Self.cornerWidth / max(bar.width, 1)
        switch self {
        case .middle: return [Span(from: 1.0 / 3, to: 2.0 / 3)]
        case .smallMiddle: return [Span(from: 5.0 / 12, to: 7.0 / 12)]
        case .whole: return [Span(from: 0, to: 1)]
        case .topLeft: return [Span(from: 0, to: corner)]
        case .topRight: return [Span(from: 1 - corner, to: 1)]
        case .icon: return [Span(from: 1.0 / 3, to: 2.0 / 3)]
        case let .custom(spans): return spans
        }
    }

    /// In order, inside the bar, and stretches that touch or overlap joined into one.
    static func merged(_ spans: [Span]) -> [Span] {
        let clean = spans.map { Span(from: max(0, min($0.from, $0.to)), to: min(1, max($0.from, $0.to))) }
            .filter { $0.to > $0.from }
            .sorted { $0.from < $1.from }
        var result: [Span] = []
        for span in clean {
            if let last = result.last, span.from <= last.to {
                result[result.count - 1].to = max(last.to, span.to)
            } else {
                result.append(span)
            }
        }
        return result
    }

    private static func centred(in bar: CGRect, fraction: CGFloat) -> CGRect {
        let width = bar.width * fraction
        return CGRect(x: bar.midX - width / 2, y: bar.minY, width: width, height: bar.height)
    }

    /// What is left of a rect once the notch is taken out: itself, one side,
    /// or the two sides of it.
    static func cut(_ notch: CGRect?, from rect: CGRect) -> [CGRect] {
        guard let notch, notch.width > 0,
              notch.minX < rect.maxX, notch.maxX > rect.minX else { return [rect] }
        var parts: [CGRect] = []
        if notch.minX > rect.minX {
            parts.append(CGRect(x: rect.minX, y: rect.minY, width: notch.minX - rect.minX, height: rect.height))
        }
        if notch.maxX < rect.maxX {
            parts.append(CGRect(x: notch.maxX, y: rect.minY, width: rect.maxX - notch.maxX, height: rect.height))
        }
        return parts
    }
}
