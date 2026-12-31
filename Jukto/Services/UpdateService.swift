import Foundation
import AppKit

// MARK: - Network + verification helpers
enum ComponentUpdater {
    private static let ffRepo = "https://github.com/shaka-project/static-ffmpeg-binaries"
    private static var ffArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x64"
        #endif
    }
    private static let ffTagKey = "installedFFmpegTag"

    /// Which ffmpeg build is in use: the one installed by an in-app update, else the one shipped in the app.
    static var installedFFmpegTag: String? {
        if let t = UserDefaults.standard.string(forKey: ffTagKey) { return t }
        let path = JuktoConstants.resourcesPath + "/ffmpeg-tag.txt"
        return (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func forgetInstalledFFmpegTag() { UserDefaults.standard.removeObject(forKey: ffTagKey) }

    /// Reads the tag from GitHub's /releases/latest redirect, which has no API rate limit.
    private static func latestTag(of repoURL: String) async throws -> String {
        var req = URLRequest(url: URL(string: "\(repoURL)/releases/latest")!)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 20
        req.setValue(JuktoConstants.userAgent, forHTTPHeaderField: "User-Agent")
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let url = resp.url, url.pathComponents.contains("tag"),
              let tag = url.pathComponents.last, tag != "tag", !tag.isEmpty else {
            throw JuktoError.message(L("Couldn't read the latest release version."))
        }
        return tag
    }

    // MARK: Jukto itself (GitHub Releases of JuktoConstants.appRepo)
    static var appConfigured: Bool { !JuktoConstants.appRepo.isEmpty }
    private static var appRepoURL: String { "https://github.com/\(JuktoConstants.appRepo)" }
    private static var appDMGKind: String {
        #if arch(arm64)
        return "AppleSilicon"
        #else
        return "Intel"
        #endif
    }

    /// "v1.0.2" -> "1.0.2"
    static func appVersion(fromTag tag: String) -> String { tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag }

    /// Tag of the newest published (non-draft, non-prerelease) release of Jukto.
    static func latestApp() async throws -> String {
        guard appConfigured else {
            throw JuktoError.message("Set your GitHub repository in JuktoConstants.swift (appRepo) first.")
        }
        return try await latestTag(of: appRepoURL)
    }

    /// Downloads the .dmg for this Mac's CPU and checks it against the release's published .sha256.
    /// Returns the verified file in a temporary folder.
    static func downloadApp(tag: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        guard !tag.isEmpty, tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else {
            throw JuktoError.message(L("Unexpected release name."))
        }
        let version = appVersion(fromTag: tag)
        let base = "\(appRepoURL)/releases/download/\(tag)/"
        let name = "Jukto-\(version)-\(appDMGKind).dmg"
        guard let sumsURL = URL(string: base + "Jukto-\(version).sha256"), let dmgURL = URL(string: base + name) else {
            throw JuktoError.message(L("Unexpected release name."))
        }
        // Either one file for both disk images (Jukto-<ver>.sha256) or one per image (<image>.sha256).
        var sums = (try? await fetchText(sumsURL)) ?? ""
        if !sums.contains(name), let single = URL(string: base + name + ".sha256") { sums = (try? await fetchText(single)) ?? "" }
        guard let line = sums.split(separator: "\n").first(where: { $0.contains(name) }),
              let expected = firstHex64(String(line)) else {
            throw JuktoError.message(L("The release has no checksum for {0} — download skipped.", name))
        }
        let file = try await download(dmgURL, progress: progress)
        try verify(file, expected: expected)
        let named = file.deletingLastPathComponent().appendingPathComponent(name)
        try? FileManager.default.removeItem(at: named)
        try FileManager.default.moveItem(at: file, to: named)
        return named
    }

    /// The small update: the new Jukto WITHOUT its Resources/bin folder (yt-dlp, ffmpeg, ffprobe, deno — ~90% of
    /// the size). Used only when the release's tools are byte-for-byte the ones inside this app (the release lists
    /// their SHA-256 in Jukto-<ver>-<Mac>-bin.sha256): the local copies are put into the new app, whose code signature
    /// covers them, so `codesign --verify --strict` later proves the result is exactly the published app.
    /// Returns the assembled Jukto.app (in a temporary folder), or nil when a full download is needed.
    static func downloadPatch(tag: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL? {
        guard !tag.isEmpty, tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else { return nil }
        let version = appVersion(fromTag: tag)
        let base = "\(appRepoURL)/releases/download/\(tag)/"
        let zipName = "Jukto-\(version)-\(appDMGKind)-patch.zip"
        guard let binURL = URL(string: base + "Jukto-\(version)-\(appDMGKind)-bin.sha256"),
              let sumsURL = URL(string: base + "Jukto-\(version)-patch.sha256"),
              let zipURL = URL(string: base + zipName),
              let manifest = try? await fetchText(binURL) else { return nil }

        // 1. the release's tools must be the ones this app already has
        let fm = FileManager.default
        let localBin = URL(fileURLWithPath: JuktoConstants.binPath, isDirectory: true)
        let localNames = Set(((try? fm.contentsOfDirectory(atPath: localBin.path)) ?? []).filter { !$0.hasPrefix(".") })
        var wanted: [String: String] = [:]
        for line in manifest.split(separator: "\n") {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 2, let h = firstHex64(f[0]) else { continue }
            wanted[f.last!.trimmingCharacters(in: CharacterSet(charactersIn: "*"))] = h
        }
        guard !wanted.isEmpty, Set(wanted.keys) == localNames else { return nil }
        for (name, hash) in wanted {
            guard (try? Hashing.sha256(of: localBin.appendingPathComponent(name))) == hash else { return nil }
        }

        // 2. download and check the small archive
        guard let sums = try? await fetchText(sumsURL),
              let line = sums.split(separator: "\n").first(where: { $0.contains(zipName) }),
              let expected = firstHex64(String(line)) else { return nil }
        let zip = try await download(zipURL, progress: progress)
        defer { try? fm.removeItem(at: zip) }
        try verify(zip, expected: expected)

        // 3. unpack and put this app's (identical) tools in
        let dir = fm.temporaryDirectory.appendingPathComponent("jukto-patch-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = dir.appendingPathComponent("\(JuktoConstants.appName).app")
        guard try await runProcess("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path]) == 0,
              fm.fileExists(atPath: app.path),
              try await runProcess("/usr/bin/ditto", [localBin.path, app.appendingPathComponent("Contents/Resources/bin").path]) == 0
        else { try? fm.removeItem(at: dir); return nil }
        return app
    }

    /// Puts a downloaded disk image in Downloads and opens it (the manual way, when Jukto can't replace itself).
    static func revealInDownloads(_ dmg: URL) throws -> URL {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let dest = dir.appendingPathComponent(dmg.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: dmg, to: dest)
        return dest
    }

    static func latestYTDLP() async throws -> String { try await latestTag(of: "https://github.com/\(JuktoConstants.ytdlpRepo)") }
    static func latestFFmpeg() async throws -> String { try await latestTag(of: ffRepo) }

    private static func fetchText(_ url: URL) async throws -> String {
        guard url.scheme == "https" else { throw JuktoError.message(L("Refusing non-HTTPS download.")) }
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw JuktoError.message(L("Couldn't fetch release information.")) }
        return String(decoding: data, as: UTF8.self)
    }

    private static func download(_ url: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        guard url.scheme == "https" else { throw JuktoError.message(L("Refusing non-HTTPS download.")) }
        let (tmp, resp) = try await URLSession.shared.download(from: url, delegate: progress.map(DownloadProgress.init))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw JuktoError.message(L("Download failed.")) }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("jukto-dl-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    private static func verify(_ file: URL, expected: String) throws {
        guard try Hashing.sha256(of: file) == expected.lowercased() else {
            try? FileManager.default.removeItem(at: file)
            throw JuktoError.message(L("Checksum mismatch — update aborted for your safety."))
        }
    }

    private static func firstHex64(_ text: String) -> String? {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
            .map(String.init).first { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }?.lowercased()
    }

    /// GitHub lists a SHA-256 next to every release asset on the release page.
    private static func githubDigest(in html: String, asset: String) -> String? {
        let pattern = "/" + NSRegularExpression.escapedPattern(for: asset) + "\"[\\s\\S]{0,1500}?sha256:([0-9a-f]{64})"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: html) else { return nil }
        return String(html[r])
    }

    static func updateYTDLP() async throws {
        let tag = try await latestYTDLP()
        let base = "https://github.com/\(JuktoConstants.ytdlpRepo)/releases/download/\(tag)/"
        let sums = try await fetchText(URL(string: base + "SHA2-256SUMS")!)
        guard let line = sums.split(separator: "\n").first(where: { $0.hasSuffix("yt-dlp_macos") }),
              let expected = firstHex64(String(line)) else {
            throw JuktoError.message(L("No published checksum for yt-dlp — update skipped."))
        }
        let file = try await download(URL(string: base + "yt-dlp_macos")!)
        try verify(file, expected: expected)
        try await ComponentStore.install(file, name: "yt-dlp", signIfNeeded: true)

        let out = LockedLines()
        let code = try await runProcess(ComponentStore.binDir.appendingPathComponent("yt-dlp").path, ["--version"],
                                        onOut: { out.append($0) })
        guard code == 0, out.lines.first != nil else {
            ComponentStore.remove("yt-dlp")
            throw JuktoError.message(L("The new {0} failed its self-test and was discarded.", "yt-dlp"))
        }
    }

    static func updateFFmpeg() async throws {
        let tag = try await latestFFmpeg()
        let html = try await fetchText(URL(string: "\(ffRepo)/releases/expanded_assets/\(tag)")!)
        for name in ["ffmpeg", "ffprobe"] {
            let asset = "\(name)-osx-\(ffArch)"
            guard let expected = githubDigest(in: html, asset: asset) else {
                throw JuktoError.message(L("No published checksum for {0} — update skipped.", asset))
            }
            let file = try await download(URL(string: "\(ffRepo)/releases/download/\(tag)/\(asset)")!)
            try verify(file, expected: expected)
            try await ComponentStore.install(file, name: name, signIfNeeded: true)   // signs, hashes, stores record

            // Self-test the installed (now signed) binary; discard it if it doesn't run.
            let test = try await runProcess(ComponentStore.binDir.appendingPathComponent(name).path, ["-version"])
            guard test == 0 else {
                ComponentStore.remove(name)
                throw JuktoError.message(L("The new {0} failed its self-test and was discarded.", name))
            }
        }
        UserDefaults.standard.set(tag, forKey: ffTagKey)
    }
}

// MARK: - Observable service
@MainActor
final class UpdateService: ObservableObject {
    @Published var currentVersion: String?     // yt-dlp
    @Published var latestVersion: String?
    @Published var ffmpegVersion: String?
    @Published var latestFFmpeg: String?
    @Published var latestAppTag: String?       // newest Jukto release on GitHub
    private var downloadedAppTag: String?      // already downloaded this session
    /// 0…1 while the new Jukto downloads (shown in the banner and in About); nil otherwise.
    @Published var appDownloadProgress: Double?
    /// A new Jukto is downloaded, checked and waiting next to the app: it replaces the app on Restart or at quit.
    @Published var stagedAppVersion: String?
    @Published var isChecking = false
    @Published var isUpdating = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    /// Settings → Updates: new versions download and install themselves in the background (on by default).
    static let autoDownloadKey = "autoDownloadUpdates"
    private var backgroundTimer: Timer?

    var ytdlpUpdateAvailable: Bool {
        guard let c = currentVersion, let l = latestVersion else { return false }
        return l.compare(c, options: .numeric) == .orderedDescending
    }
    var ffmpegUpdateAvailable: Bool {
        guard let installed = ComponentUpdater.installedFFmpegTag, let l = latestFFmpeg else { return false }
        return installed != l
    }
    var latestAppVersion: String? { latestAppTag.map(ComponentUpdater.appVersion(fromTag:)) }
    var appUpdateAvailable: Bool {
        guard let l = latestAppVersion, latestAppTag != downloadedAppTag else { return false }
        return l.compare(JuktoConstants.appVersion, options: .numeric) == .orderedDescending
    }
    var updateAvailable: Bool { appUpdateAvailable || ytdlpUpdateAvailable || ffmpegUpdateAvailable }

    func check(silent: Bool = true) async {
        guard !isChecking, !isUpdating else { return }
        isChecking = true; errorMessage = nil
        defer { isChecking = false }
        currentVersion = await YTDLPService.shared.version()
        ffmpegVersion = await FFmpegService.version()
        do { latestVersion = try await ComponentUpdater.latestYTDLP() }
        catch { if !silent { errorMessage = L("Couldn't check yt-dlp: {0}", error.localizedDescription) } }
        latestFFmpeg = try? await ComponentUpdater.latestFFmpeg()
        do { latestAppTag = try await ComponentUpdater.latestApp() }
        catch { latestAppTag = nil; if !silent, errorMessage == nil { errorMessage = L("Couldn't check Jukto: {0}", error.localizedDescription) } }
        if !updateAvailable && !silent && errorMessage == nil { flash(L("Everything is up to date")) }
    }

    /// Only Jukto itself (the footer "Jukto vX" button): one quick request to GitHub, nothing else is touched.
    func checkApp() async {
        guard !isChecking, !isUpdating else { return }
        isChecking = true; errorMessage = nil
        defer { isChecking = false }
        do {
            latestAppTag = try await ComponentUpdater.latestApp()
            if appUpdateAvailable, let v = latestAppVersion {
                statusMessage = nil
                ToastCenter.shared.show(L("Jukto {0} is available.", v), seconds: 2)
            } else {
                flash(L("Jukto {0} is the latest version", JuktoConstants.appVersion))
            }
        } catch {
            errorMessage = L("Couldn't check for a new Jukto: {0}", error.localizedDescription)
        }
    }

    func updateAll() async {
        guard !isUpdating else { return }
        isUpdating = true; errorMessage = nil
        do {
            if ytdlpUpdateAvailable { statusMessage = L("Updating yt-dlp…"); try await ComponentUpdater.updateYTDLP() }
            if ffmpegUpdateAvailable { statusMessage = L("Updating ffmpeg…"); try await ComponentUpdater.updateFFmpeg() }
            var appDMG: URL?
            var staged = false
            if appUpdateAvailable, let tag = latestAppTag {
                appDMG = try await updateApp(tag: tag, revealIfNeeded: true)
                staged = appDMG == nil
            }
            statusMessage = nil
            isUpdating = false
            await check(silent: true)
            if let dmg = appDMG {
                NSWorkspace.shared.open(dmg)     // mounts the disk image: drag Jukto into Applications
                flash(L("Jukto downloaded to Downloads — drag it into Applications"))
            } else if !staged {
                flash(L("Updated successfully"))
            }
        } catch {
            isUpdating = false
            statusMessage = nil
            errorMessage = error.localizedDescription
        }
    }

    /// Downloads Jukto `tag` (the small update when possible, otherwise the disk image) and stages it to replace
    /// the app at quit / Restart. Returns a disk image put in Downloads when Jukto can't replace itself.
    @discardableResult
    func updateApp(tag: String, revealIfNeeded: Bool) async throws -> URL? {
        let version = ComponentUpdater.appVersion(fromTag: tag)
        statusMessage = L("Downloading Jukto {0}…", version)
        appDownloadProgress = 0
        defer { appDownloadProgress = nil }
        let onProgress: @Sendable (Double) -> Void = { f in
            Task { @MainActor [weak self] in self?.appDownloadProgress = f }
        }
        if AppInstaller.canReplaceItself {
            do {
                if let app = try await ComponentUpdater.downloadPatch(tag: tag, progress: onProgress) {
                    defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
                    statusMessage = L("Preparing Jukto {0}…", version)
                    appDownloadProgress = nil
                    try await AppInstaller.stage(app: app, version: version)
                    downloadedAppTag = tag
                    stagedAppVersion = version
                    statusMessage = nil
                    return nil
                }
            } catch {
                JuktoLog.record("update", "small update failed, downloading the full one: \(error.localizedDescription)")
            }
            appDownloadProgress = 0
            statusMessage = L("Downloading Jukto {0}…", version)
        }
        let dmg = try await ComponentUpdater.downloadApp(tag: tag, progress: onProgress)
        downloadedAppTag = tag
        if AppInstaller.canReplaceItself {
            statusMessage = L("Preparing Jukto {0}…", version)
            appDownloadProgress = nil
            do {
                try await AppInstaller.stage(dmg: dmg, version: version)
                try? FileManager.default.removeItem(at: dmg)
                stagedAppVersion = version
                statusMessage = nil
                return nil
            } catch {
                JuktoLog.record("update", "staging failed: \(error.localizedDescription)")
            }
        }
        statusMessage = nil
        guard revealIfNeeded else { try? FileManager.default.removeItem(at: dmg); return nil }
        return try ComponentUpdater.revealInDownloads(dmg)
    }

    /// Quiet check for a new Jukto shortly after launch and then twice a day; if there is one, it is downloaded and
    /// installed in the background (Settings → Updates). Nothing is shown until it is ready: then the banner offers
    /// Restart Now, and otherwise the new version simply opens next time.
    func startBackgroundUpdates() {
        backgroundTimer?.invalidate()
        guard UserDefaults.standard.bool(forKey: Self.autoDownloadKey) else { return }   // off: no network at all
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await self?.backgroundUpdate()
        }
        backgroundTimer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.backgroundUpdate() }
        }
    }

    func backgroundUpdate() async {
        guard UserDefaults.standard.bool(forKey: Self.autoDownloadKey), AppInstaller.canReplaceItself,
              ComponentUpdater.appConfigured, stagedAppVersion == nil, !isChecking, !isUpdating else { return }
        guard let tag = try? await ComponentUpdater.latestApp() else { return }
        latestAppTag = tag
        guard appUpdateAvailable, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await updateApp(tag: tag, revealIfNeeded: false)
            if let v = stagedAppVersion { ToastCenter.shared.show(L("Jukto {0} is ready — it opens next time, or press Restart Now.", v), seconds: 4) }
        } catch {
            statusMessage = nil
            JuktoLog.record("update", "background update failed: \(error.localizedDescription)")
        }
    }

    /// Quits and opens the new version now (unfinished downloads continue after the restart).
    func restartToUpdate() {
        guard stagedAppVersion != nil else { return }
        AppInstaller.installOnQuit(relaunch: true)
        NSApp.terminate(nil)
    }

    private func flash(_ message: String) {
        statusMessage = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.statusMessage == message { self?.statusMessage = nil }
        }
    }
}

