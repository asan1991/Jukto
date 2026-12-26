import Foundation
import Network
import Security

/// A tiny HTTP server on 127.0.0.1 for the Jukto browser extension. A click on a site reaches the running app at
/// once: no "Open Jukto?" question from Chrome, no jukto:// link and no window coming to the front.
/// (When Jukto isn't running, the extension falls back to the jukto:// link, which starts it.)
///
///     POST /v1/ping      {"token":…}                                    → {"ok":true,"app":"Jukto","version":…}; a video plays: get yt-dlp ready
///     POST /v1/prepare   {"token":…,"url":…,"media":…}                  → starts reading the page (pointer on the tag)
///     POST /v1/download  {"token":…,"mode":"best|mp3|open","url":…,"media":…,"title":…} → as jukto://download / open
///
/// Only requests that carry the secret token are accepted. Jukto writes it into the extension's own folder
/// (jukto-settings.json, which web pages can't read), so a web page can't start downloads through this port.
/// Requests must also come from an extension (Origin chrome-extension://…) and name 127.0.0.1 / localhost.
@MainActor
enum BrowserBridge {
    static let ports: [UInt16] = [47130, 47131, 47132]
    private(set) static var port: UInt16?
    private static var listener: NWListener?
    private static let tokenKey = "bridgeToken"

    /// Created once, kept in the app's preferences.
    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), t.count >= 32 { return t }
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }

    static func start() { listen(at: 0) }

    private static func listen(at index: Int) {
        guard index < ports.count, let p = NWEndpoint.Port(rawValue: ports[index]) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: p)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params) else { listen(at: index + 1); return }
        l.stateUpdateHandler = { state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    port = ports[index]
                    ChromeExtension.writeSettings()       // the extension learns the port and the token
                case .failed:
                    l.cancel()
                    if listener === l { listener = nil; listen(at: index + 1) }   // port taken: try the next one
                default: break
                }
            }
        }
        l.newConnectionHandler = { c in MainActor.assumeIsolated { serve(c) } }
        listener = l
        l.start(queue: .main)
    }

    // MARK: HTTP (just enough of it: one small request per connection)
    private static func serve(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, buffer: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { c.cancel() }      // never keep a connection open
    }

    private static func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
            MainActor.assumeIsolated {
                var buf = buffer
                if let data { buf.append(data) }
                if buf.count > 256 * 1024 || error != nil { c.cancel(); return }
                if let req = HTTPRequest(buf) {
                    respond(c, to: req)
                } else if done {
                    c.cancel()
                } else {
                    receive(c, buffer: buf)
                }
            }
        }
    }

    private static func respond(_ c: NWConnection, to r: HTTPRequest) {
        let origin = r.headers["origin"] ?? ""
        let fromExtension = origin.hasPrefix("chrome-extension://")
        let host = (r.headers["host"] ?? "").lowercased()
        let localHost = host.hasPrefix("127.0.0.1:") || host.hasPrefix("localhost:")
        var cors = ""
        if fromExtension {
            cors = "Access-Control-Allow-Origin: \(origin)\r\nAccess-Control-Allow-Methods: POST, OPTIONS\r\n" +
                   "Access-Control-Allow-Headers: content-type\r\nAccess-Control-Allow-Private-Network: true\r\nVary: Origin\r\n"
        }
        func send(_ status: String, _ body: [String: Any]) {
            let json = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
            let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\n" +
                       "Cache-Control: no-store\r\n\(cors)Connection: close\r\n\r\n"
            c.send(content: Data(head.utf8) + json, completion: .contentProcessed { _ in c.cancel() })
        }
        guard localHost, fromExtension else { send("403 Forbidden", ["ok": false]); return }
        if r.method == "OPTIONS" { send("204 No Content", [:]); return }
        guard r.method == "POST",
              let body = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any],
              let t = body["token"] as? String, t == token else { send("403 Forbidden", ["ok": false]); return }

        func web(_ key: String) -> URL? {
            guard let s = body[key] as? String, let u = URL(string: s), let sc = u.scheme?.lowercased(),
                  sc == "http" || sc == "https", u.host != nil else { return nil }
            return u
        }
        switch r.path {
        case "/v1/ping":
            WarmYTDLP.shared.prepare(.analyze)        // a video is playing in the browser: be ready for a click
            send("200 OK", ["ok": true, "app": "Jukto", "version": JuktoConstants.appVersion])
        case "/v1/prepare":
            if let page = web("url") { Prefetch.prepare(page) }
            send("200 OK", ["ok": true])
        case "/v1/download":
            let mode = BrowserLink.Request.Mode(rawValue: (body["mode"] as? String ?? "best").lowercased()) ?? .best
            let media = web("media")
            guard let page = web("url") ?? media else { send("400 Bad Request", ["ok": false]); return }
            let title = (body["title"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
            BrowserLink.handle(.init(mode: mode, page: page, media: media, title: title))
            send("200 OK", ["ok": true])
        default:
            send("404 Not Found", ["ok": false])
        }
    }
}

/// One parsed HTTP request; nil until the whole of it (headers and Content-Length bytes of body) has arrived.
struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var h: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            h[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(h["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard length >= 0, data.count - bodyStart >= length else { return nil }
        method = String(first[0]).uppercased()
        path = String(first[1].split(separator: "?").first ?? "")
        headers = h
        body = data[bodyStart..<(bodyStart + length)]
    }
}

/// Pages read ahead of the click: when the pointer is on the Jukto tag, the extension asks Jukto to start reading
/// the page, so by the time "Download" is clicked the video's information is (nearly) ready.
@MainActor
enum Prefetch {
    private static var tasks: [String: (task: Task<VideoMetadata, Error>, at: Date)] = [:]
    private static let lifetime: TimeInterval = 8 * 60      // stream addresses stay valid much longer than this

    static func prepare(_ url: URL) {
        let p = Platform.detect(url)
        // Never let a mere pointer bring up Touch ID for a saved sign-in: such pages are read on the click.
        Task { @MainActor in
            if p.supportsLogin, CookieVault.hasLogin(p), !(await SessionGate.shared.isOpen(p)) { return }
            _ = task(for: url)
        }
    }

    /// The page's information: the read already running (or just finished) for it, else a new one.
    static func task(for url: URL) -> Task<VideoMetadata, Error> {
        let now = Date()
        tasks = tasks.filter { now.timeIntervalSince($0.value.at) < lifetime }
        let key = url.absoluteString
        if let t = tasks[key] { return t.task }
        let t = Task { try await YTDLPService.shared.fetchMetadata(for: url) }
        tasks[key] = (t, now)
        if tasks.count > 24, let oldest = tasks.min(by: { $0.value.at < $1.value.at })?.key { tasks[oldest] = nil }
        return t
    }

    /// Used (or failed): the next click reads the page afresh.
    static func forget(_ url: URL) { tasks[url.absoluteString] = nil }
}
