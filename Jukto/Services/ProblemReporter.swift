import Foundation
import AppKit

// MARK: - Local event log
/// A short local log of the errors Jukto showed (failed analyses and downloads). It never leaves the Mac on its own:
/// it is only added to a problem report when the person ticks it, after seeing exactly what will be sent.
enum JuktoLog {
    private static let maxLines = 200
    private static let queue = DispatchQueue(label: "app.jukto.log", qos: .utility)
    static var fileURL: URL { JuktoConstants.supportDirectory.appendingPathComponent("events.log") }

    static func record(_ category: String, _ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let oneLine = message.replacingOccurrences(of: "\n", with: " ⏎ ")
        let line = "\(stamp) [\(category)] \(oneLine.prefix(600))"
        queue.async {
            var lines = (try? String(contentsOf: fileURL, encoding: .utf8))?
                .split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
            lines.append(line)
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
            try? (lines.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    static func recent(_ count: Int = 40) -> [String] {
        let lines = (try? String(contentsOf: fileURL, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
        return Array(lines.suffix(count))
    }
}

// MARK: - macOS crash reports
/// macOS writes a report to ~/Library/Logs/DiagnosticReports every time an app crashes or hangs.
/// Jukto only reads its own reports (file names that start with "Jukto"), and only to offer them to the person.
struct CrashLog: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }

    static func all(maxAgeDays: Double = 30) -> [CrashLog] {
        let fm = FileManager.default
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let dirs = [base, base.appendingPathComponent("Retired")]
        let oldest = Date().addingTimeInterval(-maxAgeDays * 86_400)
        var found: [CrashLog] = []
        for dir in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for n in names where n.hasPrefix(JuktoConstants.appName)
                && ["ips", "crash", "hang", "spin", "diag"].contains((n as NSString).pathExtension.lowercased()) {
                let u = dir.appendingPathComponent(n)
                let d = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast
                if d >= oldest { found.append(CrashLog(url: u, date: d)) }
            }
        }
        return found.sorted { $0.date > $1.date }
    }

    /// The report with the person's user name, home folder and machine identifiers taken out.
    func anonymizedText(limit: Int = 45_000) -> String {
        guard var text = try? String(contentsOf: url, encoding: .utf8) else { return "(could not read \(name))" }
        text = ProblemReport.anonymize(text)
        let ids = #""(crashReporterKey|sleepWakeUUID|bootSessionUUID|deviceIdentifierForVendor|deviceIdentifierForAdvertising|incident|incident_id|sessionID|machineID)"\s*:\s*"[^"]*""#
        if let re = try? NSRegularExpression(pattern: ids) {
            text = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\"$1\":\"(removed)\"")
        }
        if text.count > limit { text = String(text.prefix(limit)) + "\n… (cut at \(limit) characters)" }
        return text
    }

    /// One short paragraph: what went wrong and where (exception, termination reason, crashed thread's top frames).
    func summary() -> String {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return name }
        // .ips = one JSON header line + one JSON body. Older .crash files are plain text.
        let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2,
              let header = (try? JSONSerialization.jsonObject(with: Data(parts[0].utf8))) as? [String: Any],
              let body = (try? JSONSerialization.jsonObject(with: Data(parts[1].utf8))) as? [String: Any] else {
            return String(ProblemReport.anonymize(raw).prefix(1_500))
        }
        var lines: [String] = []
        let version = header["app_version"] as? String ?? "?"
        let build = header["build_version"] as? String ?? "?"
        lines.append("\(header["app_name"] as? String ?? "Jukto") \(version) (\(build)), bug_type \(header["bug_type"] as? String ?? "?"), \(header["timestamp"] as? String ?? "")")
        if let os = header["os_version"] as? String { lines.append("OS: \(os)") }
        if let cpu = body["cpuType"] as? String { lines.append("CPU: \(cpu)\((body["translated"] as? Bool) == true ? " (Rosetta)" : "")") }
        if let ex = body["exception"] as? [String: Any] {
            lines.append("Exception: \(ex["type"] as? String ?? "?") \(ex["signal"] as? String ?? "") \(ex["subtype"] as? String ?? "")")
        }
        if let term = body["termination"] as? [String: Any] {
            let ind = term["indicator"] as? String ?? ""
            let ns = term["namespace"] as? String ?? ""
            lines.append("Termination: \(ns) \(ind)".trimmingCharacters(in: .whitespaces))
        }
        if let asi = body["asi"] as? [String: Any] {          // e.g. "Fatal error: Unexpectedly found nil…"
            for (k, v) in asi { lines.append("\(k): \((v as? [String])?.joined(separator: " | ") ?? "\(v)")") }
        }
        if let lastEx = body["lastExceptionBacktrace"] as? [[String: Any]], !lastEx.isEmpty {
            lines.append("Last exception backtrace:")
            lines += Self.frames(lastEx, images: body["usedImages"] as? [[String: Any]] ?? [], max: 12)
        }
        if let threads = body["threads"] as? [[String: Any]] {
            let triggered = threads.firstIndex(where: { ($0["triggered"] as? Bool) == true })
            let ft = (body["faultingThread"] as? Int) ?? triggered ?? 0
            if ft < threads.count {
                let t = threads[ft]
                lines.append("Crashed thread \(ft)\((t["queue"] as? String).map { " (\($0))" } ?? ""):")
                lines += Self.frames(t["frames"] as? [[String: Any]] ?? [], images: body["usedImages"] as? [[String: Any]] ?? [], max: 20)
            }
        }
        return ProblemReport.anonymize(lines.joined(separator: "\n"))
    }

