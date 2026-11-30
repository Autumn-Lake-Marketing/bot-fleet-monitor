import AppKit
import Foundation
import UserNotifications

/// Why the last read did not produce fresh data. The last good data stays on screen.
enum FetchProblem: Equatable {
    case offline(String)
    case unauthorized
    case notV2
    case server(Int)
    case decode
    case badURL

    var title: String {
        switch self {
        case .offline: return "Offline"
        case .unauthorized: return "Read key refused"
        case .notV2: return "Not Bot Fleet v2"
        case .server: return "Fleet error"
        case .decode: return "Unreadable reply"
        case .badURL: return "Bad dashboard URL"
        }
    }

    var detail: String {
        switch self {
        case .offline(let why): return why
        case .unauthorized: return "Fleet refused the read key. Paste it again in Settings."
        case .notV2: return "GET /api/v1/state returned 404. This server is still the older dashboard."
        case .server(let code): return "Fleet answered HTTP \(code)."
        case .decode: return "Fleet sent data this version of the app can't read."
        case .badURL: return "The dashboard URL in Settings is not usable."
        }
    }
}

/// Reads GET /api/v1/state with the read key every 20 seconds (URLSession only, no web view),
/// plus right away on launch, wake and Refresh. Read-only: it never messages a bot and never writes.
@MainActor
final class FleetModel: ObservableObject {
    static let pollSeconds: Double = 20

    @Published var state: FleetState?
    @Published var problem: FetchProblem?
    /// Server time of the last good read.
    @Published var lastSuccess: Date?
    @Published var configured: Bool
    @Published var showSettings = false
    /// Last HTTP status from /api/v1/state. 404 means the server is not v2 yet.
    @Published var httpStatus: Int?
    /// Ticks with every poll so ages move even when nothing changed.
    @Published private(set) var tick = Date()

