import SwiftUI

/// Asked right after a new page is added (camera or library): the artwork as large as the screen allows,
/// with a name field above the keyboard. Continuing with the field empty keeps the default name ("Page Dec 16").
struct NamePageView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text("Name this page")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    TextField(item.name, text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(finish)
                        .textInputAutocapitalization(.words)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    Button(action: finish) {
                        Text("Continue")
                            .font(.headline)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(maxWidth: 600)                 // on iPad, a field of a sensible width under the picture
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .onAppear {
            // the keyboard comes up once the screen has finished sliding in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
        }
    }

    /// The cleaned page once it's ready, the photo until then.
    @ViewBuilder private var picture: some View {
        let ready = model.selection == item.id
        if ready, model.previewMode == .cleaned, let image = model.preview {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .accessibilityLabel("The new page")
        } else if ready, let image = model.originalImage {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .bottom) { ProgressView().padding(10) }
        } else {
            ProgressView()
        }
    }

    private func finish() {
        model.rename(item, to: name)          // an empty name keeps the default
        focused = false
        model.namingItem = nil
    }
}
