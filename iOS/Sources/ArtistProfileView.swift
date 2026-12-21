import SwiftUI

/// The artist profile: set up once on this device, then written into every picture shared or exported
/// (user, Dec 19). Shows exactly what the pictures will say.
struct ArtistProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = ArtistProfile.current
    private let firstTime = !ArtistProfile.current.isSet
    private let yearlyCheck = ArtistProfile.dueForCheck

    var body: some View {
        NavigationStack {
            Form {
                if yearlyCheck {
                    Section {
                        Label("It's been a year. Check these are still right, then tap Done.", systemImage: "calendar.badge.clock")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    TextField("Your name, as you sign your work", text: $profile.name)
                        .textContentType(.name)
                    TextField("Website or social, e.g. instagram.com/you", text: $profile.link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Email (optional)", text: $profile.email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Artist")
                } footer: {
                    Text("Added to every picture you share, so leave out anything you'd rather not give out. Saved on this device, with no account or upload.")
                }
                Section {
                    if let s = Signature.make(profile: profile, details: nil) {
                        ForEach(s.lines, id: \.label) { line in
                            LabeledContent(line.label) {
                                Text(line.value).multilineTextAlignment(.trailing)
                            }
                        }
                    } else {
                        Text("Type your name to see what your pictures will say.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Each picture you share will say")
                } footer: {
                    Text("The copyright year is the year a picture is shared. You can leave the signature off any share with Sign These Pictures. A piece someone else made can name its own artist in its details.")
                }
            }
            .navigationTitle("Artist Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(firstTime ? "Not Now" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        ArtistProfile.current = profile
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

/// The toolbar button that opens the artist profile. A dot shows while it isn't set up, or once a year when it is
/// time to check it is still right (user, Dec 20).
struct ArtistProfileButton: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var attention = ArtistProfile.needsAttention

    var body: some View {
        Button { model.showArtistProfile = true } label: {
            Image(systemName: "signature")
                .overlay(alignment: .topTrailing) {
                    if attention {
                        Circle()
                            .fill(.orange)
                            .frame(width: 9, height: 9)
                            .offset(x: 4, y: -3)
                    }
                }
        }
        .accessibilityLabel(attention ? (ArtistProfile.current.isSet ? "Artist profile, time to check it" : "Artist profile, not set up")
                                      : "Artist profile")
        .onReceive(NotificationCenter.default.publisher(for: ArtistProfile.changed)) { _ in
            attention = ArtistProfile.needsAttention
        }
        .onChange(of: phase) { _, now in if now == .active { attention = ArtistProfile.needsAttention } }
        .onChange(of: model.showArtistProfile) { _, _ in attention = ArtistProfile.needsAttention }
    }
}
