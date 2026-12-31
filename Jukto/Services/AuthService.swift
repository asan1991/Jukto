import Foundation
import Combine
import LocalAuthentication
import AppKit

// MARK: - Per-site sign-in configuration
extension Platform: Identifiable {
    var id: String { rawValue }
    var supportsLogin: Bool { self != .unknown }

    var loginURL: URL? {
        switch self {
        case .youtube: return URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")
        case .instagram: return URL(string: "https://www.instagram.com/accounts/login/")
        case .twitter: return URL(string: "https://x.com/i/flow/login")
        case .tiktok: return URL(string: "https://www.tiktok.com/login")
        case .reddit: return URL(string: "https://www.reddit.com/login")
        case .unknown: return nil
        }
    }

    /// The sign-in window may only navigate to these hosts.
    var trustedHosts: [String] {
        switch self {
        case .youtube: return ["youtube.com", "google.com", "gstatic.com", "googleusercontent.com", "googleapis.com"]
        case .instagram: return ["instagram.com", "cdninstagram.com", "facebook.com", "fbcdn.net"]
        case .twitter: return ["x.com", "twitter.com", "twimg.com"]
        case .tiktok: return ["tiktok.com", "tiktokcdn.com", "tiktokv.com", "ibytedtos.com", "byteoversea.com"]
        case .reddit: return ["reddit.com", "redditstatic.com", "redditmedia.com"]
        case .unknown: return []
        }
    }
    static let ssoHosts = ["google.com", "gstatic.com", "apple.com", "facebook.com", "fbcdn.net"]

    /// Only cookies from these domains are ever read from the sign-in window.
    var cookieDomains: [String] {
        switch self {
        case .youtube: return ["youtube.com", "google.com"]
        case .instagram: return ["instagram.com"]
        case .twitter: return ["x.com", "twitter.com"]
        case .tiktok: return ["tiktok.com"]
        case .reddit: return ["reddit.com"]
        case .unknown: return []
        }
    }
    /// Presence of any of these means "signed in".
    var sessionCookieNames: [String] {
        switch self {
        case .youtube: return ["LOGIN_INFO", "__Secure-3PSID", "SAPISID"]
        case .instagram: return ["sessionid"]
        case .twitter: return ["auth_token"]
        case .tiktok: return ["sessionid", "sid_tt"]
        case .reddit: return ["reddit_session", "token_v2"]
        case .unknown: return []
        }
    }

    static func hostMatches(_ host: String, _ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
    func isTrusted(host: String) -> Bool {
        (trustedHosts + Platform.ssoHosts).contains { Platform.hostMatches(host, $0) }
    }
}

enum AuthDetector {
    private static let markers = [
        "login required", "log in", "sign in", "logged in", "private video", "confirm your age",
        "age-restricted", "age restricted", "rate-limit reached", "not granting access",
        "empty media response", "restricted video", "requires authentication", "use --cookies",
        "members-only", "this content may be inappropriate"
    ]
    static func looksLikeAuthError(_ text: String) -> Bool {
        let l = text.lowercased()
        return markers.contains { l.contains($0) }
    }
}

// MARK: - Cookie storage (Keychain, encrypted at rest by macOS)
struct StoredCookie: Codable, Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Double?
    var secure: Bool
    var httpOnly: Bool
}

extension StoredCookie {
    init(_ c: HTTPCookie) {
        self.init(name: c.name, value: c.value, domain: c.domain, path: c.path,
                  expires: c.expiresDate?.timeIntervalSince1970, secure: c.isSecure, httpOnly: c.isHTTPOnly)
    }
}

enum CookieVault {
    private static func account(_ p: Platform) -> String { "cookies.\(p.rawValue)" }
    private static func labelAccount(_ p: Platform) -> String { "label.\(p.rawValue)" }

    /// Reads the saved sign-in straight from the Keychain. Use `unlocked(_:)` to hand it to yt-dlp.
    static func load(_ p: Platform) -> [StoredCookie] {
        guard let data = KeychainStore.get(account: account(p)),
              let list = try? JSONDecoder().decode([StoredCookie].self, from: data) else { return [] }
        let now = Date().timeIntervalSince1970
        return list.filter { ($0.expires ?? now + 1) > now }
    }
    /// Signed in = the site's own session cookie is saved and not expired.
    static func hasLogin(_ p: Platform) -> Bool {
        load(p).contains { p.sessionCookieNames.contains($0.name) }
    }

