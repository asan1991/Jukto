import SwiftUI
import AppKit

/// Opens the "Report a Problem" window from anywhere (menus, About, Settings, the launch check after a crash).
enum ReportWindow {
    static let id = "report"
    @MainActor static var opener: OpenWindowAction?
    @MainActor static func show(crash: CrashLog? = nil) {
        ReportCenter.shared.prepare(crash: crash)
        NSApp.activate(ignoringOtherApps: true)
        if let opener { opener(id: id) } else { MainWindow.show() }
    }

    /// At launch: if Jukto crashed since the last check, offer to send the report (once per crash).
    @MainActor static func offerAfterCrashIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: ReportCenter.muteKey) else { CrashLog.markSeen(); return }
        let fresh = CrashLog.unseen()
        CrashLog.markSeen()
        guard let latest = fresh.first else { return }
        ReportCenter.shared.crashedLastTime = true
        show(crash: latest)
    }
}

@MainActor
final class ReportCenter: ObservableObject {
    static let shared = ReportCenter()
    static let muteKey = "dontOfferCrashReports"

    @Published var crashes: [CrashLog] = []
    @Published var selectedCrash: URL?
    @Published var includeCrash = true
    @Published var includeEvents = true
    @Published var comment = ""
    @Published var contact = ""
    @Published var crashedLastTime = false
    @Published var isSending = false
    @Published var sent = false
    @Published var errorMessage: String?
    private var componentVersions = ""

    func prepare(crash: CrashLog?) {
        crashes = CrashLog.all()
        selectedCrash = crash?.url ?? crashes.first?.url
        includeCrash = selectedCrash != nil
        includeEvents = !JuktoLog.recent(1).isEmpty
        sent = false; errorMessage = nil
        if crash == nil { crashedLastTime = false }
        Task {
            let y = await YTDLPService.shared.version() ?? "?"
            let f = await FFmpegService.version() ?? "?"
            componentVersions = "yt-dlp \(y), ffmpeg \(f)"
        }
    }

    func buildReport() -> ProblemReport {
        var r = ProblemReport()
        r.components = componentVersions
        r.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        r.contact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        if includeCrash, let u = selectedCrash, let c = crashes.first(where: { $0.url == u }) {
            r.crashName = c.name
            r.crashSummary = c.summary()
            r.crashLog = c.anonymizedText()
        }
        if includeEvents { r.events = ProblemReport.anonymize(JuktoLog.recent().joined(separator: "\n")) }
        return r
    }

    func send() async {
        isSending = true; errorMessage = nil
        defer { isSending = false }
        do {
            try await ProblemReporter.send(buildReport())
            sent = true
            comment = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openGitHub() {
        let r = buildReport()
        copy(r.text)
        if let u = ProblemReporter.githubIssueURL(for: r) { NSWorkspace.shared.open(u) }
    }

    func openTelegram() {
        let r = buildReport()
        _ = ProblemReporter.saveToFile(r)
        copy(r.text)
        NSWorkspace.shared.open(JuktoConstants.telegramURL)
        ToastCenter.shared.show("Report saved on the Desktop and copied: attach or paste it in Telegram.", seconds: 4)
    }

    func saveFile() {
        if ProblemReporter.saveToFile(buildReport()) == nil {
            ToastCenter.shared.show("Couldn't save the report.", seconds: 2)
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        AppState.shared.monitor.markHandled()
    }
}

struct ReportProblemView: View {
    @ObservedObject var center = ReportCenter.shared
    @AppStorage(ReportCenter.muteKey) private var mute = false
    @State private var showPreview = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: center.crashedLastTime ? "exclamationmark.triangle.fill" : "ladybug")
                    .font(.system(size: 26)).foregroundStyle(center.crashedLastTime ? Color.orange : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(center.crashedLastTime ? "Jukto quit unexpectedly" : "Report a Problem")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Send the details to the developer so it can be fixed in the next version.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            if center.sent {
                sentView
            } else {
                form
            }
        }
        .padding(20)
        .frame(width: 520)
        .frame(minHeight: 420)
        .overlay { ToastOverlay() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What were you doing when it happened? (optional)").font(.system(size: 12, weight: .medium))
            TextEditor(text: $center.comment)
                .font(.system(size: 13))
                .frame(height: 96)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))

            TextField("Telegram or e-mail for a reply (optional)", text: $center.contact)
                .textFieldStyle(.roundedBorder)

            if center.crashes.isEmpty {
                Text("No crash reports from Jukto were found on this Mac.").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Toggle("Attach crash report", isOn: $center.includeCrash)
                    Picker("", selection: $center.selectedCrash) {
                        ForEach(center.crashes) { c in
                            Text(c.date.formatted(date: .abbreviated, time: .shortened)).tag(Optional(c.url))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    .disabled(!center.includeCrash)
                }
            }
            Toggle("Attach Jukto's recent error messages", isOn: $center.includeEvents)

            DisclosureGroup("What will be sent", isExpanded: $showPreview) {
                ScrollView {
                    Text(showPreview ? center.buildReport().text : "")
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 160)
            }
            .font(.system(size: 12))
            Text("Only what is shown above is sent: app and macOS version, Mac model, your comment and the attached reports. Your user name and home folder are removed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if let e = center.errorMessage {
                Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Menu("Other ways") {
                    Button("Open on GitHub") { center.openGitHub() }
                    if ProblemReporter.canSendDirectly { Button("Send in Telegram") { center.openTelegram() } }
                    Button("Save to File") { center.saveFile() }
                }
                .fixedSize()
                if center.crashedLastTime {
                    Toggle("Don't ask after a crash", isOn: $mute).toggleStyle(.checkbox).font(.caption)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if ProblemReporter.canSendDirectly {
                    Button {
                        Task { await center.send() }
                    } label: {
                        HStack(spacing: 4) {
                            if center.isSending { ProgressView().controlSize(.mini) }
                            Text("Send Report")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(center.isSending)
                } else {
                    Button("Send in Telegram") { center.openTelegram() }.keyboardShortcut(.defaultAction)
                        .help("Saves the report on the Desktop, copies it and opens the developer's Telegram")
                }
            }
        }
    }

    private var sentView: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(Color.juktoSuccess)
            Text("Thank you! The report was sent.").font(.system(size: 15, weight: .semibold))
            Text("Fixes arrive in the next Jukto version: About Jukto → Check for Updates.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
