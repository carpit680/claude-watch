import Foundation

struct SessionSummary: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let project: String
    let updatedAt: Double
    let state: String
    let preview: String
    let watchCopy: Bool?
    let needsYou: Bool?
    /// Archived, deleted, or old: not in the desktop app's list. Shown behind "Show older".
    let older: Bool?
    /// Which paired Mac the session is on, filled in by the watch (nil with one Mac).
    var macName: String? = nil
}

struct Turn: Codable, Hashable {
    let role: String
    let text: String
}

struct PendingMessage: Codable, Hashable {
    let prompt: String
    let startedAt: Double
}

/// A question Claude is waiting on, with the answers offered.
struct Choices: Codable, Hashable {
    let question: String
    let options: [String]
}

struct SessionDetail: Codable {
    let id: String
    let title: String
    let project: String
    let state: String
    let watchCopy: Bool?
    let canStop: Bool?
    let turns: [Turn]
    let pending: PendingMessage?
    let error: String?
    let choices: Choices?
    /// Set while the session shows a dialog on the Mac, such as a permission prompt.
    let waitingOnMac: String?
}

/// How much of one usage limit is spent (0...1) and when it resets.
struct UsageWindow: Codable, Hashable {
    let used: Double
    let resetsAt: Double
    var resetDate: Date { Date(timeIntervalSince1970: resetsAt) }
}

/// The 5-hour session limit only shows up once Claude starts reporting it. `fable` is Fable's own
/// weekly limit, on accounts that have one.
struct UsageInfo: Codable, Hashable {
    let session: UsageWindow?
    let week: UsageWindow?
    var fable: UsageWindow? = nil
    /// The limit you'd hit first: the session window when it is reported, else the week.
    var headline: UsageWindow? { session ?? week }
}

struct WaitingSession: Codable, Hashable {
    let id: String
    let title: String
    let question: String
}

/// Everything the watch face shows, from one request.
struct BridgeStatus: Codable, Hashable {
    let needsYou: Int
    let working: Int
    let idle: Int
    let top: WaitingSession?
    let usage: UsageInfo?

    static let sample = BridgeStatus(
        needsYou: 1, working: 2, idle: 3,
        top: WaitingSession(id: "", title: "Apple Watch app", question: "Merge the two branches here?"),
        usage: UsageInfo(session: UsageWindow(used: 0.62, resetsAt: Date.now.timeIntervalSince1970 + 6000), week: UsageWindow(used: 0.38, resetsAt: Date.now.timeIntervalSince1970 + 300_000))
    )
}

/// Links the watch face and notifications use to open the app at the right place.
enum AppLink {
    static func session(_ id: String) -> URL { URL(string: "claudewatch://session/\(id)")! }
    static let home = URL(string: "claudewatch://sessions")!

    static func sessionID(from url: URL) -> String? {
        guard url.scheme == "claudewatch", url.host == "session" else { return nil }
        let id = url.lastPathComponent
        return id.isEmpty || id == "/" ? nil : id
    }
}

extension Error {
    /// A request dropped because the view that made it went away or restarted, not a real failure.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}

struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the bridge server running on the Mac.
enum Bridge {
    private struct SessionList: Codable { let sessions: [SessionSummary] }
    private struct Started: Codable { let id: String; let title: String? }
    private struct Failure: Codable { let error: String }
    private struct Rotated: Codable { let token: String }

    /// Settings shared by the app and the watch face, so both use the same address and token.
    static let shared = UserDefaults(suiteName: appGroup) ?? .standard

    /// group.<BUNDLE_PREFIX>, worked out from this target's bundle id (see Base.xcconfig).
    private static var appGroup: String {
        var id = Bundle.main.bundleIdentifier ?? ""
        for suffix in [".widgets", ".watchkitapp"] where id.hasSuffix(suffix) {
            id.removeLast(suffix.count)
        }
        return "group." + id
    }

    // A direct address and token, for running without the relay (Settings → Direct connection).
    static var baseURL: String { setting("baseURL") ?? "" }
    static var token: String { setting("token") ?? "" }
    static var usesDirect: Bool { !Relay.isPaired && !baseURL.isEmpty && !token.isEmpty }
    static var isConfigured: Bool { Demo.isOn || Relay.isPaired || usesDirect }

    private static func setting(_ key: String) -> String? {
        let value = (shared.string(forKey: key) ?? UserDefaults.standard.string(forKey: key))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }

    // MARK: Several Macs

    /// The paired Macs to ask, or a single nil for demo mode and the direct connection.
    private static var targets: [RelayPairing?] {
        Demo.isOn || !Relay.isPaired ? [nil] : Relay.macs
    }

