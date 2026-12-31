import Foundation

enum JuktoError: LocalizedError {
    case message(String)
    case authRequired(Platform, String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .authRequired(let p, _): return L("Sign in to {0} to continue.", p.displayName)
        }
    }
}

enum JuktoEnvironment {
    /// A component updated in-app is used only if its SHA-256 matches the record kept in the Keychain.
    static var ytdlpPath: String { ComponentStore.overridePath("yt-dlp") ?? JuktoConstants.binPath + "/yt-dlp" }
    static var ffmpegPath: String { ComponentStore.overridePath("ffmpeg") ?? JuktoConstants.binPath + "/ffmpeg" }
    static var ffprobePath: String { ComponentStore.overridePath("ffprobe") ?? JuktoConstants.binPath + "/ffprobe" }
    static var ffmpegDirectory: String {
        (ComponentStore.overridePath("ffmpeg") != nil && ComponentStore.overridePath("ffprobe") != nil)
            ? ComponentStore.binDir.path : JuktoConstants.binPath
    }

    static var environment: [String: String] {
        // Drop variables that could inject code into child processes.
        var env = ProcessInfo.processInfo.environment.filter { k, _ in
            !(k.hasPrefix("DYLD_") || k.hasPrefix("LD_") || k.hasPrefix("PYTHON"))
        }
        let extra = ([JuktoConstants.binPath] + JuktoConstants.homebrewPaths).joined(separator: ":")
        env["PATH"] = extra + ":" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }

    static func ensureExecutable(_ path: String) throws {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw JuktoError.message(L("Missing {0}. Reinstall Jukto from the original package.", (path as NSString).lastPathComponent))
        }
    }
}

/// Cancellation: set the flag FIRST, then terminate the process.
final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func attach(_ p: Process) { lock.lock(); process = p; lock.unlock() }
    func cancel() {
        lock.lock(); cancelled = true; let p = process; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }
    /// Stops the running process only (the download goes on with its next plan): not a cancel.
    func stopCurrent() {
        lock.lock(); let p = process; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }
}

final class OutputPathHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var _path: String?
    var path: String? {
        get { lock.lock(); defer { lock.unlock() }; return _path }
        set { lock.lock(); _path = newValue; lock.unlock() }
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    func append(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lock.lock(); _lines.append(t); lock.unlock()
    }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    var lastError: String? {
        let all = lines
        if let e = all.last(where: { $0.hasPrefix("ERROR") }) {
            return e.replacingOccurrences(of: "ERROR: ", with: "")
        }
        return all.last
    }
}

/// Splits a byte stream into lines. Each byte is scanned once and the consumed prefix is dropped in one step per
/// chunk, so a single multi-megabyte line (the `yt-dlp -J` answer) costs O(n) instead of O(n²).
final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()
    private var scanned = 0                 // bytes of `buffer` already known to hold no line break
    private let lock = NSLock()
    private let onLine: @Sendable (String) -> Void
    init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

    func feed(_ data: Data) {
        guard !data.isEmpty else { return }
        var out: [String] = []
        lock.lock()
        buffer.append(data)
        let consumed: Int = buffer.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            let bytes = raw.bindMemory(to: UInt8.self)
            var lineStart = 0
            var i = scanned
            while i < bytes.count {
                let b = bytes[i]
                if b == 0x0A || b == 0x0D {
                    if i > lineStart {
                        out.append(String(decoding: UnsafeBufferPointer(rebasing: bytes[lineStart..<i]), as: UTF8.self))
                    }
                    lineStart = i + 1
                }
                i += 1
            }
            return lineStart
        }
        if consumed > 0 { buffer = buffer.count > consumed ? Data(buffer.dropFirst(consumed)) : Data() }
        scanned = buffer.count
        lock.unlock()
        out.forEach(onLine)
    }

    func flush() {
        lock.lock(); let rest = buffer; buffer = Data(); scanned = 0; lock.unlock()
        if !rest.isEmpty { onLine(String(decoding: rest, as: UTF8.self)) }
    }
}

