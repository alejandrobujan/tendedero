import SwiftUI

enum Layout {
    /// How big the photos hang, from Size in the menu bar. The clip, the rope
    /// and the glass frame keep their size; the photos and the room they take
    /// grow or shrink. Medium is the original size.
    enum Size: String, CaseIterable {
        case small, medium, large

        var scale: CGFloat {
            switch self {
            case .small: 0.8
            case .medium: 1
            case .large: 1.35
            }
        }
    }

    static var size: Size {
        get { Size(rawValue: UserDefaults.standard.string(forKey: "lineSize") ?? "") ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "lineSize") }
    }

    static var photoMaxHeight: CGFloat { (104 * size.scale).rounded() }
    static var cardWidth: CGFloat { (150 * size.scale).rounded() }
    static var spacing: CGFloat { cardWidth + 24 }
    static var panelHeight: CGFloat { photoMaxHeight + 106 }
    static let ropeTop: CGFloat = 10
    static let pinAbove: CGFloat = 9.5

    /// The rope hangs as a parabola from edge to edge of the screen.
    static func sag(width: CGFloat) -> CGFloat { min(30, width * 0.018) }

    static func anchorsPinned(_ pinned: Int, visible: Int) -> Bool {
        pinned > 0 && pinned < visible - 1
    }

    /// On a line that scrolls with pinned photos anchored, where the photos
    /// scrolling behind them should have faded out. Nil otherwise.
    static func pinnedEdge(count: Int, width: CGFloat, visible: Int, pinned: Int) -> CGFloat? {
        guard Line.keepOnLine != nil, count > visible, anchorsPinned(pinned, visible: visible) else { return nil }
        let newest = width / 2 + CGFloat(visible - 1) * spacing / 2
        return newest - CGFloat(visible - pinned) * spacing
    }

    static func ropeY(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return ropeTop }
        return ropeTop + sag(width: width) * ropeEnvelope(x: x, width: width)
    }

    static func ropeEnvelope(x: CGFloat, width: CGFloat) -> CGFloat {
        let overhang = LineSag.anchorOverhang
        let f = (x + overhang) / (width + 2 * overhang)
        return max(0, 4 * f * (1 - f))
    }

    /// Photos hang `spacing` apart, centred. When there are more than the
    /// `visible` that fit: with Keep on line set, they keep their spacing,
    /// the newest stays where the last one would hang on a full line, and
    /// `scroll` brings older ones in from the left. Otherwise (a line hung
    /// on a wider screen) they move closer together so none is past the edge.
    ///
    /// The first `pinned` photos are the pinned ones. On a line that
    /// scrolls they stay put at its left end, and the rest scroll behind
    /// them, unless they would leave almost no room for the rest.
    static func x(index: Int, count: Int, width: CGFloat, visible: Int, scroll: CGFloat,
                  pinned: Int = 0) -> CGFloat {
        if Line.keepOnLine != nil && count > visible {
            let newest = width / 2 + CGFloat(visible - 1) * spacing / 2
            if anchorsPinned(pinned, visible: visible), index < pinned {
                return newest - CGFloat(visible - 1 - index) * spacing
            }
            return newest - CGFloat(count - 1 - index) * spacing + scroll
        }
        let gaps = CGFloat(max(count - 1, 0))
        let step = gaps > 0 ? min(spacing, max(0, width - 200) / gaps) : spacing
        return width / 2 - gaps * step / 2 + CGFloat(index) * step
    }
}

/// Where the cards and knot hang. The flying cards use the same coordinates.
@MainActor
struct LineArrangement {
    struct Card {
        let item: Pegged
        let x: CGFloat
        let pinned: Bool
        let out: Bool
        let opacity: CGFloat
        let loadVisibility: CGFloat
    }

    let cards: [Card]
    let knotX: CGFloat?
    let sag: LineSag
    let loadedIDs: [UUID]
    private let width: CGFloat

