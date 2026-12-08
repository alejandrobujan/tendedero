import Foundation
import CoreGraphics

// Geometry only: no screens, no preferences.

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

var passed = 0
func check(_ name: String, _ body: () -> Void) {
    body()
    passed += 1
    print("PASS: \(name)")
}

// A 1512-point MacBook menu bar with a 200-point notch in the middle, and the
// icon near the right. Screen coordinates: the bar sits at the top.
let bar = CGRect(x: 0, y: 949, width: 1512, height: 33)
let notch = CGRect(x: 656, y: 949, width: 200, height: 33)
let icon = CGRect(x: 1380, y: 949, width: 30, height: 33)

func width(_ rects: [CGRect]) -> CGFloat { rects.reduce(0) { $0 + $1.width } }

check("the middle is the middle third, as before, on a screen without a notch") {
    let rects = RevealArea.middle.rects(bar: bar, notch: nil, icon: nil)
    require(rects == [CGRect(x: 504, y: 949, width: 504, height: 33)], "Middle third moved: \(rects)")
}

check("a notch that is left out never counts, drawn areas included") {
    for area in RevealArea.fixed + [.custom([Span(from: 0.2, to: 0.8)])] {
        let rects = area.rects(bar: bar, notch: notch, icon: nil)
        require(!rects.contains { $0.intersects(notch.insetBy(dx: 0.5, dy: 0.5)) }, "\(area) covers the notch: \(rects)")
    }
    let middle = RevealArea.middle.rects(bar: bar, notch: notch, icon: nil)
    require(middle.count == 2 && width(middle) == 504 - 200, "The middle is not the two sides of the notch: \(middle)")
}

check("a drawn area keeps the notch when it is not left out") {
    let over = RevealArea.custom([Span(from: 0.2, to: 0.8)]).rects(bar: bar, notch: nil, icon: nil)
    require(over.count == 1 && abs(over[0].width - 1512 * 0.6) < 0.01, "A drawn area was cut without leaving the notch out: \(over)")
    let cut = RevealArea.custom([Span(from: 0.2, to: 0.8)]).rects(bar: bar, notch: notch, icon: nil)
    require(cut.count == 2, "A drawn area over the notch was not cut when leaving it out: \(cut)")
}

check("a drawn area can be several stretches apart") {
    let parts = RevealArea.custom([Span(from: 0, to: 0.1), Span(from: 0.6, to: 0.7), Span(from: 0.9, to: 1)])
        .rects(bar: bar, notch: nil, icon: icon)
    require(parts.count == 3 && !parts.contains(icon), "Stretches not kept apart, or the icon counted: \(parts)")
    require(abs(parts[1].minX - 1512 * 0.6) < 0.01, "A stretch moved: \(parts)")
}

check("stretches that touch or overlap are joined, in order, inside the bar") {
    let joined = RevealArea.merged([Span(from: 0.5, to: 0.7), Span(from: 0.1, to: 0.2), Span(from: 0.65, to: 0.8),
                                    Span(from: 0.2, to: 0.25), Span(from: 1.2, to: 0.95), Span(from: 0.3, to: 0.3)])
    require(joined == [Span(from: 0.1, to: 0.25), Span(from: 0.5, to: 0.8), Span(from: 0.95, to: 1)], "Not merged: \(joined)")
}

check("a notch that is not left out is part of the area") {
    require(RevealArea.middle.rects(bar: bar, notch: nil, icon: nil) == [CGRect(x: 504, y: 949, width: 504, height: 33)], "The notch was cut without being left out")
}

check("the icon counts only with Tendedero icon only") {
    for area in RevealArea.fixed where area != .icon {
        require(!area.rects(bar: bar, notch: notch, icon: icon).contains(icon), "\(area) counts the icon")
    }
    require(RevealArea.icon.rects(bar: bar, notch: notch, icon: icon) == [icon], "Icon only is not just the icon")
    require(RevealArea.icon.rects(bar: bar, notch: notch, icon: nil).isEmpty, "Icon only counts something without the icon")
    // The icon of another screen's menu bar does not count here.
    let elsewhere = icon.offsetBy(dx: 0, dy: 1200)
    require(!RevealArea.middle.rects(bar: bar, notch: nil, icon: elsewhere).contains(elsewhere), "Another screen's icon counted")
}

check("the corners are slivers at the very edges") {
    require(RevealArea.topLeft.rects(bar: bar, notch: nil, icon: nil) == [CGRect(x: 0, y: 949, width: 8, height: 33)], "Top left is not the corner")
    require(RevealArea.topRight.rects(bar: bar, notch: nil, icon: nil) == [CGRect(x: 1504, y: 949, width: 8, height: 33)], "Top right is not the corner")
}

check("small middle is half the middle, whole is the bar") {
    require(width(RevealArea.smallMiddle.rects(bar: bar, notch: nil, icon: nil)) == 252, "Small middle is not a sixth")
    require(RevealArea.whole.rects(bar: bar, notch: nil, icon: nil) == [bar], "Whole is not the bar")
}

check("a drawn area follows the width of each screen") {
    let wide = CGRect(x: -235, y: 982, width: 1920, height: 25)
    let span = RevealArea.custom([Span(from: 0.25, to: 0.5)])
    require(span.rects(bar: wide, notch: nil, icon: nil) == [CGRect(x: -235 + 480, y: 982, width: 480, height: 25)], "Span not scaled to the screen")
}

check("a drawn area stays inside the bar and is never too narrow to find") {
    let thin = RevealArea.span(in: bar, from: 0.999, to: 1.0)
    require(thin.width == RevealArea.minimumWidth && thin.maxX == bar.maxX, "A sliver at the end left the bar: \(thin)")
    let reversed = RevealArea.span(in: bar, from: 0.6, to: 0.4)
    require(abs(reversed.minX - 1512 * 0.4) < 0.01 && abs(reversed.width - 1512 * 0.2) < 0.01, "Reversed ends not handled: \(reversed)")
    let outside = RevealArea.span(in: bar, from: -0.5, to: 1.5)
    require(outside == bar, "A span past the ends was not clamped: \(outside)")
}

check("Draw Area starts from what is in use") {
    require(RevealArea.middle.spans(bar: bar) == [Span(from: 1.0 / 3, to: 2.0 / 3)], "Middle does not start as the middle")
    require(RevealArea.whole.spans(bar: bar) == [Span(from: 0, to: 1)], "Whole does not start as the bar")
    let two = [Span(from: 0.1, to: 0.2), Span(from: 0.5, to: 0.6)]
    require(RevealArea.custom(two).spans(bar: bar) == two, "Custom does not start as itself")
    require(RevealArea.topRight.spans(bar: bar)[0].to == 1, "A corner does not start at its corner")
}

print("\(passed) reveal area checks passed")
