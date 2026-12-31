import SwiftUI

/// A time that can be typed: 1:23 or 83.5, Return or a click elsewhere applies it.
struct TimecodeField: View {
    let title: String
    let help: String
    let value: Double
    var alignment: TextAlignment = .leading
    var width: CGFloat = 58
    var onCommit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.plain)
            .multilineTextAlignment(alignment)
            .font(.juktoMono(15, .medium)).foregroundStyle(Color.juktoInk)
            .labelsHidden()
            .focused($focused)
            .onSubmit { commit() }
            .frame(width: width, height: 30)
            .overlay(alignment: .bottom) { Rectangle().fill(focused ? Color.juktoBlue : Color.juktoLine).frame(height: focused ? 2 : 1) }
            .help(help)
            .onAppear { text = value.preciseTimecode }
            .onChange(of: value) { _, new in if !focused { text = new.preciseTimecode } }
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        if let v = Self.parse(text) { onCommit(v) }
        text = value.preciseTimecode
        DispatchQueue.main.async { text = value.preciseTimecode }
    }

    static func parse(_ s: String) -> Double? {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for p in parts {
            guard let v = Double(p.replacingOccurrences(of: ",", with: ".")), v.isFinite, v >= 0 else { return nil }
            total = total * 60 + v
        }
        return total
    }
}

/// The video as a strip of frames with a blue frame around the part to keep. The frames are the site's own small
/// pictures along the video (YouTube has them), or the cover repeated.
struct TrimStrip: View {
    @EnvironmentObject var main: MainViewModel
    let metadata: VideoMetadata
    let duration: Double
    var narrow: Bool

    private enum Grip { case start, end, middle }
    @State private var grip: Grip?
    @State private var grabbed: (start: Double, end: Double) = (0, 0)
    @FocusState private var focus: Grip?
    private let height: CGFloat = 44
    private let handle: CGFloat = 18
    private let space = "trim"

    private var start: Double { main.options.clipStart }
    private var end: Double { main.options.clipEnd }
    private var shortest: Double { min(JuktoConstants.minClipLength, duration) }

    var body: some View {
        HStack(spacing: narrow ? 10 : 18) {
            TimecodeField(title: L("Start"), help: L("Start of the clip: type a time, or drag the blue handle"), value: start, width: fieldWidth) { setStart($0) }
            GeometryReader { geo in strip(width: geo.size.width) }.frame(height: height)
            TimecodeField(title: L("End"), help: L("End of the clip: type a time, or drag the blue handle"), value: end, alignment: .trailing, width: fieldWidth) { setEnd($0) }
        }
    }

    private var fieldWidth: CGFloat { duration >= 3600 ? 84 : 62 }
    private func setStart(_ v: Double) { main.options.clipStart = min(max(0, v), end - shortest) }
    private func setEnd(_ v: Double) { main.options.clipEnd = max(min(duration, v), start + shortest) }

