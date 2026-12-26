import SwiftUI

struct ContentView: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var downloads: DownloadViewModel
    @EnvironmentObject var auth: AuthCoordinator
    @EnvironmentObject var updates: UpdateService
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 760
            VStack(spacing: 0) {
                StageView(narrow: narrow)
                if let md = main.metadata {
                    VStack(spacing: narrow ? 12 : 16) {
                        if main.isTrimming, let d = md.duration {
                            TrimStrip(metadata: md, duration: d, narrow: narrow)
                                .transition(.opacity)
                                .zIndex(1)
                        }
                        OptionsBar()
                    }
                    .padding(.horizontal, narrow ? 16 : 24).padding(.vertical, narrow ? 12 : 16)
                    .transition(.opacity)
                    .zIndex(1)                     // the frame above a dragged handle lies on the picture
                }
                ShelfView(rows: rows(geo.size.height), narrow: narrow)
                FooterView(narrow: narrow)
            }
            .animation(JuktoAnimation.pill, value: main.metadata)
            .animation(JuktoAnimation.pill, value: main.isTrimming)
        }
        .foregroundStyle(Color.juktoInk)
        .tint(Color.juktoBlue)
        .background { TranslucentWindowBackground().ignoresSafeArea() }
        .sheet(item: $auth.request) { platform in
            LoginSheet(platform: platform)
        }
        .sheet(item: $main.captureRequest) { req in
            CaptureSheet(url: req.url, choosing: req.choosing,
                         onPick: { md in main.useSniffed(md) },
                         onPage: { u, fallback in
                             main.urlText = u.absoluteString
                             main.analyze(userInitiated: true, fallback: fallback)
                         })
        }
        .overlay { ToastOverlay() }
        .onAppear {
            AboutWindow.opener = openWindow
            ReportWindow.opener = openWindow
            // Offer to send the crash report if Jukto crashed last time (asked once per crash, never sent on its own).
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { ReportWindow.offerAfterCrashIfNeeded() }
        }
    }

    /// Rows of the downloads list that fit without taking the picture's place.
    private func rows(_ height: CGFloat) -> Int {
        let free = height - (main.metadata == nil ? 420 : 560)
        return max(height < 480 ? 0 : 1, Int(free / ShelfView.rowHeight))
    }
}