    init(line: Line, width: CGFloat) {
        self.width = width
        // A search hangs the matches without a pinned end or scroll.
        let shown = line.shown
        let searching = line.isSearching
        let pinned = searching ? 0 : line.pinnedLead
        let pinnedEdge = Layout.pinnedEdge(count: shown.count, width: width,
                                           visible: line.visibleCount, pinned: pinned)
        func x(at index: Int) -> CGFloat {
            Layout.x(index: index, count: shown.count, width: width, visible: line.visibleCount,
                     scroll: searching ? 0 : line.scroll, pinned: pinned)
        }
        let knot: CGFloat?
        if !searching, let last = shown.lastIndex(where: \.kept) {
            let lastX = x(at: last)
            let next = last + 1 < shown.count ? x(at: last + 1) : lastX + Layout.spacing
            knot = pinnedEdge != nil ? lastX + Layout.spacing / 2 : (lastX + next) / 2
        } else {
            knot = nil
        }
        knotX = knot
        let scrollStart = min(pinnedEdge == nil ? 0 : knot ?? 0, width)
        let scrolls = Line.keepOnLine != nil && shown.count > line.visibleCount
        let lead = Layout.anchorsPinned(pinned, visible: line.visibleCount) ? pinned : 0
        let firstLoose = width / 2 + (CGFloat(lead) - CGFloat(line.visibleCount - 1) / 2) * Layout.spacing

        cards = shown.enumerated().map { index, item in
            let center = x(at: index)
            let halfCard = Layout.cardWidth / 2
            let isPinned = index < pinned
            let loose = scrolls && !isPinned
            let pastRight = loose && center + halfCard > width
            let pastLeft = loose && center - halfCard < scrollStart
            // Match the fade as photos slip behind the pinned end or an edge.
            let fadeIn = loose ? min(1, max(0, (center - scrollStart) / max(1, firstLoose - scrollStart))) : 1
            let edgeFade = min(1, max(0, min(center, width - center) / 90))
            return Card(item: item, x: center, pinned: isPinned, out: pastLeft || pastRight,
                        opacity: edgeFade * fadeIn * (pastRight ? 0.35 : 1),
                        loadVisibility: edgeFade * fadeIn)
        }

        // A flying card reserves its resting spot so its flight lands on the
        // same curve. Fallen slots still space the cards but carry no load.
        let attached = cards.filter { !$0.item.falling && !$0.item.held }
        loadedIDs = attached.map(\.item.id)
        let loads = attached.compactMap { card -> LineSag.Load? in
            guard card.loadVisibility > 0 else { return nil }
            return LineSag.Load(x: card.x, weight: card.item.ropeWeight, visibility: card.loadVisibility)
        }
        sag = line.ropeSag(width: width, count: attached.count, loads: loads)
    }

    func ropeY(at x: CGFloat) -> CGFloat {
        Layout.ropeY(x: x, width: width) + sag.offset(at: x)
    }
}

struct LineView: View {
    @ObservedObject var line: Line
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recoil: CGFloat = 0
    @State private var settle: Task<Void, Never>?

    private struct Contacts: Equatable {
        let attached: Set<UUID>
        let shown: Set<UUID>
    }

