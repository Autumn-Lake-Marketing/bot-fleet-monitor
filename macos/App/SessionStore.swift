import AppKit
import Foundation
import Security

// The Sessions section's data, ported from Session Monitor 3.3 (build 20) App/Store.swift: polls
// GET /api/sessions with If-None-Match and dismisses with POST /api/dismiss, signed with the
// `x-vercel-protection-bypass` token from the login Keychain item `cc-sessions`. The dashboard URL
// is a Setting (SessionsURL), never hard-coded. b20's widget feed is not ported (no widget here).

/// Why the last sessions read didn't produce fresh data. The last good data stays on screen.
enum SessionProblem: Equatable {
    case notConfigured, noToken, signIn, offline(String), server(Int), decode

    var title: String {
        switch self {
        case .notConfigured: return "No sessions dashboard"
        case .noToken: return "No token"
        case .signIn: return "Token rejected"
        case .offline: return "Offline"
        case .server: return "Dashboard error"
        case .decode: return "Unreadable data"
        }
    }

    var detail: String {
        switch self {
        case .notConfigured: return "Set the sessions dashboard URL in Settings."
        case .noToken: return "No Keychain item named cc-sessions (or access was denied). If macOS asks, choose Always Allow."
        case .signIn: return "The dashboard rejected the cc-sessions token. Check the Keychain item."
        case .offline(let m): return m
        case .server(let c): return "The dashboard answered HTTP \(c)."
        case .decode: return "The dashboard sent data this version can't read."
        }
    }
}

struct SessionToast: Equatable {
    var text: String
    var undo: String? = nil
    var bad = false
}

/// Cadence follows what Avi can see: 15 s with the app in front, 60 s in the background, exponential
/// backoff up to 5 min on errors, and an immediate refresh on activation or wake.
@MainActor
final class SessionStore: ObservableObject {
    enum Visibility { case front, background }

