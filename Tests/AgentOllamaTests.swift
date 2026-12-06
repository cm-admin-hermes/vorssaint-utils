// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The Ollama Cloud allowance is read from the local server's balance reply.
/// Both shapes Ollama writes are parsed, along with an included credit pool.
enum AgentOllamaTests {
    static func run(_ suite: TestSuite) {
        let now = AgentTimestamp.parse("2026-12-06T17:00:00Z")!

        // Newer plans wrap the session and weekly windows in "included".
        let included: [String: Any] = [
            "included": [
                "session": ["remaining_percent": 100, "resets_at": "2026-12-06T18:00:00Z"],
                "weekly": ["remaining_percent": 0, "resets_at": "2026-12-07T00:00:00Z"],
            ],
            "purchased": ["balance_usd": 0],
        ]
        let reading = AgentOllamaServer.limits(included, observed: now)
        suite.expect(reading?.provider == .ollama && reading?.source == .account
                        && reading?.windows.map(\.id) == ["ollama.session", "ollama.weekly"]
                        && reading?.windows.map(\.kind) == [.session, .weekly]
                        && reading?.windows.map(\.usedPercent) == [0, 100]
                        && reading?.windows.first?.minutes == 300
                        && reading?.windows.last?.minutes == 10_080
                        && reading?.windows.last?.resetsAt == AgentTimestamp.parse("2026-12-07T00:00:00Z"),
                     "an included balance reports a session and weekly window with the share spent")

        // Older plans answer the two windows at the top level, and may write a
        // fractional reset time.
        let legacy: [String: Any] = [
            "session": ["remaining_percent": 97.27, "resets_at": "2026-12-06T18:00:00.500Z"],
            "weekly": ["remaining_percent": 40, "resets_at": "2026-12-07T00:00:00Z"],
        ]
        let legacyReading = AgentOllamaServer.limits(legacy, observed: now)
        suite.expect(legacyReading?.windows.map(\.id) == ["ollama.session", "ollama.weekly"]
                        && abs((legacyReading?.windows.first?.usedPercent ?? 0) - 2.73) < 0.000001
                        && legacyReading?.windows.first?.resetsAt == AgentTimestamp.parse("2026-12-06T18:00:00.500Z"),
                     "a legacy top-level balance is read, with a fractional reset time")

        // An included credit pool is one window, spent from what is left.
        let pool: [String: Any] = [
            "included": ["balance_usd": 72.5, "allowance_usd": 100,
                         "period": ["from": "2026-12-01T00:00:00Z", "until": "2027-01-01T00:00:00Z"]],
        ]
        let poolReading = AgentOllamaServer.limits(pool, observed: now)
        suite.expect(poolReading?.windows.map(\.id) == ["ollama.credit"]
                        && poolReading?.windows.first?.kind == .other
                        && poolReading?.windows.first?.minutes == nil
                        && abs((poolReading?.windows.first?.usedPercent ?? 0) - 27.5) < 0.000001
                        && poolReading?.windows.first?.resetsAt == AgentTimestamp.parse("2027-01-01T00:00:00Z"),
                     "an included credit pool is one window, spent from what is left")

        // A reply that names no allowance, as when signed out, shows nothing.
        suite.expect(AgentOllamaServer.limits([:], observed: now) == nil
                        && AgentOllamaServer.limits(["purchased": ["balance_usd": 0]], observed: now) == nil,
                     "a balance without a plan allowance reports no windows")
    }
}