    /// The saved sign-in, only after the person confirms with Touch ID (or the Mac password) once per app session.
    static func unlocked(_ p: Platform) async throws -> [StoredCookie] {
        guard p.supportsLogin, hasLogin(p) else { return [] }
        guard await SessionGate.shared.unlock(p) else {
            throw JuktoError.message(L("Your saved {0} sign-in stays locked: Touch ID was cancelled.", p.displayName))
        }
        return load(p)
    }

    static func save(_ cookies: [StoredCookie], for p: Platform) {
        guard let data = try? JSONEncoder().encode(cookies) else { return }
        KeychainStore.set(data, account: account(p))
    }

    /// Keeps the session fresh: cookies the site renewed during a yt-dlp run replace the saved ones,
    /// but only while the same account (same session cookie name) is still signed in.
    static func refresh(_ updated: [StoredCookie], for p: Platform) {
        let relevant = updated.filter { c in
            let d = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return p.cookieDomains.contains { Platform.hostMatches(d, $0) }
        }
        guard relevant.contains(where: { p.sessionCookieNames.contains($0.name) && !$0.value.isEmpty }) else { return }
        let old = load(p)
        guard old.contains(where: { p.sessionCookieNames.contains($0.name) }), old != relevant else { return }
        // A different account id means something unexpected happened: never switch accounts silently.
        if let a = old.first(where: { $0.name == "ds_user_id" })?.value,
           let b = relevant.first(where: { $0.name == "ds_user_id" })?.value, a != b { return }
        var merged = Dictionary(old.map { ("\($0.domain)|\($0.path)|\($0.name)", $0) }, uniquingKeysWith: { _, n in n })
        for c in relevant { merged["\(c.domain)|\(c.path)|\(c.name)"] = c }
        save(Array(merged.values), for: p)
    }

    /// Name of the signed-in account (e.g. "@name"), shown in Settings and in the Touch ID prompt.
    static func accountLabel(_ p: Platform) -> String? {
        KeychainStore.get(account: labelAccount(p)).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func setAccountLabel(_ label: String?, for p: Platform) {
        if let label, !label.isEmpty { KeychainStore.set(Data(label.utf8), account: labelAccount(p)) }
        else { KeychainStore.delete(account: labelAccount(p)) }
    }

    static func remove(_ p: Platform) {
        KeychainStore.delete(account: account(p))
        KeychainStore.delete(account: labelAccount(p))
        Task { await SessionGate.shared.lock(p) }
    }
}

/// Touch ID gate for saved sign-ins. The session itself is in the Keychain (encrypted by macOS, readable only by
/// Jukto, never synced). Before Jukto hands it to yt-dlp it asks for Touch ID (or the Mac password if there is no
/// Touch ID) once; the unlock lasts until Jukto quits, the Mac locks or sleeps, or 30 minutes pass without use.
actor SessionGate {
    static let shared = SessionGate()
    static let protectKey = "protectSessionsWithTouchID"
    private static let idleTimeout: TimeInterval = 30 * 60

    private var unlockedAt: [Platform: Date] = [:]
    private var pending: [Platform: Task<Bool, Never>] = [:]
    private var observing = false

    private var enabled: Bool {
        UserDefaults.standard.object(forKey: Self.protectKey) as? Bool ?? true
    }

    func unlock(_ p: Platform) async -> Bool {
        guard enabled else { return true }
        startObservingLock()
        if let t = unlockedAt[p], Date().timeIntervalSince(t) < Self.idleTimeout { unlockedAt[p] = Date(); return true }
        if let running = pending[p] { return await running.value }     // one prompt for parallel requests
        let label = CookieVault.accountLabel(p)
        let task = Task { await Self.authenticate(platform: p, label: label) }
        pending[p] = task
        let ok = await task.value
        pending[p] = nil
        if ok { unlockedAt[p] = Date() }
        return ok
    }

    /// True when a saved sign-in can be used now without asking for Touch ID.
    func isOpen(_ p: Platform) -> Bool {
        guard enabled else { return true }
        if let t = unlockedAt[p], Date().timeIntervalSince(t) < Self.idleTimeout { return true }
        return false
    }

    func lock(_ p: Platform) { unlockedAt[p] = nil }
    func markUnlocked(_ p: Platform) { startObservingLock(); unlockedAt[p] = Date() }
    func lockAll() { unlockedAt.removeAll() }

    private func startObservingLock() {
        guard !observing else { return }
        observing = true
        let relock: @Sendable (Notification) -> Void = { _ in Task { await SessionGate.shared.lockAll() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"),
                                                            object: nil, queue: nil, using: relock)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification,
                                                          object: nil, queue: nil, using: relock)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                                                          object: nil, queue: nil, using: relock)
    }

