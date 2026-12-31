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

            Text(caption).font(.jukto(12, .medium)).multilineTextAlignment(.center)

            if let c = copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c, forType: .string)
                    ToastCenter.shared.show(L("Copied to clipboard."), seconds: 1)
                } label: {
                    Text(c)
                        .font(.juktoMono(10.5))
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
                    Text(JuktoConstants.appName).font(.jukto(22, .semibold))
                    Text(L("Version {0} ({1}) · {2}", JuktoConstants.appVersion, JuktoConstants.buildNumber, AppChecksum.variant))
                        .font(.jukto(12)).foregroundStyle(.secondary).textSelection(.enabled)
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
                            Text(L("Check for Updates"))
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(updates.isChecking || updates.isUpdating)
                }
                if let m = updates.errorMessage ?? updates.statusMessage {
                    Text(m).font(.jukto(11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if let p = updates.appDownloadProgress {
                    VStack(spacing: 4) {
                        ProgressView(value: p).frame(width: 220)
                        Text(L("Downloading… {0}%", Int((p * 100).rounded()))).font(.juktoMono(11)).foregroundStyle(.secondary)
                    }
                } else if let v = updates.stagedAppVersion {
                    Button(L("Restart to Update to {0}", v)) { updates.restartToUpdate() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                } else if updates.appUpdateAvailable, let v = updates.latestAppVersion {
                    Button(L("Update to Jukto {0}", v)) { Task { await updates.updateAll() } }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(updates.isUpdating)
                }

                Divider().padding(.horizontal, 20)

                Text(L("If you'd like to say thank you :)"))
                    .font(.jukto(15, .semibold))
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
                            guard let sum else { ToastCenter.shared.show(L("Couldn't compute the SHA-256."), seconds: 2); return }
                            checksum = sum
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sum, forType: .string)
                            ToastCenter.shared.show(L("SHA-256 copied to clipboard."), seconds: 2)
                        }
                    } label: { Text(L("Show this app's SHA-256")) }
                    .buttonStyle(.link)
                    .help(L("The same value is in the release's in-app checksum file"))
                    if let sum = checksum {
                        Text(sum).font(.juktoMono(10)).foregroundStyle(.secondary)
                            .textSelection(.enabled).multilineTextAlignment(.center)
                    }
                    Button(L("Report a Problem…")) { ReportWindow.show() }
                        .buttonStyle(.link).font(.jukto(11))
                    Link(L("Made by {0}", JuktoConstants.author), destination: JuktoConstants.telegramURL)
                        .font(.jukto(11))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(width: 440, height: 640)
        .overlay { ToastOverlay() }
    }
}
