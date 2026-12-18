import SwiftUI

struct ResponsibleUseView: View {
    let accept: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Before you download")
                .font(.title2.weight(.semibold))
            Text("Only download media you own or have permission to save. Check the source’s terms and the license for the recording.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Vidindir can’t unlock private or DRM-protected media.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("I Understand", action: accept)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .interactiveDismissDisabled()
    }
}
