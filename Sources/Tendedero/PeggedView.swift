import SwiftUI

/// One photo with its clothespin. All the charm lives here: it drops onto
/// the line, swings, sways with the breeze and falls when you pull it off.
struct PeggedView: View {
    let item: Pegged
    @ObservedObject var line: Line

    @State private var swing: Double = 0
    @State private var arrived = false
    @State private var hovering = false
    @State private var paperNudge = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var copied: Bool { line.copiedIDs.contains(item.id) }
    private var selected: Bool { line.selectedIDs.contains(item.id) }
    private var naming: Bool { line.namingID == item.id }
    private var nameFacesOut: Bool { item.visibleName != nil && !naming }
    private var dragging: Bool { line.draggingID == item.id }

    private var cornerSymbol: String {
        switch line.corner(of: item.id) {
        case .trash: "xmark"
        case .hide: "eye.slash"
        case .unpin: "pin.slash"
        }
    }
    private var pressed: Bool { line.pressedID == item.id }

    var body: some View {
        VStack(spacing: -12) {
            Clothespin(pinned: item.kept)
                .zIndex(1)
            // Held in your hand: a faded trace of it waits on its clip.
            card
                .saturation(item.held ? 0 : 1)
                .opacity(item.held ? 0.3 : 1)
                .animation(.easeOut(duration: 0.25), value: item.held)
        }
        .rotationEffect(.degrees(swing + item.tilt), anchor: .top)
        .offset(y: arrived ? 0 : -46)
        // The fall itself is drawn over the whole screen by CaptureFlight, so
        // the card here just steps aside at once.
        .opacity(item.falling || item.flying ? 0 : (arrived ? 1 : 0))
        .transaction { t in if item.falling { t.animation = nil } }
        .animation(.easeOut(duration: 0.16), value: item.flying)
        .onAppear(perform: arrive)
        .onChange(of: item.flying) { was, now in if was && !now { land() } }
        .onChange(of: line.gust) { _, _ in breeze() }
        .onChange(of: copied) { _, isCopied in if isCopied { nudge(3) } }
    }

