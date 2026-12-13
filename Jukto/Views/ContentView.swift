import SwiftUI

struct ContentView: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var downloads: DownloadViewModel
    @EnvironmentObject var auth: AuthCoordinator
    @EnvironmentObject var updates: UpdateService
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    UpdateBannerView()
                    URLInputView()

                    if let md = main.metadata {
                        VideoPreviewView(metadata: md)
                        FormatPickerView(options: $main.options, duration: md.duration, maxHeight: md.maxHeight,
                                         subtitleTracks: md.subtitleTracks, audioLanguages: md.audioLanguages)
                        if main.options.clipEnabled, let d = md.duration, d > 0 {
                            ClipRangeView(start: $main.options.clipStart, end: $main.options.clipEnd, duration: d)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                        DownloadSection()
                    } else if let err = main.errorMessage {
                        GlassCard(radius: JuktoConstants.smallRadius) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout).foregroundStyle(Color.juktoCoral)
                                    .textSelection(.enabled)
                                if main.canCapture, let u = main.lastURL {
                                    Button { main.captureRequest = CaptureRequest(url: u) } label: {
                                        Label("Find the video on the page…", systemImage: "scope")
                                    }
                                    .buttonStyle(PillButtonStyle(prominent: true))
                                }
                            }
                        }
                    }

                    DownloadListView()
                }
                .padding(.horizontal, 24).padding(.top, 38).padding(.bottom, 18)
                .animation(JuktoAnimation.pill, value: main.metadata)
                .animation(JuktoAnimation.pill, value: main.options.clipEnabled)
            }
            StatusBarView()
        }
        .frame(minWidth: JuktoZoom.minWidth, minHeight: JuktoZoom.minHeight)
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

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.35, green: 0.62, blue: 1.0), Color.accentColor],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 34, height: 34)
                .overlay(Image(systemName: "play.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white))
                .shadow(color: Color.accentColor.opacity(0.35), radius: 6, y: 2)
            Text("Jukto").font(.system(size: 24, weight: .semibold))
            Spacer()
            DayNightToggle()
        }
    }
}
