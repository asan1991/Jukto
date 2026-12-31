import SwiftUI

/// The picture that fills the top of the window: the video's cover with its title on it, or what is going on
/// instead (a place for a link, a page being read, a link that didn't work).
struct StageView: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var updates: UpdateService
    var narrow: Bool

    /// Everything but the empty stage lies on a picture (or its dark backing), in both themes.
    private var isEmpty: Bool { main.metadata == nil && !main.isAnalyzing && main.errorMessage == nil }

    var body: some View {
        ZStack {
            if isEmpty {
                EmptyStage(narrow: narrow).transition(.opacity)
            } else {
                Color.juktoStage
                StagePicture(candidates: pictures)
                    .overlay(Color.juktoStage.opacity(main.metadata == nil ? 0.55 : 0))
                shades
                words.padding(.horizontal, narrow ? 16 : 24).padding(.bottom, narrow ? 14 : 22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            VStack(spacing: 0) {
                HeaderBar(onPicture: !isEmpty, narrow: narrow)
                UpdateBannerView().padding(.horizontal, narrow ? 16 : 24).padding(.top, 4)
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.juktoBlue, lineWidth: 3)
                .padding(10)
                .opacity(main.isDropTargeted ? 1 : 0)
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, isEmpty ? scheme : .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .onDrop(of: [.url, .plainText], isTargeted: $main.isDropTargeted) { main.handleDrop($0) }
        .animation(JuktoAnimation.pill, value: main.isDropTargeted)
        .animation(JuktoAnimation.pill, value: main.metadata)
        .animation(JuktoAnimation.pill, value: main.isAnalyzing)
    }
    @Environment(\.colorScheme) private var scheme

    private var pictures: [URL] {
        var list = main.earlyPictures
        if let u = main.metadata?.thumbnail, !list.contains(u) { list.insert(u, at: 0) }
        return list
    }

    /// Dark towards the top and the bottom, so white words are readable on any picture.
    private var shades: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.juktoStage.opacity(0.75), Color.juktoStage.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
            Spacer(minLength: 0)
            LinearGradient(colors: [Color.juktoStage.opacity(0), Color.juktoStage.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .frame(height: narrow ? 170 : 230)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var words: some View {
        if let md = main.metadata {
            HStack(alignment: .bottom, spacing: 24) {
                VStack(alignment: .leading, spacing: narrow ? 6 : 10) {
                    Text(md.title)
                        .font(.jukto(titleSize(md.title), .bold)).tracking(-0.4)
                        .lineLimit(2).textSelection(.enabled)
                    Text(facts(md)).font(.jukto(narrow ? 13 : 14, .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                PlayButton(url: md.originalURL, site: md.platform)
            }
        } else if main.isAnalyzing {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Reading the page…")).font(.jukto(narrow ? 20 : 26, .bold)).foregroundStyle(.white)
                RunningBar().frame(height: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let error = main.errorMessage {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("This link didn't work"), systemImage: "exclamationmark.triangle.fill")
                    .font(.jukto(narrow ? 20 : 26, .bold)).foregroundStyle(.white)
                Text(Localization.shared.siteError(error)).font(.jukto(14, .medium)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(5).textSelection(.enabled)
                HStack(spacing: 10) {
                    if main.canCapture, let u = main.lastURL {
                        Button { main.captureRequest = CaptureRequest(url: u) } label: {
                            Label(L("Find the video on the page…"), systemImage: "scope")
                        }
                        .buttonStyle(BarButtonStyle(look: .on, height: JuktoBar.smallHeight))
                    }
                    Button(L("Try again")) { main.analyze(userInitiated: true) }
                        .buttonStyle(BarButtonStyle(height: JuktoBar.smallHeight))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func titleSize(_ title: String) -> CGFloat {
        if narrow { return title.count > 60 ? 18 : 22 }
        return title.count > 90 ? 22 : title.count > 50 ? 28 : 34
    }

    private func facts(_ md: VideoMetadata) -> String {
        var parts = [md.platform.displayName]
        if let u = md.uploader, !u.isEmpty { parts.append(u) }
        if let d = md.duration, d > 0 { parts.append(d.timecode) }
        if let c = md.offer.choices.first {
            let fps = c.streams.map(\.fps).max() ?? 0
            parts.append(L("up to {0}", c.label) + (fps > 30 ? ", " + L("{0} fps", fps) : ""))
        } else if let h = md.maxHeight { parts.append(L("up to {0}", qualityName(h))) }
        return parts.joined(separator: "  ·  ")
    }
}

/// The video's page, where it plays.
private struct PlayButton: View {
    let url: URL
    let site: Platform
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Image(systemName: "play.fill").font(.system(size: 19)).offset(x: 1.5)
                .foregroundStyle(Color.juktoStage)
                .frame(width: 52, height: 52)
                .background(Circle().fill(.white.opacity(0.94)))
                .contentShape(Circle())
        }
        .buttonStyle(PlainDip())
        .help(site == .unknown ? L("Play on its page") : L("Play on {0}", site.displayName))
        .accessibilityLabel(L("Play on its page"))
    }
}

struct PlainDip: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.pressDip(configuration.isPressed) }
}

/// A short light running along a line: the page is being read, there is no figure to show.
private struct RunningBar: View {
    @State private var on = false
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * 0.3
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(.white.opacity(0.18))
                Capsule(style: .continuous).fill(.white)
                    .frame(width: JuktoMotion.enabled ? w : geo.size.width)
                    .opacity(JuktoMotion.enabled ? 1 : 0.5)
                    .offset(x: JuktoMotion.enabled ? (on ? geo.size.width : -w) : 0)
            }
            .clipShape(Capsule(style: .continuous))
        }
        .onAppear {
            guard JuktoMotion.enabled else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { on = true }
        }
    }
}

// MARK: - The picture
/// The first of the candidates that exists, filling the stage. A picture taller than it is wide (Shorts, Reels,
/// stories) stands whole in the middle, over a soft enlarged copy of itself.
struct StagePicture: View {
    let candidates: [URL]
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                let picture = Image(decorative: image, scale: 1).resizable().interpolation(.high)
                if Double(image.width) / Double(max(1, image.height)) < 1.2 {
                    ZStack {
                        picture.scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                            .blur(radius: 40, opaque: true).overlay(Color.juktoStage.opacity(0.35))
                        picture.scaledToFit().frame(width: geo.size.width, height: geo.size.height)
                    }
                } else {
                    picture.scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: candidates) {
            guard !candidates.isEmpty else { image = nil; return }
            for u in candidates {
                guard let found = await PictureStore.shared.load(u, pixels: 2560), !Task.isCancelled else { continue }
                withAnimation(image == nil ? JuktoAnimation.pill : nil) { image = found }
                return
            }
            if !Task.isCancelled { image = nil }        // none of them exists: not the last video's picture either
        }
    }
}

// MARK: - Nothing yet
/// The empty stage: a viewfinder waiting for a picture.
private struct EmptyStage: View {
    @EnvironmentObject var main: MainViewModel
    var narrow: Bool

    var body: some View {
        ZStack {
            ViewfinderCorners()
                .stroke(Color.juktoSub.opacity(0.55), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .padding(.top, JuktoBar.header + (narrow ? 4 : 12))
                .padding([.horizontal, .bottom], narrow ? 18 : 28)
            VStack(spacing: 10) {
                Text(L("Paste a link to a video")).font(.jukto(narrow ? 22 : 30, .bold)).tracking(-0.4).foregroundStyle(Color.juktoInk)
                Text(L("YouTube, Instagram, TikTok, X, Reddit and hundreds of other sites. You can also drop the link here."))
                    .font(.jukto(14, .medium)).foregroundStyle(Color.juktoSub).multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                Button { main.paste(analyze: true) } label: {
                    HStack(spacing: 10) { Image(systemName: "doc.on.clipboard"); Text(L("Paste")) }
                }
                .buttonStyle(BarButtonStyle(look: .main))
                .padding(.top, 14)
            }
            .padding(.top, JuktoBar.header / 2)
            .padding(.horizontal, 36)
        }
    }
}

/// Four corner marks, like in a camera's viewfinder.
struct ViewfinderCorners: Shape {
    var arm: CGFloat = 26
    var radius: CGFloat = 12
    func path(in r: CGRect) -> Path {
        var p = Path()
        func corner(_ c: CGPoint, _ dx: CGFloat, _ dy: CGFloat) {
            p.move(to: CGPoint(x: c.x, y: c.y + dy * arm))
            p.addLine(to: CGPoint(x: c.x, y: c.y + dy * radius))
            p.addQuadCurve(to: CGPoint(x: c.x + dx * radius, y: c.y), control: c)
            p.addLine(to: CGPoint(x: c.x + dx * arm, y: c.y))
        }
        corner(CGPoint(x: r.minX, y: r.minY), 1, 1)
        corner(CGPoint(x: r.maxX, y: r.minY), -1, 1)
        corner(CGPoint(x: r.minX, y: r.maxY), 1, -1)
        corner(CGPoint(x: r.maxX, y: r.maxY), -1, -1)
        return p
    }
}

// MARK: - Logo, link, settings
struct HeaderBar: View {
    @ObservedObject private var frame = WindowState.shared
    @AppStorage(JuktoConstants.Keys.textScale) private var stored = 1.0
    var onPicture: Bool
    var narrow: Bool

    var body: some View {
        HStack(spacing: narrow ? 10 : 14) {
            // The app's own logo (kept as it is).
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            LinkField(onPicture: onPicture)
            SettingsLink { Image(systemName: "gearshape").font(.system(size: 17, weight: .medium)) }
                .buttonStyle(HeaderIconStyle())
                .help(L("Settings"))
                .accessibilityLabel(L("Settings"))
        }
        // Room for the window's red, yellow and green buttons, which don't grow with the text size.
        .padding(.leading, frame.fullScreen ? 20 : WindowState.lightsWidth / JuktoZoom.clamp(stored))
        .padding(.trailing, narrow ? 12 : 16)
        .frame(height: JuktoBar.header)
    }
}

private struct HeaderIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }
    private struct Look: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            configuration.label
                .foregroundStyle(Color.juktoInk)
                .frame(width: 44, height: 44)
                .background(shape.fill(hovering ? Color.juktoRaise : .clear))
                .contentShape(shape)
                .pressDip(configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

struct LinkField: View {
    @EnvironmentObject var main: MainViewModel
    @FocusState private var focused: Bool
    var onPicture: Bool

    /// Something typed that hasn't been read yet: the button reads it. Otherwise it pastes.
    private var typed: Bool {
        let t = main.urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && (main.lastURL == nil || URLDetector.firstURL(in: t) != main.lastURL
                              || (main.metadata == nil && main.errorMessage == nil && !main.isAnalyzing))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 10) {
            Image(systemName: "link").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.juktoSub)
            TextField(L("Video link"), text: $main.urlText, prompt: Text("https://…").foregroundStyle(Color.juktoSub))
                .textFieldStyle(.plain)
                .font(.jukto(14, .medium)).foregroundStyle(Color.juktoInk)
                .focused($focused)
                .onSubmit { main.analyze(userInitiated: true) }
            if !main.urlText.isEmpty {
                Button { main.reset() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.juktoSub)
                        .frame(width: 26, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L("Clear")).accessibilityLabel(L("Clear the link"))
            }
            Button { typed ? main.analyze(userInitiated: true) : main.paste() } label: {
                ZStack {
                    Text(typed ? L("Analyze") : L("Paste")).opacity(main.isAnalyzing ? 0 : 1)
                    if main.isAnalyzing { ProgressView().controlSize(.small) }
                }
                .font(.jukto(13, .semibold))
                .foregroundStyle(typed ? Color.white : Color.juktoInk)
                .padding(.horizontal, 14).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(typed ? Color.juktoBlue : onPicture ? Color.white.opacity(0.18) : Color.juktoRaise))
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainDip())
            .disabled(main.isAnalyzing)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 44)
        .background(shape.fill(onPicture ? Color.juktoStage.opacity(0.62) : Color.juktoRaise))
        .overlay(shape.strokeBorder(focused ? Color.juktoBlue : onPicture ? Color.white.opacity(0.2) : .clear, lineWidth: focused ? 2 : 1))
        .contentShape(shape)
        .onTapGesture { focused = true }
    }
}