    /// The photo fits inside the card area keeping its proportions, so the
    /// white border hugs it whether the screenshot is wide or tall.
    static func photoSize(for size: CGSize) -> CGSize {
        let maxW = Layout.cardWidth - 14, maxH = Layout.photoMaxHeight
        guard size.width > 0, size.height > 0 else { return CGSize(width: maxW, height: maxH) }
        let scale = min(maxW / size.width, maxH / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// The card around the photo: the photo plus the glass inset.
    static func cardSize(for size: CGSize) -> CGSize {
        let p = photoSize(for: size)
        return CGSize(width: p.width + Frame.inset * 2, height: p.height + Frame.inset * 2)
    }

    /// Distance from the top of the hanging view (the clip) to the card.
    static let cardOffsetBelowTop: CGFloat = 26 - 12

    private var photoSize: CGSize { Self.photoSize(for: item.thumb.size) }
    private var paperSize: CGSize { Layout.namePaperSize }

    private var clickLayout: CardClickLayout? {
        guard item.canHaveName, item.customName != nil else { return nil }
        return CardClickLayout(photoSize: photoSize, paperSize: paperSize, nameFacesOut: nameFacesOut)
    }

    /// A photo shows its picture. Copied text is drawn live as a sheet from
    /// Notes, so it follows the light or dark appearance.
    @ViewBuilder private var content: some View {
        if isText(item.url), let note = Note.cached(item.url) {
            NoteSheet(note: note, width: photoSize.width, height: photoSize.height)
        } else {
            Image(nsImage: item.thumb)
                .resizable()
                .interpolation(.high)
        }
    }

    private var photoFace: some View {
        content
            .frame(width: photoSize.width, height: photoSize.height)
            // Concentric corners: the photo's radius is the frame's minus the
            // inset, the way macOS rounds nested shapes.
            .clipShape(RoundedRectangle(cornerRadius: Frame.radius - Frame.inset, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Frame.radius - Frame.inset, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .overlay {
                // A recording says so with a play button over its first frame.
                if item.isRecording {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .glassFrame(circle: true)
                        .opacity(nameFacesOut ? 0 : 1)
                        .animation(.easeInOut(duration: 0.16), value: nameFacesOut)
                        .allowsHitTesting(false)
                }
            }
            .padding(Frame.inset)
            .glassFrame(cornerRadius: Frame.radius)
    }

    private var card: some View {
        let turnDuration = NamePaperMotion.turnDuration(reduceMotion: reduceMotion)
        let attachDuration = NamePaperMotion.attachDuration(reduceMotion: reduceMotion)
        return Color.clear
            .frame(width: photoSize.width, height: photoSize.height)
            .padding(Frame.inset)
            .overlay(alignment: .top) {
                SwappingFaces(photo: photoFace, name: item.customName, photoSize: photoSize,
                              paperSize: paperSize, paperNudge: paperNudge, reduceMotion: reduceMotion,
                              nameFacesOut: nameFacesOut, turn: nameFacesOut ? 1 : 0,
                              attachment: item.customName == nil ? 0 : 1)
                    .animation(item.customName == nil ? nil : reduceMotion ? .easeInOut(duration: turnDuration)
                               : .timingCurve(0.36, 0.04, 0.25, 1, duration: turnDuration), value: nameFacesOut)
                    .animation(item.customName == nil ? nil : reduceMotion ? .easeOut(duration: attachDuration)
                               : .timingCurve(0.24, 0.72, 0.28, 1, duration: attachDuration), value: item.customName != nil)
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Frame.radius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .opacity(selected || naming ? 1 : 0)
                    .animation(.easeInOut(duration: 0.16), value: naming)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(hovering ? 0.26 : 0.18), radius: hovering ? 14 : 10, y: hovering ? 8 : 5)
            // Holding presses the photo in slowly, so a long press feels like
            // it is building up to something.
            // A visible paper edge stays under the pointer as it moves off
            // the photo's own hover area.
            .scaleEffect(pressed ? 0.95 : (hovering && item.customName == nil ? 1.035 : 1), anchor: .top)
            .animation(pressed ? .easeInOut(duration: 0.45) : .spring(response: 0.3, dampingFraction: 0.6), value: pressed)
            .opacity(dragging ? 0.45 : 1)
            .overlay(alignment: .topLeading) {
                // Drawn here, clicked through GrabView, which sits on top. A
                // cross sends a file in Tendedero's folder to the Trash; for a
                // file anywhere else, or one hung by hand, it only hides it
                // from the line. A pinned photo is unpinned instead.
                Image(systemName: cornerSymbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: GrabView.crossButtonSize, height: GrabView.crossButtonSize)
                    .glassFrame(circle: true)
                    .padding(3)
                    .opacity(hovering && !dragging && !item.held ? 1 : 0)
                    .scaleEffect(hovering ? 1 : 0.6)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                let bounds = clickLayout?.inputBounds
                GrabArea(item: item, line: line, clickLayout: clickLayout)
                    .frame(width: bounds?.width, height: bounds?.height)
                    .offset(x: bounds?.minX ?? 0)
            }
            .background(alignment: .topLeading) {
                if let clickLayout, !clickLayout.paperHitRect.isEmpty {
                    let rect = clickLayout.paperHitRect
                    GeometryReader { g in
                        Color.clear.preference(key: PaperHitRectsKey.self,
                                               value: [item.id: g.frame(in: .global)])
                    }
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if copied {
                    Label(L("Copied"), systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        // Wider than a narrow card rather than broken over several lines.
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassFrame(capsule: true)
                        .offset(y: 16)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: hovering)
            .animation(.easeOut(duration: 0.2), value: copied)
            .onHover { hovering = $0 }
            .background(
                GeometryReader { g in
                    Color.clear.preference(key: HitRectsKey.self,
                                           value: item.falling ? [:] : [item.id: g.frame(in: .global)])
                }
            )
    }

    private func arrive() {
        // A capture that flew in is already in place; the flight did the arriving.
        if item.flying {
            arrived = true
            return
        }
        swing = 16
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { arrived = true }
        withAnimation(.interpolatingSpring(stiffness: 46, damping: 2.6)) { swing = 0 }
    }

    /// Landing after the flight: no jump, just a small sway from rest.
    private func land() {
        nudge(2.2)
    }

    private func breeze() {
        let delay = Double.random(in: 0...0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard line.revealed else { return }
            nudge(Double.random(in: 1.6...3.4))
        }
    }

    private func nudge(_ degrees: Double) {
        guard line.revealed else { return }
        if item.customName != nil && !reduceMotion { paperNudge += 1 }
        withAnimation(.easeOut(duration: 0.3)) { swing = degrees }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.interpolatingSpring(stiffness: 38, damping: 2.4)) { swing = 0 }
        }
    }
}

/// The resting outlines of the two sheets, in coordinates measured down
/// and to the right from the outside of the card.
struct CardClickLayout {
    let photoSize: CGSize
    let paperSize: CGSize
    let nameFacesOut: Bool

    static let rearAngle = -1.35
    static let frontAngle = -1.5

    var cardSize: CGSize {
        CGSize(width: photoSize.width + 2 * Frame.inset, height: photoSize.height + 2 * Frame.inset)
    }

    // Center oversized paper under the clip in either orientation. A sheet that
    // fits behind the glass sits slightly to the right so it can still be clicked.
    private var paperExceedsFrame: Bool {
        paperSize.width >= cardSize.width || paperSize.height >= cardSize.height
    }

    var peek: CGFloat { paperExceedsFrame ? 0 : (cardSize.width - paperSize.width) / 2 + 4.6 }
    var rearTop: CGFloat {
        paperExceedsFrame ? frontTop : max(Frame.inset, min(9, (cardSize.height - paperSize.height) / 2))
    }
    var frontTop: CGFloat { Frame.inset + 2 }
    var rearAngle: Double { paperExceedsFrame ? Self.frontAngle : Self.rearAngle }

    var inputBounds: CGRect {
        CGRect(origin: .zero, size: cardSize).union(paperHitRect)
    }

    var paperHitRect: CGRect {
        let angle = (nameFacesOut ? Self.frontAngle : rearAngle) * .pi / 180
        let centerX = cardSize.width / 2 + (nameFacesOut ? 0 : peek) - sin(angle) * paperSize.height / 2
        let centerY = (nameFacesOut ? frontTop : rearTop) + cos(angle) * paperSize.height / 2
        let width = cos(angle) * paperSize.width + abs(sin(angle)) * paperSize.height
        let height = cos(angle) * paperSize.height + abs(sin(angle)) * paperSize.width
        return CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
            .insetBy(dx: -3, dy: -2)
    }

    func contains(_ point: CGPoint) -> Bool {
        CGRect(origin: .zero, size: cardSize).contains(point) || paperContains(point)
    }

    func copiesName(at point: CGPoint) -> Bool {
        guard paperContains(point) else { return false }
        if nameFacesOut { return true }
        // The glass rim is part of the original card and covers the paper too.
        let photo = CGRect(origin: .zero, size: cardSize)
        let radius = Frame.radius
        return !CGPath(roundedRect: photo, cornerWidth: radius, cornerHeight: radius, transform: nil).contains(point)
    }

    private func paperContains(_ point: CGPoint) -> Bool {
        let angle = (nameFacesOut ? Self.frontAngle : rearAngle) * .pi / 180
        let x = point.x - cardSize.width / 2 - (nameFacesOut ? 0 : peek)
        let y = point.y - (nameFacesOut ? frontTop : rearTop)
        let local = CGPoint(x: cos(angle) * x + sin(angle) * y + paperSize.width / 2,
                            y: -sin(angle) * x + cos(angle) * y)
        let radius = min(4, min(paperSize.width, paperSize.height) / 4)
        let paper = CGPath(roundedRect: CGRect(origin: .zero, size: paperSize), cornerWidth: radius,
                           cornerHeight: radius, transform: nil)
        return paper.contains(local)
    }
}

enum NamePaperMotion {
    static func turnDuration(reduceMotion: Bool) -> TimeInterval { reduceMotion ? 0.14 : 0.44 }
    static func attachDuration(reduceMotion: Bool) -> TimeInterval { reduceMotion ? 0.16 : 0.36 }
}

/// Both layers pull apart and change depth while they're clear of one another.
private struct SwappingFaces<Photo: View>: View, Animatable {
    let photo: Photo
    let name: String?
    let photoSize: CGSize
    let paperSize: CGSize
    let paperNudge: Int
    let reduceMotion: Bool
    let nameFacesOut: Bool
    var turn: Double
    var attachment: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(turn, attachment) }
        set { (turn, attachment) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let attached = min(1, max(0, attachment))
        let isAttachingInFront = name != nil && nameFacesOut && attached < 1
        let phase = isAttachingInFront ? 1 : min(1, max(0, turn))
        let spread = sin(.pi * phase)
        let scale = 1 - 0.10 * spread
        let layout = CardClickLayout(photoSize: photoSize, paperSize: paperSize, nameFacesOut: false)
        let travel = (layout.cardSize.width + paperSize.width) * 0.235 * spread
        let tuck = name == nil ? 0 : 18 * (1 - attached)
        let paperOpacity = name == nil ? attached : min(1, attached * 5)

        ZStack(alignment: .top) {
            if reduceMotion {
                if attached > 0 {
                    paper(depth: 0)
                        .rotationEffect(.degrees(layout.rearAngle), anchor: .top)
                        .offset(x: layout.peek, y: layout.rearTop)
                        .frame(width: layout.cardSize.width, alignment: .top)
                        .opacity((1 - phase) * attached)
                }
                photo
                if attached > 0 && phase > 0 {
                    paper(depth: 1)
                        .rotationEffect(.degrees(CardClickLayout.frontAngle), anchor: .top)
                        .offset(y: layout.frontTop)
                        .frame(width: layout.cardSize.width, alignment: .top)
                        .opacity(phase * attached)
                }
            } else {
                photo
                    .scaleEffect(scale, anchor: .top)
                    .offset(x: -travel, y: 3 * spread)
                    .zIndex(phase < 0.5 ? 1 : 0)
                if attached > 0 {
                    paper(depth: phase)
                        .scaleEffect(scale, anchor: .top)
                        .rotationEffect(.degrees(layout.rearAngle
                            + (CardClickLayout.frontAngle - layout.rearAngle) * phase), anchor: .top)
                        .offset(x: layout.peek * max(0, 1 - phase * 2) + travel + tuck,
                                y: layout.rearTop + (layout.frontTop - layout.rearTop) * phase - 3 * spread + tuck / 9)
                        .frame(width: layout.cardSize.width, alignment: .top)
                        // The paper follows the card's swing with a brief, lighter rebound.
                        .keyframeAnimator(initialValue: 0.0, trigger: paperNudge) { content, angle in
                            content.rotationEffect(.degrees(angle), anchor: .top)
                        } keyframes: { _ in
                            LinearKeyframe(0, duration: 0.09)
                            CubicKeyframe(1.8, duration: 0.16)
                            CubicKeyframe(-0.9, duration: 0.22)
                            CubicKeyframe(0, duration: 0.24)
                        }
                        .opacity(paperOpacity)
                        .zIndex(phase < 0.5 ? 0 : 1)
                }
            }
        }
        .frame(width: layout.cardSize.width, height: layout.cardSize.height, alignment: .top)
    }

    private func paper(depth: Double) -> some View {
        NameSheet(name: name, size: paperSize, depth: depth)
            .accessibilityHidden(name == nil || turn < 0.5)
    }
}

/// A small white sheet with a faint adhesive strip at the clip.
struct NameSheet: View {
    let name: String?
    let size: CGSize
    let depth: Double

    var body: some View {
        let fontSize = min(16, max(10, min(size.width * 0.24, size.height * 0.58)))
        let horizontal = min(11, size.width * 0.13)
        let vertical = min(10, size.height * 0.12)
        let lines = max(1, Int((size.height - vertical * 2) / (fontSize * 1.25)))
        let paper = RoundedRectangle(cornerRadius: min(4, min(size.width, size.height) / 4), style: .continuous)

        paper.fill(LinearGradient(colors: [.white, Color(red: 0.972, green: 0.969, blue: 0.954)],
                                  startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.16 + 0.11 * depth), radius: 1.7 + 1.3 * depth, x: 1, y: 2)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.black.opacity(0.037))
                    .frame(height: min(9, size.height * 0.13))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipShape(paper)
            }
            .overlay {
                if let name {
                    Text(verbatim: name)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(Color(red: 0.18, green: 0.17, blue: 0.15))
                        .multilineTextAlignment(.center)
                        .lineLimit(lines)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, horizontal)
                        .padding(.vertical, vertical)
                }
            }
    }
}

enum Frame {
    static let radius: CGFloat = 16
    static let inset: CGFloat = 4
}

extension View {
    /// A crisp glass: the system's blurred material with a thin specular
    /// edge, lit from above. No refraction, so the background stays sharp
    /// around the frame instead of bending like gel.
    func glassFrame(cornerRadius: CGFloat = 0, circle: Bool = false, capsule: Bool = false) -> some View {
        let shape: AnyShape = circle ? AnyShape(Circle())
            : capsule ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        return background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
            )
            .overlay(shape.stroke(Color.black.opacity(0.10), lineWidth: 0.5).padding(-0.5))
    }
}

