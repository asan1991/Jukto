import SwiftUI
import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    let main = MainViewModel()
    let downloads = DownloadViewModel()
    let monitor = ClipboardMonitor()
    let updates = UpdateService()
    let auth = AuthCoordinator()
    private var bag = Set<AnyCancellable>()

    private init() {
        UserDefaults.standard.set("glass", forKey: JuktoConstants.Keys.themeStyle)   // 1.4: only the design's two glass themes
        UserDefaults.standard.register(defaults: [
            JuktoConstants.Keys.clipboardMonitoring: true,
            JuktoConstants.Keys.autoAnalyze: true,
            JuktoConstants.Keys.resumeOnLaunch: true,
            JuktoConstants.Keys.appearance: "dark",          // black, 95% opaque; light stays one click away
            UpdateService.autoDownloadKey: false,            // off by default: Jukto connects to nothing on its own
            JuktoConstants.Keys.textScale: 1.0,
            JuktoConstants.Keys.downloadThreads: JuktoConstants.defaultDownloadThreads,
            JuktoConstants.Keys.defaultResolution: Resolution.best.rawValue
        ])
        monitor.$detectedURL.compactMap { $0 }
            .sink { [weak self] in self?.main.receiveClipboard($0) }.store(in: &bag)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in self?.syncMonitor(); self?.applyAppearance() }.store(in: &bag)

        downloads.onItemCompleted = { item in
            CompletionFeedback.play()
            CompletionFeedback.notify(title: item.metadata.title)
            StatusBarController.shared.celebrate()
        }

        // After a successful sign-in: retry the analysis and any downloads that were waiting for it.
        auth.onLoggedIn = { [weak self] platform in
            guard let self else { return }
            if self.main.metadata == nil,
               !self.main.urlText.trimmingCharacters(in: .whitespaces).isEmpty { self.main.analyze() }
            self.downloads.retryAuthFailed(platform)
        }
        syncMonitor()
        applyAppearance()
        updates.startBackgroundUpdates()      // does nothing unless Settings → Updates → background updates is on
    }

    /// Light / dark theme chosen with the day-night switch ("system" follows macOS).
    private func applyAppearance() {
        let mode = UserDefaults.standard.string(forKey: JuktoConstants.Keys.appearance) ?? "system"
        let target: NSAppearance? = mode == "light" ? NSAppearance(named: .aqua) : mode == "dark" ? NSAppearance(named: .darkAqua) : nil
        if NSApplication.shared.appearance?.name != target?.name { NSApplication.shared.appearance = target }
    }

    private func syncMonitor() {
        if UserDefaults.standard.bool(forKey: JuktoConstants.Keys.clipboardMonitoring) { monitor.start() } else { monitor.stop() }
    }
}

/// Opens the "About Jukto" window from anywhere (menus, Settings, AppKit code).
enum AboutWindow {
    static let id = "about"
    @MainActor static var opener: OpenWindowAction?
    @MainActor static func show() {
        NSApp.activate(ignoringOtherApps: true)
        opener?(id: id)          // a Window scene is single: this brings the open one to the front
    }
}