    private static func frames(_ frames: [[String: Any]], images: [[String: Any]], max: Int) -> [String] {
        frames.prefix(max).enumerated().map { i, f in
            let idx = f["imageIndex"] as? Int ?? -1
            let image = idx >= 0 && idx < images.count ? (images[idx]["name"] as? String ?? "?") : "?"
            let off = f["imageOffset"] as? Int ?? 0
            let sym = f["symbol"] as? String
            let loc = sym.map { "\($0) + \(f["symbolLocation"] as? Int ?? 0)" } ?? String(format: "0x%llx", off)
            return "  \(i)  \(image)  \(loc)"
        }
    }

    // MARK: offered once
    private static let seenKey = "lastSeenCrashDate"

    /// Crash reports newer than the last time Jukto offered one (at most two weeks old).
    static func unseen() -> [CrashLog] {
        let seen = UserDefaults.standard.object(forKey: seenKey) as? Date ?? .distantPast
        return all(maxAgeDays: 14).filter { $0.date > seen }
    }

    static func markSeen() { UserDefaults.standard.set(Date(), forKey: seenKey) }
}

// MARK: - The report
struct ProblemReport: Codable {
    var reportID = UUID().uuidString
    var app = JuktoConstants.appName
    var version = JuktoConstants.appVersion
    var build = JuktoConstants.buildNumber
    var variant = AppChecksum.variant
    var macOS = ProcessInfo.processInfo.operatingSystemVersionString
    var model = SystemInfo.string("hw.model") ?? "?"
    var cpu = SystemInfo.string("machdep.cpu.brand_string") ?? "?"
    var rosetta = SystemInfo.isTranslated
    var memoryGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
    var locale = Locale.current.identifier
    var components = ""
    var comment = ""
    var contact = ""
    var crashName = ""
    var crashSummary = ""
    var crashLog = ""
    var events = ""

    /// What the person sees in the preview, saves to a file or pastes into a GitHub issue.
    var text: String {
        var s = """
        Jukto problem report \(reportID)
        Jukto \(version) (\(build)) \(variant)
        macOS \(macOS) · \(model) · \(cpu)\(rosetta ? " · Rosetta" : "") · \(memoryGB) GB · \(locale)
        """
        if !components.isEmpty { s += "\nComponents: \(components)" }
        s += "\n\nWhat happened:\n\(comment.isEmpty ? "(no comment)" : comment)"
        if !contact.isEmpty { s += "\n\nContact: \(contact)" }
        if !crashSummary.isEmpty { s += "\n\n--- Crash summary (\(crashName)) ---\n\(crashSummary)" }
        if !events.isEmpty { s += "\n\n--- Recent errors ---\n\(events)" }
        if !crashLog.isEmpty { s += "\n\n--- Full crash report ---\n\(crashLog)" }
        return s
    }