/// Reports download progress of one URLSession download task.
final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var last = 0.0
    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let f = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        if f - last >= 0.01 || f >= 1 { last = f; onProgress(min(1, f)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

/// Replaces Jukto with a downloaded version without the person dragging anything:
/// 1. the verified disk image is mounted out of sight, its Jukto.app checked (same app id, expected version,
///    intact signature) and copied next to the running app as a hidden ".Jukto-update.app";
/// 2. when Jukto quits (or on Restart), a small shell script waits for it to exit, swaps the two apps and,
///    for Restart, opens the new one. If anything fails the old app stays where it was.
enum AppInstaller {
    static var currentApp: URL { Bundle.main.bundleURL }
    static var stagedApp: URL {
        currentApp.deletingLastPathComponent().appendingPathComponent(".\(JuktoConstants.appName)-update.app")
    }

    /// Not when running from the disk image or a translocated copy, or from a folder this user can't write to.
    static var canReplaceItself: Bool {
        let path = currentApp.path
        guard !path.contains("/AppTranslocation/"), !path.hasPrefix("/Volumes/") else { return false }
        return FileManager.default.isWritableFile(atPath: currentApp.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: path)
    }

    static func stage(dmg: URL, version: String) async throws {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent("jukto-mount-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let attach = try await runProcess("/usr/bin/hdiutil",
            ["attach", "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountpoint", mount.path, dmg.path])
        guard attach == 0 else { throw JuktoError.message(L("Couldn't open the downloaded disk image.")) }
        defer {
            Task.detached { _ = try? await runProcess("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        }

        try await stage(app: mount.appendingPathComponent("\(JuktoConstants.appName).app"), version: version)
    }

    /// Checks a new Jukto.app (same app id, expected version, intact signature) and copies it next to the running app.
    static func stage(app: URL, version: String) async throws {
        let fm = FileManager.default
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else {
            throw JuktoError.message(L("The downloaded disk image doesn't contain the expected Jukto {0}.", version))
        }
        guard try await runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw JuktoError.message(L("The downloaded Jukto failed its signature check."))
        }

        try? fm.removeItem(at: stagedApp)
        guard try await runProcess("/usr/bin/ditto", [app.path, stagedApp.path]) == 0 else {
            try? fm.removeItem(at: stagedApp)
            throw JuktoError.message(L("Couldn't copy the new Jukto."))
        }
        _ = try? await runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedApp.path])
        installOnQuit(relaunch: false)
    }

    private static var armed = false
    private static var relaunchAfter = false

    /// Arms the swap: it runs from applicationWillTerminate (see `runIfArmed`).
    static func installOnQuit(relaunch: Bool) {
        armed = true
        relaunchAfter = relaunchAfter || relaunch
    }

    /// Called as Jukto quits. Starts the swap script, which outlives the app.
    static func runIfArmed() {
        guard armed, FileManager.default.fileExists(atPath: stagedApp.path) else { return }
        let script = """
        pid="$1"; cur="$2"; new="$3"; relaunch="$4"
        i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done
        old="${cur%.app}.old-$$.app"
        if mv "$cur" "$old"; then
          if mv "$new" "$cur"; then rm -rf "$old"; else mv "$old" "$cur"; fi
        fi
        [ "$relaunch" = "1" ] && open "$cur"
        exit 0
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "jukto-update", String(ProcessInfo.processInfo.processIdentifier),
                       currentApp.path, stagedApp.path, relaunchAfter ? "1" : "0"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        armed = false
    }

    /// A staged update left from last time (the app was force-quit before it could swap) is armed again.
    static func rearmLeftover() {
        guard FileManager.default.fileExists(atPath: stagedApp.path),
              let info = NSDictionary(contentsOf: stagedApp.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              let v = info["CFBundleShortVersionString"] as? String else { return }
        if v.compare(JuktoConstants.appVersion, options: .numeric) == .orderedDescending {
            installOnQuit(relaunch: false)
            Task { @MainActor in AppState.shared.updates.stagedAppVersion = v }
        } else {
            try? FileManager.default.removeItem(at: stagedApp)
        }
    }
}
