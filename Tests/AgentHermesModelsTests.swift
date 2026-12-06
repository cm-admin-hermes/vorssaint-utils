// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Ollama Cloud's per-model usage is read from Hermes' own state database.
/// Only the rows billed to Ollama Cloud count, each folded by the period of
/// its own `last_seen` and by its own weekday and hour, and a missing database
/// reads as nil, not zero.
enum AgentHermesModelsTests {
    static func run(_ suite: TestSuite) {
        let home = FileManager.default.temporaryDirectory.appending(path: "vorss-hermes-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home.appending(path: ".hermes"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_796_460_000)
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let todaySeen = today.addingTimeInterval(9 * 3600 + 30 * 60)
        let yesterdaySeen = yesterday.addingTimeInterval(10 * 3600)
        // A known Monday at 23:00 local, five days back and so inside the month.
        let monday = calendar.date(byAdding: .day, value: -5, to: today)!
        let mondaySeen = monday.addingTimeInterval(23 * 3600)

        // No database yet: a missing file reads as nil, never as zero usage.
        suite.expect(AgentHermesModelsSource.read(home: home, now: now, calendar: calendar) == nil,
                     "a missing Hermes state database reads as nil")

        let path = home.appending(path: ".hermes/state.db").path
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            suite.expect(false, "the Hermes fixture database opens")
            return
        }
        let schema = """
        CREATE TABLE session_model_usage (
            session_id TEXT NOT NULL, model TEXT NOT NULL, billing_provider TEXT NOT NULL DEFAULT '', billing_base_url TEXT NOT NULL DEFAULT '',
            billing_mode TEXT NOT NULL DEFAULT '', task TEXT NOT NULL DEFAULT '', api_call_count INTEGER NOT NULL DEFAULT 0,
            input_tokens INTEGER NOT NULL DEFAULT 0, output_tokens INTEGER NOT NULL DEFAULT 0,
            cache_read_tokens INTEGER NOT NULL DEFAULT 0, cache_write_tokens INTEGER NOT NULL DEFAULT 0,
            reasoning_tokens INTEGER NOT NULL DEFAULT 0, estimated_cost_usd REAL NOT NULL DEFAULT 0,
            actual_cost_usd REAL NOT NULL DEFAULT 0, cost_status TEXT, cost_source TEXT, first_seen REAL, last_seen REAL);
        INSERT INTO session_model_usage (session_id, model, billing_provider, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, first_seen, last_seen)
        VALUES ('s1', 'deepseek-v4.1-flash', 'ollama-cloud', 5, 100, 20, 10, 0, 3, \(todaySeen.timeIntervalSince1970), \(todaySeen.timeIntervalSince1970));
        INSERT INTO session_model_usage (session_id, model, billing_provider, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, first_seen, last_seen)
        VALUES ('s2', 'deepseek-v4.1-flash', 'ollama-cloud', 7, 900, 200, 0, 0, 0, \(yesterdaySeen.timeIntervalSince1970), \(yesterdaySeen.timeIntervalSince1970));
        INSERT INTO session_model_usage (session_id, model, billing_provider, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, first_seen, last_seen)
        VALUES ('s3', 'gpt-x', 'openrouter', 9, 5000, 5000, 0, 0, 0, \(todaySeen.timeIntervalSince1970), \(todaySeen.timeIntervalSince1970));
        INSERT INTO session_model_usage (session_id, model, billing_provider, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, first_seen, last_seen)
        VALUES ('s4', 'glm-5.3', 'ollama-cloud', 2, 40, 4, 0, 0, 0, NULL, NULL);
        INSERT INTO session_model_usage (session_id, model, billing_provider, api_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens, first_seen, last_seen)
        VALUES ('s5', 'minimax-m3.1-flash', 'ollama-cloud', 3, 50, 0, 0, 0, 0, \(mondaySeen.timeIntervalSince1970), \(mondaySeen.timeIntervalSince1970));
        """
        let created = sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK
        sqlite3_close(handle)
        suite.expect(created, "the Hermes fixture rows are written")

        guard let reading = AgentHermesModelsSource.read(home: home, now: now, calendar: calendar) else {
            suite.expect(false, "the Hermes state database reads")
            return
        }

        let todayModels = reading.periods[.today] ?? []
        suite.expect(todayModels.count == 1 && todayModels.first?.id == "deepseek-v4.1-flash"
                        && todayModels.first?.provider == .ollama,
                     "today's list holds only the Ollama Cloud model used today")
        suite.expect(todayModels.first?.totals.tokens.total == 130 && todayModels.first?.totals.requests == 5,
                     "today counts only the row last seen today, not the model's older row")

        let weekModels = reading.periods[.week] ?? []
        let monthModels = reading.periods[.month] ?? []
        suite.expect(weekModels.count == 2 && weekModels.first?.id == "deepseek-v4.1-flash"
                        && weekModels.reduce(0) { $0 + $1.totals.tokens.total } == 1280
                        && monthModels.count == 2 && monthModels.reduce(0) { $0 + $1.totals.tokens.total } == 1280,
                     "the week and month fold every model's rows from all three days together")

        let listed = (reading.periods[.month] ?? []).map(\.id)
        suite.expect(!listed.contains("gpt-x") && !listed.contains("glm-5.3"),
                     "another provider's rows and rows with no timestamps stay out")

        let grid = reading.weekdayHours
        suite.expect(grid.count == 7 && grid.allSatisfy { $0.count == 24 },
                     "the weekday-hour grid is seven rows of twenty-four hours")
        // Monday 23:00 lands on row 0 (Monday first), hour 23.
        suite.expect(grid[0][23].tokens.total == 50 && grid[0][23].requests == 3,
                     "a Monday 23:00 row lands on the first row's last hour")
        let used = grid.enumerated().flatMap { row, hours in
            hours.enumerated().compactMap { hour, totals in
                totals.tokens.total > 0 ? (row, hour, totals.tokens.total) : nil
            }
        }
        suite.expect(used.count == 3
                        && used.contains { $0.0 == 5 && $0.1 == 9 && $0.2 == 130 }
                        && used.contains { $0.0 == 4 && $0.1 == 10 && $0.2 == 1100 }
                        && used.contains { $0.0 == 0 && $0.1 == 23 && $0.2 == 50 },
                     "each row is bucketed by its own local weekday and hour, Monday first")
        suite.expect(reading.readAt != nil, "a reading records when it was taken")
    }
}
