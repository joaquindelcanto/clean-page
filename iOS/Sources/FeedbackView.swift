import SwiftUI

/// Send Feedback (Dec 21, 2026): a problem, an idea, a question. Lists everything that goes with the message, and
/// nothing else is sent. Opened from the help screen, or from a page ("Report a Problem with This Page…").
struct FeedbackView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let pageID: UUID?

    @State private var kind: FeedbackReport.Kind
    @State private var message = ""
    @State private var contact = ""
    @State private var includeLog = true
    @State private var includePicture: Bool
    @State private var showLog = false
    @State private var sending = false
    @State private var result: String?
    @State private var pictures: [String: String]?        // the page's pictures, made when the form opens
    @State private var previews: [String: CGImage] = [:]
    @FocusState private var typing: Bool

    private let about = Feedback.about
    private let problems = ProblemLog.entries

    init(pageID: UUID?) {
        self.pageID = pageID
        _kind = State(initialValue: pageID == nil ? .idea : .bug)
        _includePicture = State(initialValue: pageID != nil)
        _contact = State(initialValue: Feedback.lastContact)
    }

    private var page: PhotoItem? { pageID.flatMap { id in model.items.first { $0.id == id } } }
    private var canSend: Bool { !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending }
    private var contactLooksWrong: Bool {
        let c = contact.trimmingCharacters(in: .whitespaces)
        return !c.isEmpty && (!c.contains("@") || !c.contains(".") || c.contains(" "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(FeedbackReport.Kind.allCases) { k in Text(k.title).tag(k) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    TextField(placeholder, text: $message, axis: .vertical)
                        .lineLimit(5...12)
                        .focused($typing)
                } header: {
                    Text(kind == .bug ? "What happened?" : kind == .idea ? "Your idea" : kind == .question ? "Your question" : "Your message")
                } footer: {
                    if kind == .bug { Text("What you did, what you expected, and what happened instead.") }
                }
                Section {
                    TextField("Email (optional)", text: $contact)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(contactLooksWrong ? "That email address doesn't look right." : "Only if you'd like a reply.")
                        .foregroundStyle(contactLooksWrong ? .red : .secondary)
                }
                Section {
                    ForEach(about.lines, id: \.label) { line in
                        LabeledContent(line.label, value: line.value)
                    }
                    if let page {
                        Toggle(isOn: $includePicture) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("“" + page.name + "”: pictures and settings")
                                Text("The photo, the cleaned picture and the transparent one, as you see them, with the corners and adjustments, so the problem can be recreated")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if includePicture { pictureRow }
                    }
                    if !problems.isEmpty {
                        Toggle("Recent problems (" + String(problems.count) + ")", isOn: $includeLog)
                        Button(showLog ? "Hide Recent Problems" : "Show Recent Problems") { showLog.toggle() }
                        if showLog {
                            Text(problems.suffix(30).joined(separator: "\n"))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("Sent with your message")
                } footer: {
                    Text("Nothing else is sent: no other pages or photos, and no page names, descriptions or notes." + (problems.isEmpty ? "" : " “Recent problems” lists errors Clean Page ran into on this device, such as a photo it couldn't open. It never includes file or page names."))
                }
                Section {
                    Link(destination: Feedback.privacyURL) { Label("Privacy Policy", systemImage: "hand.raised") }
                } header: {
                    Text("Your privacy")
                } footer: {
                    Text(Feedback.privacySummary)
                }
            }
            .navigationTitle("Send Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else { Button("Send", action: send).disabled(!canSend || contactLooksWrong) }
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK") {}
            }
            .onAppear {
                if pageID == nil { typing = true }
                preparePictures()
            }
        }
    }

    private var placeholder: String {
        switch kind {
        case .bug: return "For example: the page's corners jump when I rotate it."
        case .idea: return "What would make Clean Page better for you?"
        case .question: return "Ask anything about Clean Page."
        case .other: return "Your message"
        }
    }

    /// The three pictures of the page, as they will be sent, with small copies to show on the form.
    private var pictureRow: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Feedback.pictureKinds, id: \.kind) { k in
                VStack(spacing: 4) {
                    ZStack {
                        if k.kind == "transparent" { Checkerboard() }
                        if let image = previews[k.kind] {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        } else if pictures == nil {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(k.title).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Original, cleaned and transparent pictures of the page")
    }

    private func preparePictures() {
        guard let page, pictures == nil else { return }
        let record = page.record, photo = page.url
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Feedback.pagePictures(record, photo: photo)
            var small: [String: CGImage] = [:]
            for (kind, data) in made { small[kind] = Feedback.preview(data) }
            DispatchQueue.main.async {
                pictures = made
                previews = small
            }
        }
    }

    private func send() {
        typing = false
        sending = true
        Feedback.lastContact = contact.trimmingCharacters(in: .whitespaces)
        var r = FeedbackReport(kind: kind, message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        r.contact = contact.trimmingCharacters(in: .whitespaces)
        r.platform = about.platform
        r.version = about.version
        r.os = about.os
        r.device = about.device
        r.details = "Pages: " + String(model.items.count) + "\nBooks: " + String(model.books.count)
            + "\nLanguage: " + (Locale.preferredLanguages.first ?? "")
        if includeLog { r.log = problems.joined(separator: "\n") }
        let photo: URL? = includePicture ? page?.url : nil
        let pageRecord: ProjectRecord? = includePicture ? page?.record : nil
        let ready: [String: String]? = pictures
        DispatchQueue.global(qos: .userInitiated).async {
            if let photo, let record = pageRecord {
                let made = ready ?? Feedback.pagePictures(record, photo: photo)
                if !made.isEmpty { r.pictures = made }
            }
            if let photo, let record = pageRecord { r.details += "\n\n" + Feedback.pageSettings(record, photo: photo) }
            let saved = Feedback.save(r)
            DispatchQueue.main.async {
                guard saved else {
                    sending = false
                    result = "Your message couldn't be saved. Is the " + about.platform + " full?"
                    return
                }
                Feedback.sendWaiting { sent, left in
                    sending = false
                    result = left == 0 ? "Thank you for the feedback!  We have received your message. ✅"
                        : "Thank you for the feedback! Your message is saved and will be sent the next time Clean Page is online."
                }
            }
        }
    }
}


