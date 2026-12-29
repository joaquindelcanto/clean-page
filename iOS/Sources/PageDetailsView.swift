import SwiftUI

/// A page's name and details: date or year made, media, description and notes. Opened from the page's title menu
/// and from a page's menu in the grid. Changes are kept only with Done.
struct PageDetailsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var item: PhotoItem
    @State private var name = ""
    @State private var details = PageDetails()
    @State private var hidden = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Used for the pictures you save and share.")
                }
                Section("About the piece") {
                    LabeledField("Date or year made") {
                        TextField("For example 2019, or March 2024", text: $details.dateMade)
                    }
                    LabeledField("Media") {
                        TextField("For example colored pencil on paper", text: $details.media)
                            .textInputAutocapitalization(.sentences)
                        MediaSuggestions(typed: details.media, used: model.usedMedia) { details.media = $0 }
                    }
                    LabeledField("Description") {
                        TextField("What it shows, what inspired it…", text: $details.about, axis: .vertical)
                            .lineLimit(3...10)
                    }
                    LabeledField("Artist") {
                        TextField(ArtistProfile.current.isSet ? "You (" + ArtistProfile.current.name + ")" : "You",
                                  text: $details.artist)
                            .textContentType(.name)
                        Text("Leave empty for your own work. For someone else's, their name goes on the pictures instead of yours.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Anything you want to remember", text: $details.notes, axis: .vertical)
                        .lineLimit(3...10)
                } header: {
                    Text("Notes")
                } footer: {
                    Text("The name, date, media and description are added to the pictures you save and share, so other apps can show them. Notes stay in Clean Page.")
                }
                // Visibility (Dec 29, owner's request): can be changed any time after the photo is taken
                Section {
                    Picker("Visibility", selection: $hidden) {
                        Text("Visible").tag(false)
                        Text("Hidden").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Visibility")
                } footer: {
                    Text("Hidden pages are left out of All Pages and kept in Hidden, which opens with Face ID or your passcode.")
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.rename(item, to: name)          // an empty name keeps the old one
                        item.details = details
                        let id = item.id, hide = hidden, changed = hidden != item.hidden
                        dismiss()
                        if changed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.setHidden([id], hide) } }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                name = item.name
                details = item.details
                hidden = item.hidden
            }
        }
    }
}

/// A small caption over a field, so a filled-in field still says what it is.
private struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content
        }
        .padding(.vertical, 2)
    }
}

/// Media used on other pages, offered as taps while typing (those that start with or contain what is typed).
struct MediaSuggestions: View {
    let typed: String
    let used: [String]
    let pick: (String) -> Void

    private var matches: [String] {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return used.filter { m in
            let l = m.lowercased()
            return l != t && (t.isEmpty || l.contains(t))
        }
        .prefix(6).map { $0 }
    }

    var body: some View {
        if !matches.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(matches, id: \.self) { m in
                        Button { pick(m) } label: {
                            Text(m).font(.footnote).lineLimit(1)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 2)
        }
    }
}