/// A minimal aluminium clip: a brushed metal pill with a slot where it
/// grips the line, and a soft shadow so it reads on any background.
struct Clothespin: View {
    /// Silver for what comes and goes, space grey for what you pinned, the
    /// way Macs come in both: what stays on the line reads at a glance.
    var pinned = false

    private let metal = LinearGradient(
        stops: [
            .init(color: Color(white: 0.70), location: 0),
            .init(color: Color(white: 0.93), location: 0.35),
            .init(color: Color(white: 0.82), location: 0.65),
            .init(color: Color(white: 0.62), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    private let spaceGrey = LinearGradient(
        stops: [
            .init(color: Color(white: 0.30), location: 0),
            .init(color: Color(white: 0.47), location: 0.35),
            .init(color: Color(white: 0.38), location: 0.65),
            .init(color: Color(white: 0.24), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(pinned ? spaceGrey : metal)
            .frame(width: 9, height: 26)
            .overlay(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(pinned ? 0.45 : 0.9), Color.black.opacity(0.18)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.6)
            )
            .overlay(alignment: .top) {
                // The slot the line passes through.
                Capsule()
                    .fill(Color.black.opacity(pinned ? 0.55 : 0.32))
                    .frame(width: 5, height: 1.4)
                    .padding(.top, 8.5)
            }
            .shadow(color: .black.opacity(0.30), radius: 2, y: 1.5)
            .allowsHitTesting(false)
    }
}