    private static func authenticate(platform p: Platform, label: String?) async -> Bool {
        let ctx = LAContext()
        ctx.localizedCancelTitle = L("Cancel|dialog")
        var err: NSError?
        // Touch ID when the Mac has it, otherwise the login password. No passcode at all → nothing to check against.
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return true }
        let who = label.map { " (\($0))" } ?? ""
        let reason = L("use your saved {0} sign-in", p.displayName) + who
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Private temporary files: a fresh 0700 folder per file, the file itself 0600, removed together.
enum PrivateTemp {
    static func write(_ data: Data, name: String) -> URL? {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("jukto-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let f = d.appendingPathComponent(name)
        guard FileManager.default.createFile(atPath: f.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            try? FileManager.default.removeItem(at: d); return nil
        }
        return f
    }
    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

/// A short-lived cookies.txt handed to yt-dlp. Lives in a private 0700 folder and is deleted right after the run.
final class TempCookieFile {
    let url: URL

    /// The saved sign-in of a site, unlocked with Touch ID. nil when there is none.
    static func forSavedLogin(_ platform: Platform) async throws -> TempCookieFile? {
        guard platform.supportsLogin else { return nil }
        return TempCookieFile(cookies: try await CookieVault.unlocked(platform))
    }

    init?(cookies: [StoredCookie]) {
        guard !cookies.isEmpty else { return nil }
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\t", with: "") }
        let fallbackExpiry = Int(Date().addingTimeInterval(7 * 86_400).timeIntervalSince1970)
        var text = "# Netscape HTTP Cookie File\n"
        for c in cookies {
            let domain = (c.httpOnly ? "#HttpOnly_" : "") + clean(c.domain)
            let sub = c.domain.hasPrefix(".") ? "TRUE" : "FALSE"
            text += "\(domain)\t\(sub)\t\(clean(c.path))\t\(c.secure ? "TRUE" : "FALSE")\t\(c.expires.map { Int($0) } ?? fallbackExpiry)\t\(clean(c.name))\t\(clean(c.value))\n"
        }
        guard let f = PrivateTemp.write(Data(text.utf8), name: "cookies.txt") else { return nil }
        self.url = f
    }

    /// yt-dlp writes renewed cookies back into the file: keep them, then delete the file.
    func finish(saveBackTo platform: Platform) {
        CookieVault.refresh(readBack(), for: platform)
        cleanup()
    }

    func cleanup() { PrivateTemp.remove(url) }

    private func readBack() -> [StoredCookie] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { raw -> StoredCookie? in
            var line = String(raw)
            var httpOnly = false
            if line.hasPrefix("#HttpOnly_") { httpOnly = true; line.removeFirst("#HttpOnly_".count) }
            else if line.hasPrefix("#") { return nil }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 7, !f[5].isEmpty else { return nil }
            let exp = Double(f[4]).flatMap { $0 > 0 ? $0 : nil }
            return StoredCookie(name: f[5], value: f[6], domain: f[0], path: f[2], expires: exp,
                                secure: f[3] == "TRUE", httpOnly: httpOnly)
        }
    }
}

// MARK: - Coordinator
@MainActor
final class AuthCoordinator: ObservableObject {
    @Published var request: Platform?
    @Published var revision = 0          // bumps whenever a login is added or removed
    var onLoggedIn: ((Platform) -> Void)?

    func requestLogin(_ p: Platform) { guard p.supportsLogin else { return }; request = p }
    func completed(_ p: Platform) { request = nil; revision += 1; onLoggedIn?(p) }
    func cancel() { request = nil }
    func signOut(_ p: Platform) { CookieVault.remove(p); revision += 1 }
    func isSignedIn(_ p: Platform) -> Bool { _ = revision; return CookieVault.hasLogin(p) }
    func accountLabel(_ p: Platform) -> String? { _ = revision; return CookieVault.accountLabel(p) }
}