    private var contacts: Contacts {
        let attached = Set(line.items.lazy.filter { !$0.falling && !$0.held && !$0.flying }.map(\.id))
        return Contacts(attached: attached, shown: attached.intersection(line.shown.map(\.id)))
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let layout = LineArrangement(line: line, width: width)
            let motion = line.revealed && !reduceMotion
            let curve = RopeCurve(width: width, sag: layout.sag, pulse: motion ? recoil : 0)
            ZStack(alignment: .topLeading) {
                Rope(curve: curve).equatable()
                    .id(motion)
                    .transaction { if !motion { $0.animation = nil } }

                if line.items.isEmpty {
                    Hint()
                        .position(x: width / 2, y: Layout.ropeY(x: width / 2, width: width) + 34)
                        .transition(.opacity)
                }

                if let x = layout.knotX {
                    Knot()
                        .modifier(RopeAttachment(curve: curve, x: x, anchorY: 0.5, offsetY: 0.5))
                        .transition(.opacity)
                }

                ForEach(layout.cards, id: \.item.id) { card in
                    PeggedView(item: card.item, line: line)
                        .frame(width: Layout.cardWidth, alignment: .top)
                        .opacity(card.opacity)
                        .animation(.easeOut(duration: 0.2), value: card.out)
                        .allowsHitTesting(!card.out)
                        .transformPreference(HitRectsKey.self) { rects in
                            if card.out { rects[card.item.id] = nil }
                        }
                        .zIndex(card.pinned ? 1 : 0)
                        // Left out of a search, a photo rises out of sight
                        // instead of falling: it is still on the line.
                        .transition(.opacity.combined(with: .offset(y: -40)))
                        .modifier(RopeAttachment(curve: curve, x: card.x, anchorY: 0, offsetY: -Layout.pinAbove))
                }
            }
            .animation(motion ? .easeInOut(duration: 0.28) : nil, value: layout.loadedIDs)
            .animation(motion ? .easeInOut(duration: 0.28) : nil, value: line.maxItems)
            .animation(motion ? .spring(response: 0.55, dampingFraction: 0.78) : nil,
                       value: layout.cards.map(\.item.id))
            .animation(.easeInOut(duration: 0.3), value: line.items.isEmpty)
            .animation(motion ? .spring(response: 0.55, dampingFraction: 0.78) : nil,
                       value: line.items.map(\.kept))
            // Tucked away, the whole line waits above the top edge and slides
            // out from under the menu bar, the way an auto-hiding Dock does.
            .offset(y: line.revealed ? 0 : -(Layout.panelHeight + 12))
            .animation(line.revealed ? .spring(response: 0.42, dampingFraction: 0.82)
                                     : .easeIn(duration: 0.22), value: line.revealed)
        }
        .onPreferenceChange(HitRectsKey.self) { rects in
            line.hitRects = rects
        }
        .onChange(of: contacts) { before, after in
            guard line.revealed, !reduceMotion else { return }
            let landed = after.attached.subtracting(before.attached).intersection(after.shown)
            let dropped = before.attached.subtracting(after.attached).intersection(before.shown)
            guard !landed.isEmpty || !dropped.isEmpty else { return }
            tremble(landed.count >= dropped.count ? 2 : -2)
        }
        .onChange(of: line.revealed) { _, shown in if !shown { stopTremble() } }
        .onChange(of: reduceMotion) { _, reduced in if reduced { stopTremble() } }
        .onDisappear(perform: stopTremble)
    }

    private func tremble(_ impulse: CGFloat) {
        guard recoil != impulse else { return }
        settle?.cancel()
        withAnimation(.easeOut(duration: 0.10)) { recoil = impulse }
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            withAnimation(.interpolatingSpring(stiffness: 150, damping: 8.5)) { recoil = 0 }
            settle = nil
        }
    }

    private func stopTremble() {
        settle?.cancel()
        settle = nil
        recoil = 0
    }
}

/// Where the line is tied: what hangs left of it is pinned and stays.
private struct Knot: View {
    var body: some View {
        ZStack {
            Ellipse()
                .fill(Color(white: 0.5))
                .frame(width: 7, height: 5.5)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            // Two short loose ends hanging from it.
            Path { p in
                p.move(to: CGPoint(x: 3.5, y: 3))
                p.addQuadCurve(to: CGPoint(x: 1.5, y: 11), control: CGPoint(x: 3.8, y: 7))
                p.move(to: CGPoint(x: 4, y: 3))
                p.addQuadCurve(to: CGPoint(x: 6.5, y: 10), control: CGPoint(x: 4.5, y: 7))
            }
            .stroke(Color(white: 0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(width: 8, height: 12)
            .offset(y: 5)
        }
        .allowsHitTesting(false)
    }
}

private struct Hint: View {
    var body: some View {
        Text(L("Take a screenshot and it will hang here"))
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }
}

/// A thin, neutral line: a mid gray core with a faint highlight and a soft
/// shadow, so it reads on light and dark backgrounds alike. It fades out at
/// both ends so it seems to come from beyond the screen.
private struct Rope: View, Equatable {
    let curve: RopeCurve

    var body: some View {
        ZStack {
            curve.stroke(Color.black.opacity(0.22), lineWidth: 1.4).offset(y: 1.2).blur(radius: 1.2)
            curve.stroke(Color(white: 0.55), lineWidth: 1.2)
            curve.stroke(Color.white.opacity(0.45), lineWidth: 0.4).offset(y: -0.35)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        )
        .allowsHitTesting(false)
    }
}

/// Sample the animated curve at the clip's animated x, so a card that
/// changes slots follows the rope throughout the move.
private struct RopeAttachment: GeometryEffect {
    var curve: RopeCurve
    var x: CGFloat
    let anchorY: CGFloat
    let offsetY: CGFloat

    var animatableData: AnimatablePair<RopeCurve.Offsets, CGFloat> {
        get { AnimatablePair(curve.animatableData, x) }
        set {
            curve.animatableData = newValue.first
            x = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: x - size.width / 2,
                                              y: curve.y(at: x) + offsetY - anchorY * size.height))
    }
}

/// While the curve rests there is no display link or animation timer.
struct RopeCurve: Shape, Equatable {
    private static let segments = 96
    let width: CGFloat
    var animatableData: Offsets { get { offsets } set { offsets = newValue } }
    private var offsets: Offsets
    private var step: CGFloat { (width + 2 * LineSag.anchorOverhang) / CGFloat(Self.segments) }

