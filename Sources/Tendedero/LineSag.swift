import Foundation

/// How far each part of the line moves below its unloaded curve, in points.
struct LineSag: Equatable {
    static let maximum: CGFloat = 18
    static let anchorOverhang: CGFloat = 20
    static let noteWeight: CGFloat = 0.4

    struct Load: Equatable {
        let x: CGFloat
        var weight: CGFloat = 1
        var visibility: CGFloat = 1
    }

    private let span: CGFloat
    private let pulls: [Pull]
    private let scale: CGFloat

    init(width: CGFloat, occupiedCount: Int, capacity: Int, loads: [Load]) {
        let span = width + 2 * Self.anchorOverhang
        self.span = span
        guard width > 0, span.isFinite, occupiedCount > 0, capacity > 0 else {
            pulls = []
            scale = 0
            return
        }

        let halfWidth = min(12 / span, 0.025)
        pulls = loads.compactMap { load in
            let center = (load.x + Self.anchorOverhang) / span
            guard center > 0, center < 1, load.weight > 0, load.visibility > 0 else { return nil }
            // Spread each clip's pull slightly so the rope bends under it.
            let spread = min(halfWidth, center / 2, (1 - center) / 2)
            return Pull(center: center, halfWidth: spread,
                        weight: min(1, load.weight), visibility: min(1, load.visibility))
        }

        let visibility = pulls.reduce(0) { $0 + $1.visibility }
        guard visibility > 0 else {
            scale = 0
            return
        }

        // Capacity sets the depth budget. Pixel sizes only tune the pull
        // within it, even when pinned cards put the line above capacity.
        let occupancy = min(1, CGFloat(occupiedCount) / CGFloat(capacity))
        // A few photos still visibly pull the rope on a long line. Give
        // light loads a little more travel within the same full-load limit.
        let depthFraction = Foundation.pow(occupancy, 0.6)
        let weight = pulls.reduce(0) { $0 + $1.force }
        let depth = Self.maximum * depthFraction * weight / max(1, visibility)

        // A sum of these downward pulls has a single peak or plateau.
        var left: CGFloat = 0
        var right: CGFloat = 1
        for _ in 0..<16 {
            let middle = (left + right) / 2
            let slope = pulls.reduce(0) { $0 + $1.slope(at: middle) }
            if slope > 0 { left = middle } else { right = middle }
        }
        let peak = pulls.reduce(0) { $0 + $1.offset(at: (left + right) / 2) }
        scale = peak > 0 ? depth / peak : 0
    }

    func offset(at x: CGFloat) -> CGFloat {
        guard scale > 0 else { return 0 }
        let position = (x + Self.anchorOverhang) / span
        guard position > 0, position < 1 else { return 0 }
        return min(Self.maximum, scale * pulls.reduce(0) { $0 + $1.offset(at: position) })
    }

    static func photoWeight(pixelArea: Double?) -> CGFloat {
        guard let pixelArea, pixelArea.isFinite, pixelArea > 0 else { return 0.85 }
        // A crop is lighter than a whole screen, with diminishing returns
        // for very large files and a floor for very small ones.
        let size = min(1, max(0, Foundation.log(pixelArea / 160_000) / Foundation.log(50)))
        return 0.65 + 0.35 * CGFloat(size)
    }

    private struct Pull: Equatable {
        let center: CGFloat
        let halfWidth: CGFloat
        let weight: CGFloat
        let visibility: CGFloat

        var force: CGFloat { weight * visibility }

        // The two sides are straight until they reach the loaded part of
        // the rope. Within that part the slope changes at a constant rate.
        func slope(at x: CGFloat) -> CGFloat {
            let distance = x - center + halfWidth
            let fraction = min(1, max(0, distance / (2 * halfWidth)))
            return force * (1 - center - fraction)
        }

        func offset(at x: CGFloat) -> CGFloat {
            let distance = x - center + halfWidth
            if distance <= 0 { return force * x * (1 - center) }
            if distance >= 2 * halfWidth { return force * center * (1 - x) }
            return force * (x * (1 - center) - distance * distance / (4 * halfWidth))
        }
    }
}
