// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Cineth's Ollama Cloud usage, read from Hermes' own state database: how many
/// tokens each model spent in each of the island's periods, plus a 30-day
/// weekday × hour grid saying when the quota goes. Only the rows Hermes billed
/// to Ollama Cloud are read; nothing is written and no log is touched.
struct AgentHermesModels: Equatable {
    /// Per-period per-model shares, keyed by the period they cover.
    var periods: [AgentPeriod: [AgentShare]] = [:]
    /// 7 rows (Monday first) × 24 columns (hour 0...23) over the last 30 days.
    var weekdayHours: [[AgentTotals]] = []
    /// When the reading was taken; nil while nothing has been read.
    var readAt: Date?
}

/// Polls the Hermes state database for Ollama Cloud model usage at most once a
/// minute, on a queue of its own so reading session logs is never held up.
/// The database is Cineth's own, so it is opened read-only.
final class AgentHermesModelsMonitor {
    static let interval: TimeInterval = 60
    static let leeway: TimeInterval = 10

    /// The reading, or nil when the database could not be opened. Called on
    /// the monitor's own queue.
    var onUpdate: ((AgentHermesModels?) -> Void)?

    private let queue = DispatchQueue(label: "com.vorssaint.hermes-models", qos: .utility)
    private var timer: DispatchSourceTimer?

    /// Starts reading now, then once a minute. Idempotent while running.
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
        let home = FileManager.default.homeDirectoryForCurrentUser
        onUpdate?(AgentHermesModelsSource.read(home: home, now: Date(), calendar: .autoupdatingCurrent))
    }
}

/// One read-only query against Hermes' state database. A missing or locked
/// file reads as nil, never as zero usage. The rows of one model can span
/// days, so each row is folded by the period of its own `last_seen` rather
/// than summed per model: a model used today and earlier days must not fold
/// the older tokens into today.
enum AgentHermesModelsSource {
    /// The database Hermes keeps its session accounting in, under the home
    /// directory.
    static let database = ".hermes/state.db"

    static func read(home: URL, now: Date, calendar: Calendar) -> AgentHermesModels? {
        let path = home.appending(path: database).path
        var db: OpaquePointer?
        // SQLite hands back a connection to close even when opening fails.
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return nil
        }
        sqlite3_busy_timeout(db, 2000)

        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -(AgentPeriod.week.days - 1), to: today) ?? today
        let monthStart = calendar.date(byAdding: .day, value: -(AgentPeriod.month.days - 1), to: today) ?? today

        // Rows with no timestamps are skipped by the query, not read as epoch 0.
        let query = """
            SELECT model, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens,
                api_call_count, last_seen
            FROM session_model_usage
            WHERE billing_provider = 'ollama-cloud'
                AND first_seen IS NOT NULL AND last_seen IS NOT NULL
                AND last_seen >= ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, monthStart.timeIntervalSince1970)

        var models: [AgentPeriod: [String: AgentShare]] = [:]
        var weekdayHours = Array(repeating: Array(repeating: AgentTotals(), count: 24), count: 7)
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let model = text(stmt, 0), sqlite3_column_type(stmt, 7) != SQLITE_NULL else { continue }
            let seen = sqlite3_column_double(stmt, 7)
            let tokens = AgentTokens(input: Int(sqlite3_column_int64(stmt, 1)),
                                     cacheWrite: Int(sqlite3_column_int64(stmt, 4)),
                                     cacheRead: Int(sqlite3_column_int64(stmt, 3)),
                                     output: Int(sqlite3_column_int64(stmt, 2)),
                                     reasoning: Int(sqlite3_column_int64(stmt, 5)))
            let requests = max(0, Int(sqlite3_column_int64(stmt, 6)))

            // The row counts toward every period whose start it is at or after.
            for period in AgentPeriod.allCases {
                let start = period == .today ? today : period == .week ? weekStart : monthStart
                guard seen >= start.timeIntervalSince1970 else { continue }
                var share = models[period, default: [:]][model]
                    ?? AgentShare(id: model, name: model, provider: .ollama, totals: AgentTotals())
                share.totals.tokens += tokens
                share.totals.requests += requests
                models[period, default: [:]][model] = share
            }

            // The grid reads each row in its own local weekday and hour, with
            // Monday as the first row: Calendar counts Sunday as one.
            let date = Date(timeIntervalSince1970: seen)
            let hour = calendar.component(.hour, from: date)
            let weekday = calendar.component(.weekday, from: date)
            let row = (weekday - 2 + 7) % 7
            if weekdayHours.indices.contains(row), weekdayHours[row].indices.contains(hour) {
                weekdayHours[row][hour].tokens += tokens
                weekdayHours[row][hour].requests += requests
            }
        }

        var periods: [AgentPeriod: [AgentShare]] = [:]
        for period in AgentPeriod.allCases {
            periods[period] = AgentUsageSummary.sorted(models[period].map { Array($0.values) } ?? [], byCost: false)
        }
        return AgentHermesModels(periods: periods, weekdayHours: weekdayHours, readAt: now)
    }

    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(stmt, column).map { String(cString: $0) }
    }
}
