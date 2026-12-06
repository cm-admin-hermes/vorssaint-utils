// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Polls the local Ollama server for the account's plan allowance at most once
/// a minute, on a queue of its own so reading session logs is never held up.
/// The balance endpoint is limited per account and shared across devices, so it
/// is asked no more often than that.
final class AgentOllamaMonitor {
    static let interval: TimeInterval = 60
    static let leeway: TimeInterval = 10

    /// Whether the server answered, and the allowance it reported (nil when
    /// signed out). Called on the monitor's own queue.
    var onUpdate: ((Bool, AgentLimits?) -> Void)?

    private let queue = DispatchQueue(label: "com.vorssaint.ollama-limits", qos: .utility)
    private var timer: DispatchSourceTimer?

    /// Starts polling now, then once a minute. Idempotent while running.
    func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .seconds(Int(Self.leeway)))
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
        }
    }

    private func poll() {
        let answered = AgentOllamaServer.version() != nil
        let limits = answered ? AgentOllamaServer.limits() : nil
        onUpdate?(answered, limits)
    }
}
