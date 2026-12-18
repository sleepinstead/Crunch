import AppKit
import SwiftUI

// Contact, inside Crunch: what it's about, the message, an email for a reply (optional), Send.
// Messages go to the same Formspree form the website uses.

extension AppModel {
    func showContact() {
        if settingsOpen { closeSettings() }
        showMain()
        menu = nil
        popover = nil
        contactOpen = true
    }
}

/// Contact from anywhere (the Help menu, Settings, its shortcut).
@MainActor func openContact() { (NSApp.delegate as? AppDelegate)?.model?.showContact() }

enum ContactForm {
    static let url = URL(string: "https://formspree.io/f/xaejwewz")!
    static let messageLimit = 5000
    static let emailLimit = 254

    enum Result: Equatable { case sent, email, busy, failed }

    /// The topics, as the website has them: the value sent, the word shown, the message's prompt.
    static let topics: [(value: String, label: String, prompt: String)] = [
        ("Bug", "Bug", "What happened, and what were you doing?"),
        ("Question", "Question", "What would you like to know?"),
        ("Feature", "Idea", "What would you like Crunch to do?"),
        ("Other", "Other", "Write your message"),
    ]

    static func send(topic: String, message: String, email: String?, version: String) async -> Result {
        var fields: [String: String] = [
            "type": "Contact", "topic": topic, "_subject": "Crunch app message · \(topic)", "message": message,
            "app": "Crunch \(version)", "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        if let email { fields["email"] = email; fields["_replyto"] = email }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: fields)
        req.timeoutInterval = 15
        req.httpShouldHandleCookies = false
        guard let (data, response) = try? await URLSession.shared.data(for: req) else { return .failed }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return .sent }
        if status == 429 { return .busy }
        // Formspree names the field it refused: a bad email address.
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let errors = obj["errors"] as? [[String: Any]],
           errors.contains(where: { ["email", "_replyto"].contains($0["field"] as? String ?? "") }) { return .email }
        return .failed
    }
}

struct ContactDialog: View {
    let onClose: () -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var topic = "Other"
    @State private var message = ""
    @State private var email = ""
    @State private var emailFocused = false
    @State private var sending = false
    @State private var problem: String?
    @State private var sent = false
    @FocusState private var writing: Bool

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !trimmed.isEmpty && !sending && trimmed.count <= ContactForm.messageLimit }

    var body: some View {
        DialogBox(width: 460) {
            if sent {
                VStack(alignment: .leading, spacing: 0) {
                    DialogTitle(text: "Thanks for writing")
                    DialogText(text: email.isEmpty ? "Your message is on its way." : "Your message is on its way. The reply will go to \(email.trimmingCharacters(in: .whitespaces)).")
                    HStack { Spacer(); Button("Done", action: onClose).buttonStyle(BtnStyle(kind: .primary)) }.padding(.top, 20)
                }
                .focusScope("contact-sent", onEscape: onClose, defaultAction: onClose)
            } else {
                form
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(text: "Contact Crunch")
            DialogText(text: "Ask a question, report a bug or share an idea. It goes straight to the person who makes Crunch.")

            // What it's about.
            HStack(spacing: 2) {
                ForEach(ContactForm.topics, id: \.value) { tp in
                    let on = topic == tp.value
                    Button { topic = tp.value } label: {
                        Text(tp.label).font(.jakarta(TypeSize.body, on ? 600 : 500))
                            .foregroundStyle(on ? t.text : t.text2)
                            .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 28)
                            .background {
                                if on {
                                    RoundedRectangle(cornerRadius: Metric.Radius.inner, style: .continuous).fill(t.dark ? Color.white.opacity(0.16) : Color.white)
                                        .shadow(color: .black.opacity(t.dark ? 0.25 : 0.08), radius: 0.5, y: 0.5)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Plain(radius: Metric.Radius.inner, group: "contact-topic", selectsOnFocus: true, selected: on))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.group, style: .continuous).fill(t.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)))
            .padding(.top, 16)

            // The message.
            ZStack(alignment: .topLeading) {
                if message.isEmpty {
                    Text(ContactForm.topics.first { $0.value == topic }?.prompt ?? "").font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text3)
                        .padding(.horizontal, 12).padding(.vertical, 9).allowsHitTesting(false)
                }
                SwiftUI.TextEditor(text: $message)
                    .font(.jakarta(TypeSize.body, 400))
                    .foregroundStyle(t.text)
                    .scrollContentBackground(.hidden)
                    .focused($writing)
                    .padding(.horizontal, 7).padding(.vertical, 8)
                    .accessibilityLabel("Message")
            }
            .frame(height: 140)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
            .overlay(RoundedRectangle(cornerRadius: Metric.Radius.field).strokeBorder(writing ? t.accent : t.border, lineWidth: writing ? 1.5 : 1))
            .padding(.top, 10)

            // An email, for a reply.
            DialogField(placeholder: "Your email, for a reply (optional)", accessibilityName: "Email", text: $email, focused: $emailFocused, tone: t,
                        onSubmit: send, onCancel: onClose, autoFocus: false)
                .modifier(FieldStyle(focused: emailFocused))
                .focusItem("contact-email", ring: false, onFocus: { emailFocused = true }, focusedNow: emailFocused)
                .padding(.top, 10)

            if let problem {
                Text(problem).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.danger).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text("Sent with Crunch \(model.updater.current) and your macOS version.").font(.jakarta(TypeSize.micro, 500)).foregroundStyle(t.text3)
                Spacer()
                Button("Cancel", action: onClose).buttonStyle(BtnStyle(kind: .secondary))
                Button(sending ? "Sending…" : "Send", action: send).buttonStyle(BtnStyle(kind: .primary)).disabled(!canSend)
            }
            .padding(.top, 18)
        }
        .focusScope("contact", onEscape: onClose)
        .onAppear { DispatchQueue.main.async { writing = true } }
    }

    private func send() {
        guard canSend else { return }
        let mail = email.trimmingCharacters(in: .whitespaces)
        if mail.count > ContactForm.emailLimit || (!mail.isEmpty && mail.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) == nil) {
            problem = "That email address doesn’t look right. Check it, or leave it empty."
            return
        }
        sending = true
        problem = nil
        let (tp, msg, version) = (topic, trimmed, model.updater.current)
        Task {
            let r = await ContactForm.send(topic: tp, message: msg, email: mail.isEmpty ? nil : mail, version: version)
            sending = false
            switch r {
            case .sent: sent = true
            case .email: problem = "That email address wasn’t accepted. Check it and try again."
            case .busy: problem = "Too many messages were sent just now. Wait a few minutes and try again."
            case .failed: problem = "The message didn’t send. Check your connection and try again."
            }
        }
    }
}
