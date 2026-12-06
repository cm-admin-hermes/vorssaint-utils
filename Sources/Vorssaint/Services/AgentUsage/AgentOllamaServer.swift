// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Reads the Ollama Cloud plan allowance from the local Ollama server, which
/// holds the account's credentials and answers for them. Nothing is asked of
/// the cloud directly, no model is run or listed, and only the allowance is
/// kept: a session window and a weekly window of what is left.
///
/// `GET /api/version` says whether the server is up (it answers even when
/// signed out). `GET /api/balance` says what the plan allows; a server that is
/// not signed in answers 401, which is no allowance rather than a failure.
enum AgentOllamaServer {
    /// The local server, the only place Ollama Cloud's allowance is read from.
    static let base = "http://127.0.0.1:11434"
    /// Short: the server is on the same Mac and answers at once when it runs.
    static let timeout: TimeInterval = 2
    /// A balance is a few hundred bytes; anything larger is not one.
    static let byteLimit = 64 * 1024

    /// The server's version, or nil when it is not answering. A signed-out
    /// server still answers, so this alone says the proxy is reachable.
    static func version(timeout: TimeInterval = AgentOllamaServer.timeout) -> String? {
        guard let response = get("/api/version", timeout: timeout), response.status == 200,
              let json = object(response.body) else { return nil }
        return json["version"] as? String
    }

    /// The plan's allowance, or nil when the server is unreachable or signed
    /// out (401), which reports no windows.
    static func limits() -> AgentLimits? {
        guard let response = get("/api/balance", timeout: timeout), response.status == 200,
              let json = object(response.body) else { return nil }
        return limits(json, observed: Date())
    }

    /// The allowance in a balance reply: a session and weekly window, or an
    /// included credit pool. `usedPercent` is the share spent.
    static func limits(_ json: [String: Any], observed: Date) -> AgentLimits? {
        // Newer plans wrap the windows in "included"; older ones answer at the
        // top level. Either may also carry an included credit pool.
        let included = json["included"] as? [String: Any]
        var windows: [AgentLimitWindow] = []
        for source in [included, json].compactMap({ $0 }) {
            if let session = window(source["session"], id: "ollama.session", kind: .session, minutes: 300) {
                windows.append(session)
            }
            if let weekly = window(source["weekly"], id: "ollama.weekly", kind: .weekly, minutes: 10_080) {
                windows.append(weekly)
            }
            if let credit = creditWindow(source) { windows.append(credit) }
        }
        var seen = Set<String>()
        windows = windows.filter { seen.insert($0.id).inserted }
        guard !windows.isEmpty else { return nil }
        return AgentLimits(provider: .ollama, windows: windows, observedAt: observed, source: .account)
    }

    /// A session or weekly window: what is left of it and when it renews.
    private static func window(_ value: Any?, id: String, kind: AgentLimitWindow.Kind,
                               minutes: Int) -> AgentLimitWindow? {
        guard let dict = value as? [String: Any], let remaining = number(dict["remaining_percent"]) else { return nil }
        let resets = (dict["resets_at"] as? String).flatMap(AgentTimestamp.parse)
        return AgentLimitWindow(id: id, kind: kind, minutes: minutes, scope: nil,
                                usedPercent: min(100, max(0, 100 - remaining)), resetsAt: resets)
    }

    /// An included credit pool, one window: what is left of the allowance in
    /// the period the plan covers.
    private static func creditWindow(_ source: [String: Any]) -> AgentLimitWindow? {
        guard let balance = number(source["balance_usd"]), let allowance = number(source["allowance_usd"]),
              allowance > 0 else { return nil }
        let resets = ((source["period"] as? [String: Any])?["until"] as? String).flatMap(AgentTimestamp.parse)
        return AgentLimitWindow(id: "ollama.credit", kind: .other, minutes: nil, scope: nil,
                                usedPercent: min(100, max(0, 100 - balance / allowance * 100)), resetsAt: resets)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private static func object(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// One short request to the loopback server, read to completion before it
    /// returns. It never follows a redirect: the proxy is fixed, so a moved
    /// request is refused rather than chased.
    static func get(_ path: String, timeout: TimeInterval) -> (status: Int, body: Data?)? {
        guard let url = URL(string: base + path) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: (status: Int, body: Data?)?
        AgentOllamaRequest.fetch(url, timeout: timeout, limit: byteLimit) { status, body in
            outcome = (status, body)
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout + 1) == .success else { return nil }
        return outcome
    }
}

/// One short-lived request to the local server. The session retains its
/// delegate until completion, then invalidates; nothing outlives the check.
final class AgentOllamaRequest: NSObject, URLSessionDataDelegate {
    private let limit: Int
    private let completion: (Int, Data?) -> Void
    private var data = Data()
    private var status = 0
    private var accepted = false

    private init(limit: Int, completion: @escaping (Int, Data?) -> Void) {
        self.limit = limit
        self.completion = completion
    }

    static func fetch(_ url: URL, timeout: TimeInterval, limit: Int,
                      completion: @escaping (Int, Data?) -> Void) {
        let delegate = AgentOllamaRequest(limit: limit, completion: completion)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: request).resume()
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        accepted = status == 200
        completionHandler(accepted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard accepted, chunk.count <= limit - data.count else {
            accepted = false
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        completion(status, error == nil && accepted ? data : nil)
    }
}