/// Runs a process, streaming stdout/stderr line by line. Returns the exit status.
@discardableResult
func runProcess(_ executable: String,
                _ arguments: [String],
                handle: ProcessHandle? = nil,
                qos: QualityOfService = .default,
                onOut: @escaping @Sendable (String) -> Void = { _ in },
                onErr: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Int32 {
    // Cancelling the calling Task (e.g. a new analysis replacing the old one) terminates the child process at once,
    // instead of leaving yt-dlp running in the background until it finishes on its own.
    let handle = handle ?? ProcessHandle()
    return try await withTaskCancellationHandler {
        try await launchProcess(executable, arguments, handle: handle, qos: qos, onOut: onOut, onErr: onErr)
    } onCancel: {
        handle.cancel()
    }
}

/// A started process with its pipes. Its exit is noted even when it ends before anyone listens to it
/// (a yt-dlp kept ready for the next click, see WarmYTDLP).
final class ChildProcess: @unchecked Sendable {
    let process = Process()
    private let out = Pipe(), err = Pipe()
    private var input: Pipe?
    private let lock = NSLock()
    private var status: Int32?
    private var onExit: (@Sendable (Int32) -> Void)?

    /// `waiting`: the process gets its options later, through `send`, on its standard input.
    init(_ executable: String, _ arguments: [String], qos: QualityOfService, waiting: Bool = false) throws {
        let p = process
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        // Downloads run at "utility" priority: the network is the limit, so they lose no speed, but macOS keeps
        // them off the cores the person is using (on Apple Silicon mostly the efficiency cores) — the Mac stays smooth.
        p.qualityOfService = qos
        p.environment = JuktoEnvironment.environment
        p.standardOutput = out; p.standardError = err
        if waiting {
            let i = Pipe()
            #if canImport(Darwin)
            _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // a dead child is an error, not a crash
            #endif
            p.standardInput = i; input = i
        } else {
            p.standardInput = FileHandle.nullDevice
        }
        p.terminationHandler = { [weak self] proc in self?.ended(proc.terminationStatus) }
        try p.run()
    }

    var isRunning: Bool { process.isRunning }

    private func ended(_ code: Int32) {
        lock.lock(); status = code; let h = onExit; onExit = nil; lock.unlock()
        h?(code)
    }

    /// Hands a waiting process its options and closes its input, which sets it off.
    func send(_ text: String) throws {
        guard let input else { return }
        try input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
        try input.fileHandleForWriting.close()
        self.input = nil
    }

    /// Ends a waiting process that isn't needed: with no options it quits by itself and tidies its own files up.
    func dismiss() {
        try? input?.fileHandleForWriting.close()
        input = nil
    }

    /// Streams the output line by line until the process ends; returns its exit status.
    func finish(onOut: @escaping @Sendable (String) -> Void, onErr: @escaping @Sendable (String) -> Void) async -> Int32 {
        await withCheckedContinuation { (cont: CheckedContinuation<Int32, Never>) in
            let outSplit = LineSplitter(onOut), errSplit = LineSplitter(onErr)
            let o = out.fileHandleForReading, e = err.fileHandleForReading
            o.readabilityHandler = { h in outSplit.feed(h.availableData) }
            e.readabilityHandler = { h in errSplit.feed(h.availableData) }
            let done: @Sendable (Int32) -> Void = { code in
                o.readabilityHandler = nil
                e.readabilityHandler = nil
                outSplit.feed(o.readDataToEndOfFile()); outSplit.flush()
                errSplit.feed(e.readDataToEndOfFile()); errSplit.flush()
                cont.resume(returning: code)
            }
            lock.lock()
            if let s = status { lock.unlock(); done(s) } else { onExit = done; lock.unlock() }
        }
    }
}

private func launchProcess(_ executable: String,
                           _ arguments: [String],
                           handle: ProcessHandle,
                           qos: QualityOfService,
                           onOut: @escaping @Sendable (String) -> Void,
                           onErr: @escaping @Sendable (String) -> Void) async throws -> Int32 {
    let child = try ChildProcess(executable, arguments, qos: qos)
    handle.attach(child.process)
    if handle.isCancelled { child.process.terminate() }
    return await child.finish(onOut: onOut, onErr: onErr)
}

/// Lets at most ~4 progress updates per second through. With 16 parallel fragments yt-dlp prints hundreds of
/// progress lines a second; re-rendering the UI for each one was a big CPU cost during downloads.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func shouldEmit(force: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if force || now.timeIntervalSince(last) >= 0.25 { last = now; return true }
        return false
    }
}

/// Works out a download speed (bytes/s, smoothed) from a growing byte count, for lines that carry no speed of their own.
final class SpeedMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastBytes = 0.0, ema = 0.0
    private var lastTime = Date.distantPast
    func update(bytes: Double) -> Double? {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard lastTime != .distantPast else { lastBytes = bytes; lastTime = now; return nil }
        let dt = now.timeIntervalSince(lastTime)
        guard dt >= 0.5 else { return ema > 0 ? ema : nil }
        let inst = max(0, bytes - lastBytes) / dt
        ema = ema == 0 ? inst : ema * 0.7 + inst * 0.3
        lastBytes = bytes; lastTime = now
        return ema > 0 ? ema : nil
    }
}
