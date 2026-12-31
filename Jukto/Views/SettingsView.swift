import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var updates: UpdateService
    @EnvironmentObject var auth: AuthCoordinator
    @AppStorage(JuktoConstants.Keys.clipboardMonitoring) private var monitorClipboard = true
    @AppStorage(JuktoConstants.Keys.autoAnalyze) private var autoAnalyze = true
    @AppStorage(JuktoConstants.Keys.defaultFormat) private var defaultFormat = OutputFormat.mp4.rawValue
    @AppStorage(JuktoConstants.Keys.defaultResolution) private var defaultResolution = Resolution.best.rawValue
    @AppStorage(CompletionFeedback.soundKey) private var completionSound = "Glass"
    @AppStorage(SessionGate.protectKey) private var protectSessions = true
    @AppStorage(JuktoConstants.Keys.resumeOnLaunch) private var resumeOnLaunch = true
    @AppStorage(JuktoConstants.Keys.textScale) private var textScale = 1.0
    @AppStorage(ReportCenter.muteKey) private var offerReportsMuted = false
    @AppStorage(MediaSupport.fixFrameRateKey) private var fixFrameRate = false
    @AppStorage(UpdateService.autoDownloadKey) private var autoDownloadUpdates = false
    @AppStorage(JuktoConstants.Keys.opaqueWindow) private var opaqueWindow = false
    @AppStorage(JuktoConstants.Keys.reduceMotion) private var reduceMotion = false
    @AppStorage(JuktoConstants.Keys.appearance) private var appearanceMode = "dark"
    @AppStorage(JuktoConstants.Keys.downloadThreads) private var downloadThreads = JuktoConstants.defaultDownloadThreads
    @AppStorage(ChromeExtension.lookKey) private var extensionLook = ChromeExtension.Look.glass.rawValue

    var body: some View {
        Form {
            Section {
                Picker(L("Language"), selection: Binding(get: { Localization.shared.language }, set: { Localization.shared.choose($0) })) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section(L("Links")) {
                Toggle(L("Watch clipboard for links"), isOn: $monitorClipboard)
                Toggle(L("Analyze links automatically"), isOn: $autoAnalyze)
            }
            Section(L("Defaults")) {
                Picker(L("Format"), selection: $defaultFormat) {
                    ForEach(OutputFormat.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker(L("Resolution"), selection: $defaultResolution) {
                    ForEach(Resolution.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle(L("Make variable frame rate constant (for video editors)"), isOn: $fixFrameRate)
                Text(MediaSupport.playsAV1
                     ? L("Downloads are saved ready to play in Finder and QuickTime (H.264, HEVC or AV1 — this Mac plays AV1), with no conversion.")
                     : L("Downloads are saved ready to play in Finder and QuickTime (H.264 or HEVC), with no conversion. Only 1440p and above from sites that offer them just as VP9 / AV1 (like YouTube) still need converting on this Mac."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section(L("Speed")) {
                LabeledContent(L("Parallel connections")) {
                    HStack {
                        Slider(value: Binding(get: { Double(min(max(downloadThreads, 1), JuktoConstants.maxDownloadThreads)) },
                                              set: { downloadThreads = Int($0.rounded()) }),
                               in: 1...Double(JuktoConstants.maxDownloadThreads), step: 1)
                            .frame(width: 150)
                        Text("\(min(max(downloadThreads, 1), JuktoConstants.maxDownloadThreads))").monospacedDigit().frame(width: 28, alignment: .trailing)
                    }
                }
                Text(L("Each download is fetched in pieces over this many connections at once (up to 30). YouTube videos are split into 10 MB pieces; other sites use their own stream pieces. If a site answers \"too many requests\", Jukto continues that download with 4 connections."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section(L("Appearance")) {
                Picker(L("Theme"), selection: Binding(
                    get: { _ = appearanceMode; return JuktoTheme.current },
                    set: { $0.apply() })) {
                    ForEach(JuktoTheme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent(L("Text size")) {
                    HStack {
                        Slider(value: Binding(get: { JuktoZoom.clamp(textScale) }, set: { JuktoZoom.set($0) }),
                               in: JuktoZoom.minScale...JuktoZoom.maxScale, step: JuktoZoom.step)
                            .frame(width: 150)
                        Text("\(Int((JuktoZoom.clamp(textScale) * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Text(L("Also ⌘+ and ⌘− (⌘0 resets).")).font(.jukto(11)).foregroundStyle(.secondary)
                Toggle(L("Turn off transparency (solid window)"), isOn: $opaqueWindow)
                Toggle(L("Turn off animations (light under the pointer, button glints)"), isOn: $reduceMotion)
                Text(L("Both also follow System Settings → Accessibility → Display (Reduce transparency, Reduce motion)."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section(L("Chrome extension")) {
                Picker(L("Jukto tag above videos"), selection: $extensionLook) {
                    ForEach(ChromeExtension.Look.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: extensionLook) { _, _ in ChromeExtension.writeSettings() }
                Text(L("Glass and Light open a menu under the tag; Tab is a blue tab on the video's top edge with the choices beside it. Chrome shows the new look on the next page you open."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
                Button(L("Add to Chrome…")) { ChromeExtension.install() }
            }
            Section(L("General")) {
                Toggle(L("Continue unfinished downloads when Jukto opens"), isOn: $resumeOnLaunch)
                Toggle(L("Offer to send a report after a crash"), isOn: Binding(
                    get: { !offerReportsMuted }, set: { offerReportsMuted = !$0 }))
                Button(L("Report a Problem…")) { ReportWindow.show() }
            }
            Section(L("Notifications")) {
                Picker(L("Completion sound"), selection: $completionSound) {
                    Text(L("None|sound")).tag("None")
                    ForEach(CompletionFeedback.availableSounds, id: \.self) { Text($0).tag($0) }
                }
                Button(L("Preview sound")) { CompletionFeedback.play() }
            }
            Section(L("Accounts")) {
                ForEach(Platform.allCases.filter(\.supportsLogin)) { p in
                    HStack {
                        Label(p.displayName, systemImage: p.symbol)
                        Spacer()
                        if auth.isSignedIn(p) {
                            Text(auth.accountLabel(p) ?? L("Signed in")).font(.jukto(11)).foregroundStyle(Color.juktoSuccess)
                            if protectSessions { Image(systemName: "touchid").foregroundStyle(.secondary).help(L("Unlocked with Touch ID")) }
                            Button(L("Sign out")) { auth.signOut(p) }
                        } else {
                            Button(L("Sign in…")) { auth.requestLogin(p); MainWindow.show() }
                        }
                    }
                }
                Toggle(L("Unlock saved sign-ins with Touch ID"), isOn: $protectSessions)
                    .onChange(of: protectSessions) { _, _ in Task { await SessionGate.shared.lockAll() } }
                Text(L("Sessions are stored encrypted in your Keychain, on this Mac only. Jukto never sees or stores your password. With Touch ID on, a saved sign-in is used only after you confirm it (once until Jukto quits, the Mac locks or 30 minutes pass); signing in to a different account always goes through the website."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section(L("Updates")) {
                Toggle(L("Download and install new versions in the background"), isOn: $autoDownloadUpdates)
                    .onChange(of: autoDownloadUpdates) { _, _ in updates.startBackgroundUpdates() }
                Text(L("Off by default: Jukto then makes no connection of its own — it checks for a new version only when you click its version in the footer or in About. Usually only a small update is downloaded (the app without the unchanged yt-dlp, ffmpeg and deno). It is checked and put in place quietly; the new version opens the next time Jukto starts, or press Restart Now."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section(L("Components")) {
                LabeledContent("yt-dlp", value: updates.currentVersion ?? "—")
                LabeledContent("ffmpeg", value: updates.ffmpegVersion ?? "—")
                HStack {
                    Button(L("Check for Updates")) { Task { await updates.check(silent: false) } }
                        .disabled(updates.isChecking || updates.isUpdating)
                    Button(L("Update Now")) { Task { await updates.updateAll() } }
                        .disabled(!updates.updateAvailable || updates.isUpdating)
                }
                if let e = updates.errorMessage { Text(e).font(.jukto(11)).foregroundStyle(Color.juktoCoral) }
                Text(L("Updates are downloaded over HTTPS, checked against the publisher's SHA-256 and self-tested before use."))
                    .font(.jukto(11)).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Jukto", value: "v\(JuktoConstants.appVersion)")
                LabeledContent(L("Made by"), value: JuktoConstants.author)
                HStack {
                    Button(L("About Jukto…")) { AboutWindow.show() }
                    Link("GitHub", destination: JuktoConstants.githubURL)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 800)
    }
}