    static func anonymize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let user = NSUserName()
        if user.count >= 3 { t = t.replacingOccurrences(of: user, with: "USER") }
        let full = NSFullUserName()
        if full.count >= 3 { t = t.replacingOccurrences(of: full, with: "USER") }
        // Nothing that could identify the person or open their accounts leaves the Mac:
        // a link keeps only its site and path (no ?query or #fragment: those can hold tokens, e-mails, session ids),
        // and e-mail addresses, IP addresses and values named like a key, token or password are replaced.
        let rules: [(String, String)] = [
            (#"(https?://)[^/\s:@]+(:[^/\s@]*)?@"#, "$1"),                                  // user:password@ in a link
            (#"(https?://[^\s?#"'<>]+)[?#][^\s"'<>]*"#, "$1"),                               // ?query / #fragment
            (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "EMAIL"),
            (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "IP"),
            (#"(?i)\b(token|key|secret|password|passwd|session|sid|auth|cookie)([=:]\s*)[^\s&;,"']+"#, "$1$2…")
        ]
        for (pattern, template) in rules {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: template)
        }
        return t
    }
}

enum SystemInfo {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
    static var isTranslated: Bool {
        var v: Int32 = 0; var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &v, &size, nil, 0) == 0 && v == 1
    }
}

// MARK: - Sending
enum ProblemReporter {
    enum SendError: LocalizedError {
        case notConfigured, failed(String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: return L("Direct sending isn't set up in this build.")
            case .failed(let m): return m
            }
        }
    }

    /// Where reports go: the address built into the app, else the one published in the repository
    /// (docs/report-endpoint.txt), so the collector can be set up or moved without a new Jukto version.
    /// Only a Google Apps Script web-app address is accepted.
    static func endpoint() async -> URL? {
        if let u = JuktoConstants.reportEndpoint { return u }
        guard let src = URL(string: "https://raw.githubusercontent.com/\(JuktoConstants.appRepo)/main/docs/report-endpoint.txt") else { return nil }
        var req = URLRequest(url: src); req.timeoutInterval = 15; req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
        guard line.hasPrefix("https://script.google.com/macros/s/"), line.hasSuffix("/exec"),
              !line.contains(" "), let u = URL(string: line) else { return nil }
        return u
    }

    /// Sends the report over HTTPS to the developer's collector (a Google Apps Script that adds a row to a sheet).
    /// Nothing else is sent, and only when the person presses Send.
    static func send(_ report: ProblemReport) async throws {
        guard let url = await endpoint(), url.scheme == "https" else { throw SendError.notConfigured }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(JuktoConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONEncoder().encode(report)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data, as: UTF8.self)
        guard code == 200, body.contains("\"ok\":true") else {
            throw SendError.failed(L("The report server answered {0}. Try again later or use “Open on GitHub”.", code))
        }
    }

    /// A new GitHub issue with the report filled in (shortened: a URL can't hold a whole crash report).
    static func githubIssueURL(for r: ProblemReport) -> URL? {
        var short = r
        short.crashLog = ""
        var body = short.text
        if body.count > 5_500 { body = String(body.prefix(5_500)) + "\n…" }
        body += "\n\n(The full report was copied to the clipboard: paste it below if you like.)"
        let title = r.crashSummary.isEmpty ? "Problem report: Jukto \(r.version)" : "Crash: Jukto \(r.version)"
        var c = URLComponents(string: "https://github.com/\(JuktoConstants.appRepo)/issues/new")
        c?.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body),
                         URLQueryItem(name: "labels", value: "crash-report")]
        return c?.url
    }

    /// Saves the report as a text file (to send by Telegram or mail) and shows it in Finder.
    @MainActor static func saveToFile(_ r: ProblemReport) -> URL? {
        let dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let url = dir.appendingPathComponent("Jukto-report-\(r.reportID.prefix(8)).txt")
        do { try r.text.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return url
    }
}