enum MainWindow {
    @MainActor static func hide() {
        NSApp.windows.first { $0.identifier?.rawValue == JuktoConstants.mainWindowIdentifier }?.orderOut(nil)
    }
    @MainActor static func show() {
        NSApp.activate(ignoringOtherApps: true)
        let win = NSApp.windows.first { $0.identifier?.rawValue == JuktoConstants.mainWindowIdentifier }
        win?.makeKeyAndOrderFront(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        ComponentStore.resetIfAppUpdated()
        MainActor.assumeIsolated { BrowserLink.install() }     // jukto:// links from the browser extension
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            let state = AppState.shared
            StatusBarController.shared.install(state: state)
            state.downloads.resumePending()          // continue what was not finished last time
            DesignPreview.fill(state)                // does nothing unless Jukto was started for a photograph
            AppInstaller.rearmLeftover()             // an update downloaded last time but not yet installed
            ChromeExtension.refreshIfInstalled()     // a newer extension came with this Jukto
            BrowserBridge.start()                    // clicks in the browser reach Jukto directly (127.0.0.1)
            WarmYTDLP.shared.prepare(.analyze, after: 0.5)   // the first link won't wait for yt-dlp to start
            let saveDir = state.main.saveDirectory
            DispatchQueue.global(qos: .utility).async { YTDLPService.removeStaleLeftovers(in: saveDir) }
            // ⌘= (the unshifted "+" key) also enlarges; ⌘+ / ⌘− / ⌘0 are in the View menu.
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                if e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                   e.charactersIgnoringModifiers == "=" { MainActor.assumeIsolated { JuktoZoom.zoomIn() }; return nil }
                return e
            }
            // No automatic update check — yt-dlp/ffmpeg are only checked when the person asks
            // (clicking the version text, or the Settings button), to keep launch fast and quiet.
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { WarmYTDLP.shared.appBecameActive() }
    func applicationDidResignActive(_ notification: Notification) { WarmYTDLP.shared.appResignedActive() }

    func applicationWillTerminate(_ notification: Notification) {
        WarmYTDLP.shared.close()
        MainActor.assumeIsolated { AppState.shared.downloads.prepareForQuit() }
        AppInstaller.runIfArmed()          // a downloaded update replaces the app now that it quits
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in MainWindow.show() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct JuktoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    init() { JuktoFonts.register() }

    var body: some Scene {
        Window(JuktoConstants.appName, id: JuktoConstants.mainWindowID) {
            ZoomContainer {
                ContentView()
                    .environmentObject(state.main)
                    .environmentObject(state.downloads)
                    .environmentObject(state.updates)
                    .environmentObject(state.monitor)
                    .environmentObject(state.auth)
                    .environmentObject(state)
                    .font(.jukto(13))
            }
            .ignoresSafeArea()                  // the picture goes up to the window's edge, under the title bar
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1000, height: 720)  // wide by default: every option fits on one line
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("About Jukto")) { AboutWindow.show() }
            }
            CommandGroup(replacing: .help) {
                Button(L("Report a Problem…")) { ReportWindow.show() }
                Button(L("Jukto on GitHub")) { NSWorkspace.shared.open(JuktoConstants.githubURL) }
            }
            CommandGroup(replacing: .newItem) {
                Button(L("Paste & Analyze Link")) { state.main.paste(analyze: true); MainWindow.show() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button(L("Increase Text Size")) { JuktoZoom.zoomIn() }.keyboardShortcut("+", modifiers: .command)
                Button(L("Decrease Text Size")) { JuktoZoom.zoomOut() }.keyboardShortcut("-", modifiers: .command)
                Button(L("Actual Text Size")) { JuktoZoom.reset() }.keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button(L("Snap to Left Half")) { JuktoZoom.snap(.left) }.keyboardShortcut(.leftArrow, modifiers: [.control, .command])
                Button(L("Snap to Right Half")) { JuktoZoom.snap(.right) }.keyboardShortcut(.rightArrow, modifiers: [.control, .command])
                Button(L("Fill Screen")) { JuktoZoom.snap(.fill) }.keyboardShortcut(.upArrow, modifiers: [.control, .command])
                Button(L("Center Window")) { JuktoZoom.snap(.center) }.keyboardShortcut(.downArrow, modifiers: [.control, .command])
            }
        }

        Window(L("Report a Problem"), id: ReportWindow.id) {
            ReportProblemView().navigationTitle(L("Report a Problem")).font(.jukto(13)).background { TranslucentWindowBackground(isMain: false) }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(L("About Jukto"), id: AboutWindow.id) {
            AboutView().environmentObject(state.updates).navigationTitle(L("About Jukto")).font(.jukto(13)).background { TranslucentWindowBackground(isMain: false) }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            SettingsView().navigationTitle(L("Jukto Settings"))
                .environmentObject(state.updates)
                .environmentObject(state.auth)
                .font(.jukto(13))
        }
    }
}