    /// Asks every Mac at once. Throws only when none answered; otherwise returns what arrived,
    /// plus a line for each Mac that didn't.
    private static func fromEachMac<T: Sendable>(_ ask: @escaping @Sendable (RelayPairing?) async throws -> T) async throws -> (answers: [(mac: RelayPairing?, value: T)], problems: [String]) {
        let macs = targets
        var results = [Result<T, Error>?](repeating: nil, count: macs.count)
        await withTaskGroup(of: (Int, Result<T, Error>).self) { group in
            for (i, mac) in macs.enumerated() {
                group.addTask {
                    do { return (i, .success(try await ask(mac))) } catch { return (i, .failure(error)) }
                }
            }
            for await (i, result) in group { results[i] = result }
        }
        var answers: [(RelayPairing?, T)] = []
        var problems: [String] = []
        var firstError: Error?
        for (mac, result) in zip(macs, results) {
            switch result {
            case .success(let value)?: answers.append((mac, value))
            case .failure(let error)?:
                if error.isCancellation { throw error }
                firstError = firstError ?? error
                problems.append(macs.count > 1 ? named(error.localizedDescription, mac?.macName ?? "A Mac") : error.localizedDescription)
            case nil: break
            }
        }
        if answers.isEmpty, let firstError {
            if macs.count > 1 { throw BridgeError(message: problems.joined(separator: "\n")) }
            throw firstError
        }
        return (answers, problems)
    }

    /// "Your Mac isn't connected…" becomes "Studio isn't connected…", so it says which Mac.
    private static func named(_ message: String, _ macName: String) -> String {
        message.hasPrefix("Your Mac ") ? macName + message.dropFirst("Your Mac".count) : "\(macName): \(message)"
    }

    /// Which Mac each session is on, so opening, answering and alerts reach the right one.
    private static var sessionMacs: [String: String] {
        get { (shared.dictionary(forKey: "sessionMacs") as? [String: String]) ?? [:] }
        set { shared.set(newValue, forKey: "sessionMacs") }
    }

    private static func remember(_ ids: [String], on mac: RelayPairing?) {
        guard let mac, Relay.macs.count > 1 else { return }
        var map = sessionMacs
        for id in ids { map[id] = mac.watchId }
        let paired = Set(Relay.macs.map(\.watchId))
        sessionMacs = map.filter { paired.contains($0.value) }
    }

    /// The Mac a session is on: remembered from the list, else found by asking each Mac.
    private static func mac(for sessionID: String) async throws -> RelayPairing? {
        let macs = targets
        guard macs.count > 1 else { return macs.first ?? nil }
        if let known = sessionMacs[sessionID], let mac = Relay.macs.first(where: { $0.watchId == known }) { return mac }
        for case let mac? in macs {
            if (try? await request("GET", "/sessions/\(sessionID)", on: mac) as SessionDetail) != nil {
                remember([sessionID], on: mac)
                return mac
            }
        }
        throw BridgeError(message: "None of your Macs has this session. It may be asleep.")
    }

    /// Paired Macs by name, for choosing where a new session starts. Empty with one Mac or none.
    static var macChoices: [(id: String, name: String)] {
        let macs = Relay.macs
        return macs.count > 1 && !Demo.isOn ? macs.map { ($0.watchId, $0.macName) } : []
    }

    // MARK: Sessions

    /// Every Mac's sessions, newest first, and a line for each Mac that couldn't be reached.
    static func sessions() async throws -> (sessions: [SessionSummary], problems: [String]) {
        let several = targets.count > 1
        let (answers, problems) = try await fromEachMac { mac in
            let list: SessionList = try await request("GET", "/sessions", on: mac)
            return list.sessions
        }
        var all: [SessionSummary] = []
        for (mac, list) in answers {
            remember(list.map(\.id), on: mac)
            all += list.map { session in
                var s = session
                if several { s.macName = mac?.macName }
                return s
            }
        }
        if several { all.sort { $0.updatedAt > $1.updatedAt } }
        return (all, problems)
    }

    static func session(_ id: String) async throws -> SessionDetail {
        try await request("GET", "/sessions/\(id)", on: try await mac(for: id))
    }

    /// Returns the session that will answer: a watch copy when the original is open on the Mac.
    static func send(_ text: String, to id: String) async throws -> String {
        let mac = try await mac(for: id)
        let started: Started = try await request("POST", "/sessions/\(id)/message", body: ["text": text], on: mac)
        remember([started.id], on: mac)
        return started.id
    }

    /// Starts a new session on the given Mac (the only one, if nil), or, for "Tell <session> …",
    /// messages that session instead.
    static func startSession(_ text: String, on macID: String? = nil) async throws -> (id: String, title: String) {
        let mac = macID.flatMap(Relay.pairing) ?? targets.first ?? nil
        let started: Started = try await request("POST", "/sessions", body: ["text": text], on: mac)
        remember([started.id], on: mac)
        return (started.id, started.title ?? text)
    }

