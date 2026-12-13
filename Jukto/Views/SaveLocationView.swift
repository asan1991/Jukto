import SwiftUI

struct SaveLocationView: View {
    @EnvironmentObject var main: MainViewModel
    var body: some View {
        Button { main.chooseDirectory() } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                Text(main.saveDirectory.lastPathComponent).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(PillButtonStyle(large: true))
        .help(main.saveDirectory.path)
    }
}
