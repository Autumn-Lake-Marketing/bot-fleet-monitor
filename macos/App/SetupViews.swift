import AppKit
import SwiftUI
import UserNotifications

// First-run setup, Settings, and the "not v2 yet" screen. Fleet needs the dashboard URL and the read
// key; the Sessions section needs the sessions dashboard URL (Settings) and the cc-sessions Keychain
// item. There is no dashboard password and no web view.

struct SetupView: View {
    @ObservedObject var model: FleetModel
    @State private var urlText = BaseURL.saved?.absoluteString ?? BaseURL.suggested
    @State private var keyText = ""
    @State private var result = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bot Fleet")
                .font(.largeTitle)
            Text("This window is the dashboard. The menu bar keeps a count of what needs you. The app never messages a bot.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Dashboard URL")
                .font(.headline)
            TextField("https://…", text: $urlText)
                .textFieldStyle(.roundedBorder)
            Text("Read key")
                .font(.headline)
            SecureField("Paste the read key", text: $keyText)
                .textFieldStyle(.roundedBorder)
            Text("The key stays in the Keychain. It can only read the dashboard.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !result.isEmpty {
                Text(result)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Test connection") { Task { await test() } }
                    .disabled(busy)
                Button("Save and open") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
        }
        .padding(36)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func test() async {
        busy = true
        let typed = cleanKey(keyText)
        result = await model.test(url: urlText, key: typed.isEmpty ? (KeychainStore.load() ?? "") : typed)
        busy = false
    }

    /// Checks the URL and the key before storing either, so a bad key never leaves a new URL saved.
    private func save() async {
        guard BaseURL.normalize(urlText) != nil else {
            result = "Use an https URL, or http://127.0.0.1."
            return
        }
        let typed = cleanKey(keyText)
        if !typed.isEmpty {
            guard typed.count >= 32, KeychainStore.save(typed) else {
                result = "Couldn't store that read key."
                return
            }
            keyText = ""
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        } else if KeychainStore.load() == nil {
            result = "Paste the read key, then save."
            return
        }
        _ = model.saveServer(urlText)
        result = "Saved. Checking the server…"
        await model.refresh()
        if model.httpStatus == 200 {
            result = ""
        } else if model.httpStatus == 404 {
            result = "Saved. This server doesn't have Bot Fleet v2 yet."
        }
    }
}

struct MissingV2View: View {
    @ObservedObject var model: FleetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("This server doesn't have Bot Fleet v2 yet")
                .font(.title)
                .fixedSize(horizontal: false, vertical: true)
            Text("GET /api/v1/state returned 404. The address is still the older dashboard, so this window has nothing to show. Avi deploys v2 from his usual place. The menu bar starts counting once that endpoint exists.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Check again") { Task { await model.refresh() } }
                Button("Change server") {
                    BaseURL.clear()
                    model.forgetServerData()
                    Task { await model.refresh() }
                }
            }
        }
        .padding(36)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

struct SettingsView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var sessions: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = BaseURL.saved?.absoluteString ?? BaseURL.suggested
    @State private var keyText = ""
    @State private var sessionsText = SessionsURL.saved?.absoluteString ?? ""
    @State private var result = ""
    @State private var busy = false
    @State private var hasToken = SessionKeychain.token() != nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bot Fleet").font(.title2)
            Text("Read-only. The app reads Fleet and the sessions dashboard; it never messages a bot.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Fleet").font(.headline)
            Text("Dashboard URL")
            TextField("https://…", text: $urlText)
                .textFieldStyle(.roundedBorder)
            Text("Read key")
            SecureField(KeychainStore.load() == nil ? "Paste the read key" : "Stored in the Keychain", text: $keyText)
                .textFieldStyle(.roundedBorder)
            Divider().padding(.vertical, 2)
            Text("Sessions").font(.headline)
            Text("Sessions dashboard URL")
            TextField("https://… (the Session Monitor dashboard)", text: $sessionsText)
                .textFieldStyle(.roundedBorder)
            Text(tokenLine)
                .font(.caption)
                .foregroundStyle(hasToken ? Color.secondary : Theme.fg(.amber))
                .fixedSize(horizontal: false, vertical: true)
            if !result.isEmpty {
                Text(result).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Test") { Task { await test() } }
                    .disabled(busy)
                Button("Save") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
                Spacer()
                Button("Forget key") {
                    KeychainStore.delete()
                    model.forgetServerData()
                    keyText = ""
                    result = "Read key removed from the Keychain."
                    Task { await model.refresh() }
                }
                Button("Close") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var tokenLine: String {
        hasToken
            ? "The token comes from the Keychain item cc-sessions (Session Monitor's). The app only reads it."
            : "No Keychain item named cc-sessions. Add Session Monitor's token as a generic password with service cc-sessions."
    }

    private func test() async {
        busy = true
        let typed = cleanKey(keyText)
        result = await model.test(url: urlText, key: typed.isEmpty ? (KeychainStore.load() ?? "") : typed)
        hasToken = SessionKeychain.token() != nil
        busy = false
    }

    /// Checks the URLs and the key before storing anything, so a bad key never leaves a new URL saved.
    private func save() async {
        guard BaseURL.normalize(urlText) != nil else {
            result = "Use an https URL, or http://127.0.0.1."
            return
        }
        let sessionsRaw = sessionsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sessionsRaw.isEmpty || BaseURL.normalize(sessionsRaw) != nil else {
            result = "Use an https URL for the sessions dashboard, or leave it empty."
            return
        }
        let typed = cleanKey(keyText)
        if !typed.isEmpty && typed.count < 32 {
            result = "The read key is too short."
            return
        }
        if !typed.isEmpty {
            guard KeychainStore.save(typed) else {
                result = "Couldn't store that read key."
                return
            }
            keyText = ""
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        _ = model.saveServer(urlText)
        let before = SessionsURL.saved
        SessionsURL.save(sessionsRaw)
        if SessionsURL.saved != before { sessions.reset() }
        sessionsText = SessionsURL.saved?.absoluteString ?? ""
        hasToken = SessionKeychain.token() != nil
        result = "Saved."
        await model.refresh()
    }
}

/// A pasted key without the newline or spaces that come along when it is copied from a file.
private func cleanKey(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
}