    static func stop(_ id: String) async throws {
        let _: Started = try await request("POST", "/sessions/\(id)/stop", body: nil, on: try await mac(for: id))
    }

    /// The watch face's numbers, added up over every Mac. Also remembered, so a short gap shows
    /// the last known state.
    static func status() async throws -> BridgeStatus {
        let (answers, _) = try await fromEachMac { mac in
            try await request("GET", "/status", on: mac) as BridgeStatus
        }
        let all = answers.map(\.value)
        let status = all.count == 1 ? all[0] : BridgeStatus(
            needsYou: all.reduce(0) { $0 + $1.needsYou },
            working: all.reduce(0) { $0 + $1.working },
            idle: all.reduce(0) { $0 + $1.idle },
            top: all.first { $0.needsYou > 0 && $0.top != nil }?.top ?? all.lazy.compactMap(\.top).first,
            // Each Mac may use its own Claude account: show the one closest to its limit.
            usage: all.compactMap(\.usage).max { ($0.headline?.used ?? 0) < ($1.headline?.used ?? 0) }
        )
        if let data = try? JSONEncoder().encode(status) {
            shared.set(data, forKey: "lastStatus")
            shared.set(Date.now.timeIntervalSince1970, forKey: "lastStatusAt")
        }
        return status
    }

    /// The last status that arrived, and when, for when the Mac can't be reached right now.
    static var lastStatus: (status: BridgeStatus, at: Date)? {
        guard let data = shared.data(forKey: "lastStatus"),
              let status = try? JSONDecoder().decode(BridgeStatus.self, from: data) else { return nil }
        return (status, Date(timeIntervalSince1970: shared.double(forKey: "lastStatusAt")))
    }

    private struct Registered: Codable { let ok: Bool; let push: Bool }

    /// Tells the bridge where to send pushes: "app" for alerts, "widgets" for watch face reloads.
    static func registerDevice(_ token: String, sandbox: Bool, kind: String = "app") async throws {
        // Remembered, so they can be sent again after pairing.
        shared.set(token, forKey: "pushToken.\(kind)")
        if Demo.isOn { return }
        if Relay.isPaired {
            try await Relay.registerDevice(token, sandbox: sandbox, kind: kind)
        } else if usesDirect {
            let _: Registered = try await request("POST", "/devices", body: ["token": token, "sandbox": sandbox, "kind": kind])
        }
    }

    /// Sends the push tokens this watch already has to wherever alerts now come from.
    static func reregisterDevices() async {
        for kind in ["app", "widgets"] {
            if let token = shared.string(forKey: "pushToken.\(kind)") {
                try? await registerDevice(token, sandbox: pushSandbox, kind: kind)
            }
        }
    }

    /// Replaces the pairing token. The old one, including the one built into the app, stops working.
    static func rotateToken() async throws {
        let rotated: Rotated = try await request("POST", "/token/rotate", body: nil)
        shared.set(rotated.token, forKey: "token")
    }

    /// Whether pushes from Apple come from its sandbox (builds installed from Xcode) or production.
    static var pushSandbox: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    private static func request<T: Decodable>(_ method: String, _ path: String, on mac: RelayPairing?) async throws -> T {
        try await request(method, path, body: nil, on: mac)
    }

    /// One request to a Mac's bridge: through the relay to `mac`, or demo mode or the direct
    /// connection when it is nil.
    private static func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]?, on mac: RelayPairing? = nil) async throws -> T {
        if Demo.isOn {
            return try JSONDecoder().decode(T.self, from: Demo.answer(method, path, body: body))
        }
        if Relay.isPaired {
            guard let mac = mac ?? Relay.macs.first else { throw BridgeError(message: "Pair with your Mac in Settings.") }
            let (status, data) = try await Relay.call(mac, method, path, body: body)
            guard (200..<300).contains(status) else {
                throw BridgeError(message: (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "Your Mac returned \(status)")
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        guard usesDirect, let url = URL(string: baseURL + path) else {
            throw BridgeError(message: "Pair with your Mac in Settings.")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where error.code != .cancelled {
            throw BridgeError(message: error.code == .notConnectedToInternet
                ? "Your watch is offline."
                : "Can't reach your Mac. It may be asleep or offline.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            switch status {
            case 401: throw BridgeError(message: "Your Mac didn't accept the pairing token. Check Settings.")
            case 502, 503, 504, 530: throw BridgeError(message: "Your Mac isn't answering. It may be asleep, or the bridge has stopped.")
            default: throw BridgeError(message: message ?? "Bridge returned \(status)")
            }
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