    /// Server clock minus local clock, from the last good reply.
    private var skewMs: Double = 0
    /// CI snapshots freeze the clock at the sample's `now`.
    private var fixedNow: Double?
    private var loop: Task<Void, Never>?
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var primed = UserDefaults.standard.bool(forKey: "botfleet.needsPrimed")
    /// Dismissed Needs you reports (`dismissKey` → when, server ms). Kept in UserDefaults, pruned on each read.
    @Published private(set) var dismissed: [String: Double] =
        (UserDefaults.standard.dictionary(forKey: "botfleet.dismissedNeeds") as? [String: Double]) ?? [:]
    private var seen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "botfleet.needsSeen") ?? [])

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init() {
        configured = BaseURL.saved != nil && KeychainStore.load() != nil
        // Builds before 2.2 could store a control key for Save for later. Nothing uses it now, and
        // there is no Settings field left to remove it, so the write-capable key is not left behind.
        KeychainStore.delete(account: "control-key")
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Give Wi-Fi a moment to come back, or the first read after wake reports Offline.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.poke()
            }
        })
        poke()
    }

    /// For CI snapshots: fixed data, frozen clock, no network.
    init(preview: FleetState, problem: FetchProblem? = nil) {
        configured = true
        state = preview
        self.problem = problem
        httpStatus = 200
        fixedNow = preview.now
        dismissed = [:]
        lastSuccess = Fmt.date(preview.now - (problem == nil ? 8_000 : 6 * 60_000))
    }

    /// Current time in server milliseconds.
    var now: Double { fixedNow ?? (Date().timeIntervalSince1970 * 1000 + skewMs) }

    var needsSetup: Bool { !configured }
    var reachable: Bool { problem == nil && state != nil }
    /// Bots on either account waiting on Avi's answer. The strip, menu bar and notifications use it.
    /// Dismissed reports are left out of all of them.
    var items: [NeedsYouItem] { NeedsYou.visible(allItems, dismissed: dismissed) }
    /// Everything waiting, dismissed or not.
    var allItems: [NeedsYouItem] { NeedsYou.list(state?.bots ?? []) }
    /// Waiting reports Avi dismissed, for "Show again".
    var dismissedCount: Int { allItems.count - items.count }
    var badge: String { NeedsYou.badge(items, reachable: reachable) }

    var status: String {
        if !configured { return "Add the dashboard URL and read key to start." }
        switch problem {
        case .some(.notV2): return "This server doesn't have Bot Fleet v2 yet."
        case .some(.unauthorized): return "The read key was refused."
        case .some(.offline): return "Can't reach Fleet."
        case .some(.server(let code)): return "Fleet replied \(code)."
        case .some(.decode): return "Fleet sent data this app can't read."
        case .some(.badURL): return "The dashboard URL is not usable."
        case .none:
            guard state != nil else { return "Connecting…" }
            return items.isEmpty ? "Nothing needs you." : "\(items.count) need you."
        }
    }

    /// Refresh now and restart the 20-second cadence.
    func poke() {
        guard fixedNow == nil else { return }
        // Drop the reply of any read in flight, so a cancelled request never shows as Offline.
        generation += 1
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(nanoseconds: UInt64(Self.pollSeconds * 1_000_000_000))
            }
        }
    }

    func refresh() async {
        guard fixedNow == nil else { return }
        generation += 1
        let mine = generation
        tick = Date()
        configured = BaseURL.saved != nil && KeychainStore.load() != nil
        guard let base = BaseURL.saved, let key = KeychainStore.load() else {
            state = nil
            problem = nil
            httpStatus = nil
            return
        }
        guard let endpoint = BaseURL.stateURL(base) else {
            problem = .badURL
            httpStatus = nil
            return
        }
        let result = await fetch(endpoint, key: key)
        guard mine == generation, !Task.isCancelled else { return }
        switch result {
        case .cancelled:
            return
        case .success(let reply, let code):
            let fresh = reply
            httpStatus = code
            skewMs = fresh.now - Date().timeIntervalSince1970 * 1000
            let waiting = NeedsYou.list(fresh.bots)
            setDismissed(NeedsYou.prune(dismissed, current: waiting, now: fresh.now))
            noteNewItems(NeedsYou.visible(waiting, dismissed: dismissed), all: waiting)
            state = fresh
            problem = nil
            lastSuccess = Fmt.date(fresh.now)
            tick = Date()
        case .failure(let failure, let code):
            httpStatus = code
            problem = failure
            if failure == .notV2 { state = nil }
        }
    }

    private enum Outcome {
        case success(FleetState, Int)
        case failure(FetchProblem, Int?)
        case cancelled
    }

    private func fetch(_ endpoint: URL, key: String) async -> Outcome {
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("BotFleet-Mac/2.2", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200:
                guard let decoded = try? JSONDecoder().decode(FleetState.self, from: data) else {
                    return .failure(.decode, code)
                }
                return .success(decoded, code)
            case 401, 403: return .failure(.unauthorized, code)
            case 404: return .failure(.notV2, code)
            default: return .failure(.server(code), code)
            }
        } catch let error as URLError where error.code == .cancelled {
            return .cancelled
        } catch is CancellationError {
            return .cancelled
        } catch let error as URLError {
            return .failure(.offline(Self.describe(error)), nil)
        } catch {
            return .failure(.offline("Can't reach Fleet."), nil)
        }
    }

    static func describe(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost: return "This Mac is offline."
        case .timedOut: return "Fleet didn't answer within 15 seconds."
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return "Can't reach the dashboard URL."
        case .secureConnectionFailed, .serverCertificateUntrusted: return "The secure connection to Fleet failed."
        default: return "Can't reach Fleet."
        }
    }

    /// Settings → Test. Never stores anything.
    func test(url raw: String, key: String) async -> String {
        guard let base = BaseURL.normalize(raw) else { return "Use an https URL, or http://127.0.0.1." }
        guard key.count >= 32 else { return "The read key is too short." }
        guard let endpoint = BaseURL.stateURL(base) else { return "The dashboard URL is not usable." }
        switch await fetch(endpoint, key: key) {
        case .success(let state, _):
            return "Connected. \(NeedsYou.list(state.bots).count) waiting on you."
        case .failure(.notV2, _):
            return "This server doesn't have Bot Fleet v2 yet. /api/v1/state returned 404."
        case .failure(.unauthorized, _):
            return "Reached Fleet. The read key was refused."
        case .failure(.server(let code), _):
            return "Reached Fleet. It replied \(code)."
        case .failure(.decode, _):
            return "Reached Fleet, but couldn't read its reply."
        case .failure(let other, _):
            return other.detail
        case .cancelled:
            return "Cancelled."
        }
    }

    /// Saves the dashboard URL (origin only). A different server drops the old one's data first.
    func saveServer(_ raw: String) -> Bool {
        let previous = BaseURL.saved
        guard let saved = BaseURL.save(raw) else { return false }
        if saved != previous { forgetServerData() }
        return true
    }

    /// Settings pointed the app at another server: drop the old server's data and notification
    /// baseline so nothing from it is shown as "last good" Fleet data.
    func forgetServerData() {
        generation += 1
        state = nil
        problem = nil
        lastSuccess = nil
        httpStatus = nil
        primed = false
        seen = []
        setDismissed([:])
        UserDefaults.standard.set(false, forKey: "botfleet.needsPrimed")
        UserDefaults.standard.removeObject(forKey: "botfleet.needsSeen")
    }

    /// The row's X: hide this waiting_user report until the bot reports a new one.
    func dismiss(_ item: NeedsYouItem) {
        var next = dismissed
        next[item.dismissKey] = now
        setDismissed(next)
    }

    /// "Show again": bring back every dismissed report.
    func restoreDismissed() { setDismissed([:]) }

    private func setDismissed(_ next: [String: Double]) {
        guard next != dismissed else { return }
        dismissed = next
        if fixedNow != nil { return } // snapshots never touch UserDefaults
        if next.isEmpty { UserDefaults.standard.removeObject(forKey: "botfleet.dismissedNeeds") }
        else { UserDefaults.standard.set(next, forKey: "botfleet.dismissedNeeds") }
    }

    /// A notification when a bot newly starts waiting on Avi. The first good read is a baseline.
    /// `all` (dismissed included) becomes the baseline, so "Show again" never rings for an old report.
    private func noteNewItems(_ next: [NeedsYouItem], all: [NeedsYouItem]) {
        let ids = Set(all.map(\.dismissKey))
        defer {
            seen = ids
            primed = true
            UserDefaults.standard.set(Array(ids), forKey: "botfleet.needsSeen")
            UserDefaults.standard.set(true, forKey: "botfleet.needsPrimed")
        }
        let fresh = NeedsYou.newcomers(next, seen: seen, primed: primed)
        guard !fresh.isEmpty else { return }
        let content = UNMutableNotificationContent()
        if fresh.count == 1, let only = fresh.first {
            content.title = "\(only.name) needs you"
            content.body = [only.account.label, only.step].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            content.title = "\(fresh.count) bots need you"
            content.body = fresh.prefix(3).map { "\($0.name) (\($0.account.label))" }.joined(separator: ", ")
        }
        let request = UNNotificationRequest(identifier: "botfleet.attention", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// Never follow a redirect: a key goes only to the origin it was saved for. A 3xx shows as a server error.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
