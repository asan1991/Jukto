import Foundation

/// yt-dlp kept ready for the next click.
///
/// yt-dlp is a Python program packed into one file: it unpacks itself and loads every site it knows each time it is
/// started, about a second of waiting before it even looks at the link, twice per video (reading the page, then the
/// download). So Jukto starts one ahead of time. It loads everything, then waits for its options on its standard
/// input (`--config-locations -`); a click only has to hand them over.
///
/// A waiting yt-dlp uses no processor time. It goes away when Jukto has been in the background for a few minutes,
/// and by itself if Jukto quits (its input closes).
final class WarmYTDLP: @unchecked Sendable {
    static let shared = WarmYTDLP()

    /// What it will be used for: macOS fixes a process's priority when it starts (see ChildProcess).
    enum Role: CaseIterable { case analyze, download }

    /// Loaded with every yt-dlp Jukto runs. --ignore-config / --no-plugin-dirs: never load config files or plugins
    /// from the user's home folder.
    static let baseArgs = ["--ignore-config", "--no-plugin-dirs", "--no-warnings"]
    private static let idleLimit: TimeInterval = 4 * 60

    private struct Spare { let child: ChildProcess; let stamp: String }
    private let lock = NSLock()
    private var spares: [Role: Spare] = [:]
    private var starting = Set<Role>()
    private var keep = false                    // Jukto is in front: no time limit
    private var deadline = Date.distantPast
    private var closed = false
    private let queue = DispatchQueue(label: "app.jukto.warm-ytdlp", qos: .utility)

    // MARK: when
    /// Jukto came to the front: be ready for as long as it stays there.
    func appBecameActive() { setKeep(true); prepare(.analyze) }
    func appResignedActive() { setKeep(false); extend() }

    private func setKeep(_ on: Bool) { lock.lock(); keep = on; lock.unlock() }

    private func extend() {
        lock.lock(); deadline = Date().addingTimeInterval(Self.idleLimit); lock.unlock()
        queue.asyncAfter(deadline: .now() + Self.idleLimit + 1) { [weak self] in self?.dismissIfIdle() }
    }

    private func dismissIfIdle() {
        lock.lock(); let idle = !keep && Date() >= deadline; lock.unlock()
        if idle { dismissAll() }
    }

    /// Starts one for `role` unless one is waiting already. Returns at once.
    func prepare(_ role: Role, after delay: TimeInterval = 0) {
        extend()
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start(role) }
    }

    private func start(_ role: Role) {
        let exe = JuktoEnvironment.ytdlpPath
        guard FileManager.default.isExecutableFile(atPath: exe) else { return }
        let stamp = Self.stamp(exe)
        lock.lock()
        if closed || (spares[role].map { $0.child.isRunning && $0.stamp == stamp } ?? false) { lock.unlock(); return }
        let old = spares.removeValue(forKey: role)
        lock.unlock()
        old?.child.dismiss()
        guard let child = try? ChildProcess(exe, Self.baseArgs + ["--config-locations", "-"],
                                            qos: role == .download ? .utility : .userInitiated, waiting: true) else { return }
        lock.lock()
        if closed { lock.unlock(); child.dismiss(); return }
        spares[role] = Spare(child: child, stamp: stamp)
        lock.unlock()
    }

    /// The file it was started from: an update of yt-dlp makes a waiting one useless.
    private static func stamp(_ exe: String) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: exe)
        return "\(exe)|\(a?[.size] ?? 0)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    private func take(_ role: Role) -> ChildProcess? {
        lock.lock()
        var s = spares.removeValue(forKey: role)
        if s == nil, role == .analyze { s = spares.removeValue(forKey: .download) }   // still quicker than a new one
        lock.unlock()
        guard let s else { return nil }
        guard s.child.isRunning, s.stamp == Self.stamp(JuktoEnvironment.ytdlpPath) else { s.child.dismiss(); return nil }
        return s.child
    }

    func dismissAll() {
        lock.lock(); let all = Array(spares.values); spares = [:]; lock.unlock()
        all.forEach { $0.child.dismiss() }
    }

    /// Jukto quits.
    func close() { lock.lock(); closed = true; lock.unlock(); dismissAll() }

    // MARK: run
    /// Runs yt-dlp with `arguments` (baseArgs come on top): in the waiting process when there is one, else in a new one.
    @discardableResult
    static func run(_ arguments: [String], role: Role, handle: ProcessHandle? = nil,
                    onOut: @escaping @Sendable (String) -> Void = { _ in },
                    onErr: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Int32 {
        let handle = handle ?? ProcessHandle()
        // The page has been read: the download comes next. A download has begun: the next page.
        defer { shared.prepare(role == .analyze ? .download : .analyze, after: 0.2) }
        if let child = shared.take(role), let options = PrivateTemp.write(Data(optionsFile(arguments).utf8), name: "options.conf") {
            defer { PrivateTemp.remove(options) }
            shared.prepare(role == .analyze ? .download : .analyze, after: 0.8)      // while the network is being waited for
            let answered = OutputPathHolder()
            let code: Int32? = await withTaskCancellationHandler {
                handle.attach(child.process)
                do { try child.send("--config-locations \(quoted(options.path))\n") } catch { child.dismiss(); return nil }
                if handle.isCancelled { child.process.terminate() }
                return await child.finish(onOut: { answered.path = "yes"; onOut($0) }, onErr: { line in
                    if !line.hasPrefix("Reading options from STDIN") { onErr(line) }
                })
            } onCancel: {
                handle.cancel()
            }
            // 2 = yt-dlp couldn't make sense of its options. Never expected, but then a fresh start settles it.
            if let code, code != 2 || handle.isCancelled || answered.path != nil { return code }
        }
        return try await runProcess(JuktoEnvironment.ytdlpPath, baseArgs + arguments, handle: handle,
                                    qos: role == .download ? .utility : .default, onOut: onOut, onErr: onErr)
    }

    /// The options as a yt-dlp configuration file. They are split by the shell's rules, so each is quoted.
    /// "--" can't be used in it: what follows the file's options would be taken for links too.
    static func optionsFile(_ arguments: [String]) -> String {
        "# coding: utf-8\n" + arguments.filter { $0 != "--" }.map(quoted).joined(separator: "\n") + "\n"
    }
    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
}
