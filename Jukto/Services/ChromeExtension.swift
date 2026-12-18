import AppKit

/// "Add to Chrome" in the footer: puts the Jukto browser extension (bundled from browser-extension/chrome)
/// into Chrome. Chrome lets only its Web Store install extensions by itself, so until Jukto is published there,
/// this copies the extension to Application Support, opens Chrome's Extensions page, shows the folder in Finder
/// and explains the two clicks left (Developer mode → Load unpacked, or drag the folder onto the page).
@MainActor
enum ChromeExtension {
    /// Set once the extension is on the Chrome Web Store: the button then simply opens its page ("Add to Chrome").
    static let webStoreURL: URL? = nil

    /// The look of the Jukto tag above videos, chosen in Settings → Chrome extension (only there).
    enum Look: String, CaseIterable, Identifiable {
        case glass, light, tab
        var id: String { rawValue }
        var title: String {
            switch self { case .glass: "Glass (dark)"; case .light: "Light"; case .tab: "Tab" }
        }
    }
    static let lookKey = "chromeExtensionLook"
    static var look: Look { Look(rawValue: UserDefaults.standard.string(forKey: lookKey) ?? "") ?? .glass }

    /// The extension reads `jukto-settings.json` from its own folder (Chrome reads an unpacked extension's files from
    /// disk), so writing it there is how Jukto's settings reach the extension.
    static func writeSettings() {
        guard FileManager.default.fileExists(atPath: installFolder.path) else { return }
        // look of the tag, and the token + port of Jukto's local bridge (BrowserBridge)
        var settings: [String: Any] = ["buttonStyle": look.rawValue, "token": BrowserBridge.token]
        if let p = BrowserBridge.port { settings["port"] = Int(p) }
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8).map({ $0 + "\n" }) else { return }
        try? json.data(using: .utf8)?.write(to: installFolder.appendingPathComponent("jukto-settings.json"), options: .atomic)
    }

    /// Chromium browsers, most common first: the first one installed is used.
    private static let browsers = [
        "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium", "com.google.Chrome.canary"
    ]

    private static var bundled: URL? { Bundle.main.url(forResource: "chrome", withExtension: nil) }

    static var installFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Jukto/Jukto Chrome Extension", isDirectory: true)
    }

    static var browserURL: URL? {
        for id in browsers { if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return u } }
        return nil
    }

    private static func version(_ folder: URL) -> String? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return j["version"] as? String
    }

    /// Copies the bundled extension to the install folder (replacing an older copy).
    @discardableResult
    private static func copy() -> Bool {
        guard let src = bundled else { return false }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: installFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: installFolder.path) { try fm.removeItem(at: installFolder) }
            try fm.copyItem(at: src, to: installFolder)
            writeSettings()
            return true
        } catch {
            JuktoLog.record("chrome", "copy failed: \(error.localizedDescription)")
            return false
        }
    }

    /// On launch: a Jukto update also brings a newer extension; Chrome reads the folder again when it restarts.
    static func refreshIfInstalled() {
        guard let src = bundled, FileManager.default.fileExists(atPath: installFolder.path),
              version(src) != version(installFolder) else { return }
        copy()
    }

    static func install() {
        if let store = webStoreURL {
            if let b = browserURL {
                NSWorkspace.shared.open([store], withApplicationAt: b, configuration: NSWorkspace.OpenConfiguration())
            } else { NSWorkspace.shared.open(store) }
            return
        }
        guard copy() else {
            alert("Couldn't prepare the extension", "Jukto couldn't copy it to \(installFolder.path).")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(installFolder.path, forType: .string)
        AppState.shared.monitor.markHandled()

        guard let browser = browserURL else {
            NSWorkspace.shared.activateFileViewerSelecting([installFolder])
            alert("Chrome isn't installed",
                  "Install Google Chrome (or Brave, Edge, Arc, Vivaldi), then press Add to Chrome again. " +
                  "The extension is ready in the folder shown in Finder.")
            return
        }
        let name = FileManager.default.displayName(atPath: browser.path).replacingOccurrences(of: ".app", with: "")
        let ok = alert("Add Jukto to \(name)",
              """
              Jukto will open \(name)'s Extensions page and show the "Jukto Chrome Extension" folder in Finder.

              1. Turn on Developer mode (top right of the Extensions page).
              2. Drag the folder from Finder onto the page — or press Load unpacked and choose it \
              (its path is copied: press ⌘⇧G, then ⌘V).
              3. The first time you use the Jukto button, allow \(name) to open Jukto.

              A Jukto button then appears on every video that plays.
              """, button: "Open \(name)", cancel: true)
        guard ok else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let page = URL(string: "chrome://extensions/") {
            NSWorkspace.shared.open([page], withApplicationAt: browser, configuration: cfg)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSWorkspace.shared.activateFileViewerSelecting([installFolder])
        }
    }

    @discardableResult
    private static func alert(_ title: String, _ text: String, button: String = "OK", cancel: Bool = false) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.icon = NSApp.applicationIconImage
        a.addButton(withTitle: button)
        if cancel { a.addButton(withTitle: "Cancel") }
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }
}