    init(width: CGFloat, sag: LineSag, pulse: CGFloat) {
        self.width = width
        let overhang = LineSag.anchorOverhang
        let span = width + 2 * overhang
        offsets = Offsets(values: (0...Self.segments).map { i in
            let x = CGFloat(i) * span / CGFloat(Self.segments) - overhang
            return sag.offset(at: x) + pulse * Layout.ropeEnvelope(x: x, width: width)
        })
    }

    /// The same cubic used by the path, evaluated at the clip's x.
    func y(at x: CGFloat) -> CGFloat {
        let base = Layout.ropeY(x: x, width: width)
        let index = (x + LineSag.anchorOverhang) / step
        guard index > 0, index < CGFloat(Self.segments) else { return base }
        let segment = Int(index)
        let t = index - CGFloat(segment), remaining = 1 - t
        let (first, second) = controls(for: segment)
        return base + remaining * remaining * (remaining * offsets.values[segment] + 3 * t * first)
                    + t * t * (3 * remaining * second + t * offsets.values[segment + 1])
    }

    private func controls(for segment: Int) -> (CGFloat, CGFloat) {
        let values = offsets.values
        func slope(at index: Int) -> CGFloat {
            let left = values[index] - values[max(0, index - 1)]
            let right = values[min(Self.segments, index + 1)] - values[index]
            if index == 0 { return right }
            if index == Self.segments { return left }
            guard left * right > 0 else { return 0 }
            return 2 * left * right / (left + right)
        }
        return (values[segment] + slope(at: segment) / 3,
                values[segment + 1] - slope(at: segment + 1) / 3)
    }

    func path(in rect: CGRect) -> Path {
        let overhang = LineSag.anchorOverhang
        let top = Layout.ropeTop
        let values = offsets.values
        var path = Path()
        path.move(to: CGPoint(x: -overhang, y: top))
        if values.allSatisfy({ $0 == 0 }) {
            // Keep the original drawing, including its ends beyond the screen.
            path.addQuadCurve(to: CGPoint(x: width + overhang, y: top),
                              control: CGPoint(x: width / 2, y: top + 2 * Layout.sag(width: width)))
            return path
        }
        for i in 0..<Self.segments {
            let x = CGFloat(i) * step - overhang, next = x + step
            let y = Layout.ropeY(x: x, width: width), nextY = Layout.ropeY(x: next, width: width)
            let middle = 2 * Layout.ropeY(x: x + step / 2, width: width) - (y + nextY) / 2
            let (first, second) = controls(for: i)
            // Each piece of the old parabola stays exact. Only the extra
            // sag is interpolated between the points sampled for animation.
            path.addCurve(to: CGPoint(x: next, y: nextY + values[i + 1]),
                          control1: CGPoint(x: x + step / 3, y: (y + 2 * middle) / 3 + first),
                          control2: CGPoint(x: next - step / 3, y: (nextY + 2 * middle) / 3 + second))
        }
        return path
    }

    struct Offsets: VectorArithmetic {
        var values: [CGFloat]

        static var zero: Self { Self(values: Array(repeating: 0, count: segments + 1)) }
        static func + (lhs: Self, rhs: Self) -> Self { Self(values: zip(lhs.values, rhs.values).map(+)) }
        static func - (lhs: Self, rhs: Self) -> Self { Self(values: zip(lhs.values, rhs.values).map(-)) }
        mutating func scale(by rhs: Double) { values = values.map { $0 * rhs } }
        var magnitudeSquared: Double { values.reduce(0) { $0 + Double($1 * $1) } }
    }
}

struct HitRectsKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