    @Published var doc: SessionsDoc?
    @Published var problem: SessionProblem?
    @Published var noData = false
    @Published var loading = false
    @Published var lastOK: Date?
    @Published var open: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "botfleet.sessions.openRows") ?? [])
    @Published var showRecent = UserDefaults.standard.bool(forKey: "botfleet.sessions.showRecent")
    @Published var showDismissed = false
    @Published var toast: SessionToast?
    /// Optimistic dismiss (true) / restore (false) until the server agrees.
    @Published var pending: [String: Bool] = [:]
    /// Sessions with a dismiss or restore POST still on the wire. Their ✕ / Restore / Dismiss buttons
    /// are disabled until it lands, so a second click is never silently dropped.
    @Published private(set) var sending: Set<String> = []

    /// Coming to the front reads at once, except while setup is missing: with no token each read may
    /// bring up the Keychain prompt, so only Refresh, Retry and Settings ask again.
    var visibility: Visibility = .front {
        didSet {
            if visibility == .front && oldValue != .front && problem != .noToken && problem != .notConfigured { poke() }
        }
    }
    private let tokenProvider: () -> String?
    private let baseProvider: () -> URL?
    private var token: String?
    private var etag: String?
    private var fails = 0
    private var loop: Task<Void, Never>?
    /// Bumped when the URL changes, so a reply for the old dashboard is dropped.
    private var generation = 0
    /// Bumped only when the dashboard URL changes, so a dismiss answered by the old one is ignored.
    private var epoch = 0
    private var observers: [NSObjectProtocol] = []
    private let snapshot: Bool
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        // The bypass token goes only to the saved origin, never along a redirect.
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init(token: @escaping () -> String? = SessionKeychain.token, base: @escaping () -> URL? = { SessionsURL.saved }) {
        tokenProvider = token
        baseProvider = base
        snapshot = false
        let app = NotificationCenter.default
        observers.append(app.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.visibility = .front }
        })
        observers.append(app.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.visibility = .background }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                // Like activation: no Keychain prompt on wake while setup is missing.
                guard let self, self.problem != .noToken, self.problem != .notConfigured else { return }
                self.poke()
            }
        })
        poke()
    }

    /// For CI snapshots: fixed data, no network.
    init(preview: SessionsDoc?, problem: SessionProblem? = nil) {
        tokenProvider = { nil }
        baseProvider = { nil }
        snapshot = true
        doc = preview
        self.problem = problem
        lastOK = preview == nil ? nil : SClock.now
    }

    // MARK: polling

    /// Refresh now and restart the cadence.
    func poke() {
        guard !snapshot else { return }
        // A read in flight belongs to the old loop: drop its reply so this one always runs.
        generation += 1
        loading = false
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.load()
                let d = self.nextDelay()
                try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
            }
        }
    }

    func nextDelay() -> TimeInterval {
        // No token: each try may ask macOS for Keychain access, so ask rarely (Refresh or Settings ask now).
        if problem == .noToken { return 120 }
        if let p = problem, p != .notConfigured { return min(300, 15 * pow(2, Double(max(0, fails - 1)))) }
        switch visibility {
        case .front: return 15
        case .background: return 60
        }
    }

    /// Settings changed the dashboard URL: forget the old dashboard's data and read the new one.
    func reset() {
        generation += 1
        epoch += 1
        sending = []
        fails = 0
        doc = nil
        etag = nil
        token = nil
        noData = false
        problem = nil
        lastOK = nil
        pending = [:]
        toast = nil
        loading = false
        poke()
    }

    /// The row on the web dashboard, for "Open on the web dashboard".
    func webURL(row id: String) -> URL? {
        guard let base = baseProvider() else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let safe = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return SessionsURL.endpoint(base, "/#row-" + safe)
    }

    func load(force: Bool = false) async {
        guard !snapshot else { return }
        if loading && !force { return }
        guard let base = baseProvider(), let url = SessionsURL.endpoint(base, "/api/sessions") else { fail(.notConfigured); return }
        guard let tok = token ?? tokenProvider() else { fail(.noToken); return }
        // A forced read (after a dismiss) supersedes one in flight; its late reply is dropped.
        if force {
            generation += 1
            loading = false
        }
        token = tok
        var req = URLRequest(url: url)
        req.setValue(tok, forHTTPHeaderField: "x-vercel-protection-bypass")
        req.setValue("application/json", forHTTPHeaderField: "accept")
        req.setValue("BotFleet-Mac/2.2", forHTTPHeaderField: "User-Agent")
        if let e = etag, doc != nil, !force { req.setValue(e, forHTTPHeaderField: "If-None-Match") }
        let mine = generation
        loading = true
        defer { if mine == generation { loading = false } }
        do {
            let (data, resp) = try await session.data(for: req)
            guard mine == generation else { return }
            let http = resp as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if let d = SFmt.parseHTTPDate(http?.value(forHTTPHeaderField: "Date")) { SClock.learn(server: d) }
            let json = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("json")
            switch code {
            case 304:
                succeed()
            case 200 where json:
                guard let d = try? JSONDecoder().decode(SessionsDoc.self, from: data) else { fail(.decode); return }
                if let st = SFmt.date(d.server_time) { SClock.learn(server: st) }
                doc = d
                etag = http?.value(forHTTPHeaderField: "ETag")
                noData = false
                var still: [String: Bool] = [:]
                for (id, want) in pending where d.hidden.contains(where: { $0.id == id }) != want { still[id] = want }
                pending = still
                succeed()
            // Vercel's protection answers a bad token with its sign-in page or a redirect (never followed).
            case 200, 301, 302, 303, 307, 308, 401, 403:
                token = nil
                fail(.signIn)
            case 404:
                noData = true
                doc = nil
                etag = nil
                succeed()
            default:
                fail(.server(code))
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || mine != generation { return }
            if let u = error as? URLError { fail(.offline(Self.describe(u))) } else { fail(.offline("Can't reach the dashboard.")) }
        }
    }

    static func describe(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost: return "This Mac is offline."
        case .timedOut: return "The dashboard didn't answer in 20 s."
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return "Can't reach the dashboard."
        default: return "Can't reach the dashboard."
        }
    }

    private func succeed() {
        lastOK = Date()
        fails = 0
        problem = nil
    }

    private func fail(_ p: SessionProblem) {
        // Setup states are not failures of the dashboard: they never grow the backoff.
        if p != .notConfigured && p != .noToken { fails += 1 }
        if problem != p { problem = p }
    }

    // MARK: actions

    func toggle(_ id: String) {
        if open.contains(id) { open.remove(id) } else { open.insert(id) }
        UserDefaults.standard.set(Array(open), forKey: "botfleet.sessions.openRows")
    }

    func setShowRecent(_ v: Bool) {
        showRecent = v
        UserDefaults.standard.set(v, forKey: "botfleet.sessions.showRecent")
    }

    /// Lists with optimistic dismiss/restore applied until the server agrees.
    var lists: (main: [FullSession], recent: [FullSession], hidden: [FullSession]) {
        guard let d = doc else { return ([], [], []) }
        if pending.isEmpty { return (d.main, d.recent, d.hidden) }
        let main = d.main.filter { pending[$0.id] != true }
        var recent = d.recent.filter { pending[$0.id] != true }
        var hidden = d.hidden.filter { pending[$0.id] != false }
        for (id, want) in pending {
            guard var s = d.all.first(where: { $0.id == id }) else { continue }
            if want, !hidden.contains(where: { $0.id == id }) { s.dismissed_at = SFmt.isoString(SClock.now); hidden.insert(s, at: 0) }
            if !want, !main.contains(where: { $0.id == id }), !recent.contains(where: { $0.id == id }) { s.dismissed_at = nil; recent.insert(s, at: 0) }
        }
        return (main, recent, hidden)
    }

    func dismiss(_ s: FullSession, undo: Bool) {
        // One POST per session at a time: a Restore sent before its Dismiss lands could cross it on the wire.
        guard !sending.contains(s.id) else { return }
        pending[s.id] = !undo
        guard !snapshot else { return }
        sending.insert(s.id)
        let mine = epoch
        Task { [weak self] in
            guard let self else { return }
            let result = await self.postDismiss(s.id, undo: undo)
            guard mine == self.epoch else { return }
            self.sending.remove(s.id)
            guard result == .ok else {
                self.pending[s.id] = nil
                if result == .signIn {
                    // Same as a rejected read: forget the cached token and say so on the Sessions banner.
                    self.token = nil
                    self.fail(.signIn)
                }
                let why = result == .signIn ? " The dashboard rejected the cc-sessions token." : " Try again."
                self.showToast(SessionToast(text: (undo ? "Couldn't restore." : "Couldn't dismiss.") + why, bad: true))
                return
            }
            if !undo { self.showToast(SessionToast(text: "Dismissed “\(s.title)”", undo: s.id)) }
            else if self.toast?.undo == s.id { self.toast = nil }
            await self.load(force: true)
        }
    }

    func undoToast() {
        guard let id = toast?.undo, !sending.contains(id), let s = doc?.all.first(where: { $0.id == id }) else { return }
        toast = nil
        dismiss(s, undo: true)
    }

    private enum PostResult { case ok, signIn, failed }

    /// A 200 with Vercel's HTML sign-in page, a redirect (never followed) or 401/403 is a rejected token.
    private func postDismiss(_ id: String, undo: Bool) async -> PostResult {
        guard let base = baseProvider(), let url = SessionsURL.endpoint(base, "/api/dismiss"),
              let tok = token ?? tokenProvider(),
              let body = try? JSONSerialization.data(withJSONObject: ["id": id, "undo": undo]) else { return .failed }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(tok, forHTTPHeaderField: "x-vercel-protection-bypass")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("BotFleet-Mac/2.2", forHTTPHeaderField: "User-Agent")
        guard let (_, resp) = try? await session.data(for: req), let http = resp as? HTTPURLResponse else { return .failed }
        let html = (http.value(forHTTPHeaderField: "Content-Type") ?? "").contains("html")
        switch http.statusCode {
        case 200 where !html: return .ok
        case 200, 301, 302, 303, 307, 308, 401, 403: return .signIn
        default: return .failed
        }
    }

    private func showToast(_ t: SessionToast) {
        toast = t
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if self?.toast == t { self?.toast = nil }
        }
    }
}

enum SessionKeychain {
    static let service = "cc-sessions"

    /// The dashboard bypass token from the login Keychain (service "cc-sessions", made for Session
    /// Monitor). Read only; never logged, stored elsewhere or written.
    static func token() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
