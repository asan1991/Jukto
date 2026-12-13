import SwiftUI

struct DownloadSection: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var downloads: DownloadViewModel

    var body: some View {
        HStack(spacing: 10) {
            SaveLocationView()
            Spacer(minLength: 0)
            Button {
                guard let md = main.metadata else { return }
                downloads.enqueue(md, options: main.options, directory: main.saveDirectory)
                main.reset()
            } label: {
                Label(main.options.isExtrasOnly ? "Download Selected" : (main.options.clipEnabled ? "Download Trimmed" : "Download"),
                      systemImage: "arrow.down.circle")
            }
            .buttonStyle(PillButtonStyle(prominent: true, large: true))
            .keyboardShortcut(.defaultAction)
            .disabled(main.metadata == nil || (main.options.isExtrasOnly && !main.options.hasExtras))
        }
    }
}