    private func strip(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let a = CGFloat(start / duration) * width, b = CGFloat(end / duration) * width
        // The handles sit on the inside edges, and never cross, however short the clip.
        let left = min(max(0, a), width - 2 * handle), right = max(b, left + 2 * handle)
        return ZStack(alignment: .topLeading) {
            FrameStrip(metadata: metadata, duration: duration, count: max(3, Int((width / 78).rounded(.up))))
                .frame(width: width, height: height).clipShape(shape)
            // what will be left out
            Color.black.opacity(0.62).frame(width: left + handle / 2, height: height)
            Color.black.opacity(0.62).frame(width: max(0, width - right + handle / 2), height: height).offset(x: right - handle / 2)
            // the part to keep: drag it to move the clip as a whole
            shape.strokeBorder(Color.juktoBlue, lineWidth: 3)
                .contentShape(Rectangle())
                .frame(width: right - left, height: height).offset(x: left)
                .gesture(drag(.middle, width: width))
            knob(.start).offset(x: left).gesture(drag(.start, width: width))
            knob(.end).offset(x: right - handle).gesture(drag(.end, width: width))
            if let grip, grip != .middle {
                let t = grip == .start ? start : end
                FrameBubble(metadata: metadata, time: t)
                    .offset(x: min(max(0, CGFloat(t / duration) * width - FrameBubble.width / 2), width - FrameBubble.width),
                            y: -FrameBubble.height - 10)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(StripOnly(radius: 10))
        .coordinateSpace(name: space)
        .animation(grip == nil ? JuktoAnimation.range : nil, value: start)
        .animation(grip == nil ? JuktoAnimation.range : nil, value: end)
    }

    /// Rounds the strip but leaves the space above it free for the bubble.
    private struct StripOnly: Shape {
        let radius: CGFloat
        func path(in r: CGRect) -> Path {
            var p = Path(roundedRect: r, cornerRadius: radius, style: .continuous)
            p.addRect(CGRect(x: r.minX, y: r.minY - 200, width: r.width, height: 199))
            return p
        }
    }

    private func knob(_ g: Grip) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: g == .start ? 10 : 0, bottomLeadingRadius: g == .start ? 10 : 0,
                               bottomTrailingRadius: g == .end ? 10 : 0, topTrailingRadius: g == .end ? 10 : 0, style: .continuous)
            .fill(Color.juktoBlue)
            .overlay(Capsule().fill(focus == g ? Color.juktoStage : .white).frame(width: focus == g ? 4 : 2, height: 16))
            .frame(width: handle, height: height)
            .contentShape(Rectangle().inset(by: -6))
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: g)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                nudge(g, (press.key == .leftArrow ? -1 : 1) * (press.modifiers.contains(.shift) ? 10 : press.modifiers.contains(.option) ? 0.1 : 1))
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(g == .start ? L("Clip start") : L("Clip end"))
            .accessibilityValue((g == .start ? start : end).preciseTimecode)
            .accessibilityAdjustableAction { nudge(g, $0 == .increment ? 1 : -1) }
    }

    private func nudge(_ g: Grip, _ by: Double) { if g == .start { setStart(start + by) } else { setEnd(end + by) } }

    private func drag(_ g: Grip, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: g == .middle ? 2 : 0, coordinateSpace: .named(space))
            .onChanged { v in
                if grip != g { grip = g; grabbed = (start, end); if g != .middle { focus = g } }
                let by = Double(v.translation.width / max(1, width)) * duration
                switch g {
                case .start: setStart(grabbed.start + by)
                case .end: setEnd(grabbed.end + by)
                case .middle:
                    let length = grabbed.end - grabbed.start, s = min(max(0, grabbed.start + by), duration - length)
                    main.options.clipStart = s; main.options.clipEnd = s + length
                }
            }
            .onEnded { _ in grip = nil }
    }
}

/// `count` small pictures spread evenly over the video.
private struct FrameStrip: View {
    let metadata: VideoMetadata
    let duration: Double
    let count: Int
    @State private var frames: [Int: CGImage] = [:]
    @State private var cover: CGImage?

    private struct Key: Equatable { let board: Storyboard?; let cover: URL?; let count: Int }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                Color.juktoStage.overlay {
                    if let image = frames[i] ?? cover {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                    }
                }
                .clipped()
            }
        }
        .task(id: Key(board: metadata.offer.storyboard, cover: metadata.thumbnail, count: count)) {
            if let u = metadata.thumbnail { cover = await PictureStore.shared.load(u, pixels: 360) }
            guard let board = metadata.offer.storyboard else { frames = [:]; return }
            for i in 0..<count {
                if Task.isCancelled { return }
                if let f = await board.frame(at: (Double(i) + 0.5) / Double(count) * duration) { frames[i] = f }
            }
        }
    }
}

/// The frame at the handle, while it is being dragged.
private struct FrameBubble: View {
    static let width: CGFloat = 168, height: CGFloat = 122
    let metadata: VideoMetadata
    let time: Double
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            Color.juktoStage.overlay {
                if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill() }
            }
            .frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(time.preciseTimecode).font(.juktoMono(12, .medium)).foregroundStyle(.white)
        }
        .padding(6)
        .frame(width: Self.width, height: Self.height)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.juktoStage))
        .opacity(metadata.offer.storyboard == nil ? 0 : 1)
        .task(id: Int(time / max(0.1, metadata.offer.storyboard?.secondsPerTile ?? 1))) {
            if let f = await metadata.offer.storyboard?.frame(at: time) { image = f }
        }
    }
}

extension Storyboard {
    /// The small picture of the moment `t`, cut out of its sheet.
    @MainActor func frame(at t: Double) async -> CGImage? {
        guard let spot = tile(at: t), let sheet = await PictureStore.shared.load(sheets[spot.sheet], pixels: 4096) else { return nil }
        // The last sheet is cut to the pictures it holds: past its end, the last one stands in.
        let columnsHere = max(1, sheet.width / max(1, tileWidth)), rowsHere = max(1, sheet.height / max(1, tileHeight))
        let r = CGRect(x: min(spot.column, columnsHere - 1) * tileWidth, y: min(spot.row, rowsHere - 1) * tileHeight,
                       width: tileWidth, height: tileHeight)
        return sheet.cropping(to: r)
    }
}
