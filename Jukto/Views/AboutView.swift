import SwiftUI
import AppKit

/// One QR code shipped as an image in Assets.xcassets and shown exactly as provided — never generated or altered.
private struct QRTile: View {
    let assetName: String
    let caption: String
    var copyable: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            Image(assetName)
                .resizable().interpolation(.none).scaledToFit()
                .frame(width: 150, height: 150)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))

            Text(caption).font(.system(size: 12, weight: .medium)).multilineTextAlignment(.center)

            if let c = copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c, forType: .string)
                    ToastCenter.shared.show("Copied to clipboard.", seconds: 1)
                } label: {
                    Text(c)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 160)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(c)
            }
        }
    }
}

/// "About Jukto" window (app menu → About Jukto, or Settings). Version, GitHub, the app's SHA-256, and the two
/// support QR codes and the USDT address, exactly as they were in the old thank-you card.
struct AboutView: View {
    @EnvironmentObject var updates: UpdateService
    @State private var checksum: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(spacing: 4) {
                    Text(JuktoConstants.appName).font(.system(size: 22, weight: .semibold, design: .rounded))
                    Text("Version \(JuktoConstants.appVersion) (\(JuktoConstants.buildNumber)) · \(AppChecksum.variant)")
                        .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                }

                HStack(spacing: 10) {
                    Link(destination: JuktoConstants.githubURL) {
                        Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .help(JuktoConstants.githubURL.absoluteString)

                    Button {
                        Task { await updates.checkApp() }
                    } label: {
                        HStack(spacing: 4) {
                            if updates.isChecking { ProgressView().controlSize(.mini) }
                            Text("Check for Updates")
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(updates.isChecking || updates.isUpdating)
                }
                if let m = updates.errorMessage ?? updates.statusMessage {
                    Text(m).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if let p = updates.appDownloadProgress {
                    VStack(spacing: 4) {
                        ProgressView(value: p).frame(width: 220)
                        Text("Downloading… \(Int((p * 100).rounded()))%").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                } else if let v = updates.stagedAppVersion {
                    Button("Restart to Update to \(v)") { updates.restartToUpdate() }
                        .buttonStyle(PillButtonStyle(prominent: true, tint: .juktoLavender))
                } else if updates.appUpdateAvailable, let v = updates.latestAppVersion {
                    Button("Update to Jukto \(v)") { Task { await updates.updateAll() } }
                        .buttonStyle(PillButtonStyle(prominent: true, tint: .juktoLavender))
                        .disabled(updates.isUpdating)
                }

                Divider().padding(.horizontal, 20)

                Text("If you'd like to say thank you :)")
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 22) {
                    QRTile(assetName: "MBankQR", caption: "MBank\n\(JuktoConstants.mbankLabel)")
                    QRTile(assetName: "USDTQR", caption: "USDT (TRC20/ERC20)", copyable: JuktoConstants.usdtAddress)
                }

                Divider().padding(.horizontal, 20)

                VStack(spacing: 6) {
                    Button {
                        Task {
                            let sum = await Task.detached(priority: .utility) { try? AppChecksum.compute() }.value
                            guard let sum else { ToastCenter.shared.show("Couldn't compute the SHA-256.", seconds: 2); return }
                            checksum = sum
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sum, forType: .string)
                            ToastCenter.shared.show("SHA-256 copied to clipboard.", seconds: 2)
                        }
                    } label: { Text("Show this app's SHA-256") }
                    .buttonStyle(.link)
                    .help("The same value is in the release's in-app checksum file")
                    if let sum = checksum {
                        Text(sum).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                            .textSelection(.enabled).multilineTextAlignment(.center)
                    }
                    Button("Report a Problem…") { ReportWindow.show() }
                        .buttonStyle(.link).font(.system(size: 11))
                    Link("Made by \(JuktoConstants.author)", destination: JuktoConstants.telegramURL)
                        .font(.system(size: 11))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(width: 440, height: 640)
        .overlay { ToastOverlay() }
    }
}
