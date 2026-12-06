# Ollama Model-Usage Card Implementation Plan

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans to implement task-by-task. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Add a full-width AI-page card that graphs Cineth's Ollama Cloud model usage (from Hermes' `state.db`) and an hour-of-day band marking quiet hours / reset windows.

**Architecture:** A read-only sqlite monitor (`AgentHermesModelsMonitor`) reads `~/.hermes/state.db` once a minute on its own queue and publishes per-period per-model shares + a 30-day hour histogram into `AgentUsageStore`, surfaced on `AgentUsageSnapshot` and drawn by one new `NotchAgentCard` case reusing `NotchAgentShareCard`'s look plus a slim hour strip.

**Tech Stack:** Swift 6 (no Xcode project, `./build.sh`), SQLite3 C API, SwiftUI.

**Spec:** `docs/superpowers/specs/2026-12-06-ollama-model-usage-card-design.md`

## Global Constraints
- Read `~/.hermes/state.db` READ-ONLY (`SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX`), `sqlite3_busy_timeout(db, 500+ )`; a missing/locked DB reads as nil, never zero.
- Filter `billing_provider = 'ollama-cloud'`. Never `GROUP BY model` for the today/week split — use `SUM(CASE WHEN last_seen >= ? THEN col ELSE 0 END)` per model, or fold rows in memory with `Calendar.startOfDay`.
- Poll at most once a minute; own `DispatchQueue` + `DispatchSourceTimer`; never touch the log-reading queue.
- Do not call new helpers from `AgentUsageService.start(session:providers:cancellation:)` (`Tests/generate_sources.py` extracts it by name). Wire start/stop via `syncWithPreferences` / `pause()` / `resume()` / `stop()`.
- New `AgentUsageStore` stored properties go in `Tests/AgentUsageArchiveTests` as "not kept", IN DECLARATION ORDER.
- New source used by tests → add to `TEST_SOURCES` in `build.sh`.
- Match Vorssaint style: `// SPDX-License-Identifier: GPL-3.0-or-later` + `// Copyright (C) 2026 Vorssaint` headers; user-facing strings English.

## Review Focus
- state.db does not exist / is unreadable / locked → card shows nothing, no crash, no zero-usage claim.
- A model used across today and earlier days → today's total must not fold in the older tokens.
- Ollama Cloud rows only (a `billing_provider` of `ollama-cloud`); OpenRouter/deepseek rows must NOT leak into the Ollama graph.
- Rows with null `first_seen`/`last_seen` → skipped, not counted as epoch 0.
- Card enabled but monitor never fired yet → renders placeholder, not a misleading empty chart.

---

### Task 1: Hermes model-usage source

**Files:**
- Create: `Sources/Vorssaint/Services/AgentUsage/AgentHermesModels.swift`
- Test: `Tests/AgentHermesModelsTests.swift` (wire into the `agents` suite run list)

**Interfaces:**
- Produces: `struct AgentHermesModels: Equatable { var periods: [AgentPeriod: [AgentShare]]; var hours: [AgentTotals]; var readAt: Date? }` (hours = 24 buckets, index = local hour); `final class AgentHermesModelsMonitor { var onUpdate: ((AgentHermesModels?) -> Void)?; func start(); func stop() }`; `enum AgentHermesModelsSource { static func read(home: URL, now: Date, calendar: Calendar) -> AgentHermesModels? }`.

- [ ] **Step 1: Failing test** — build a temp sqlite DB with `session_model_usage` rows: one `ollama-cloud` model with `last_seen` today and one yesterday, one `openrouter` row today. Assert `read(...)` returns a `today` model list containing only the ollama-cloud model, with today's tokens = the today row's tokens only, and `hours` has 24 entries with the today row's tokens in its hour.
- [ ] **Step 2: Run** `./build.sh --test-suite=agents` — expect FAIL (type undefined).
- [ ] **Step 3: Implement** the source: open READ-ONLY, run one per-model query filtered to Ollama Cloud and to the 30-day window, fold rows in memory per `AgentPeriod` using `Calendar.startOfDay(for: now)`, sum `input+output+cache_read+cache_write` into `AgentShare.totals.tokens`, `api_call_count` into `.requests`; fill `hours[hour(last_seen)]`. Nil on open failure.
- [ ] **Step 4:** Implement `AgentHermesModelsMonitor` = copy `AgentOllamaMonitor` (60s, own queue), calling `AgentHermesModelsSource.read`.
- [ ] **Step 5: Run** — expect PASS. Commit `feat(agents): read Ollama Cloud model usage from Hermes state.db`.

### Task 2: Snapshot + store surface

**Files:** Modify `AgentUsageStore.swift`, `AgentUsageSummary.swift`; Test `AgentUsageArchiveTests.swift`.

**Interfaces:**
- Consumes: `AgentHermesModels` (Task 1).
- Produces: `AgentUsageStore.hermesModels: AgentHermesModels?`; `applyHermesModels(_:)`; snapshot `AgentUsageSnapshot.hermesModels: AgentHermesModels?`.

- [ ] **Step 1: Failing test** — add `hermesModels` to the store-property list in `AgentUsageArchiveTests` (declaration order, "not kept"); a test that `applyHermesModels` sets it and a snapshot exposes it.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** — store property + apply method + carry into `AgentUsageSummary.snapshot(...)`.
- [ ] **Step 4: Run** — PASS. Commit `feat(agents): surface Hermes model usage on the snapshot`.

### Task 3: The card

**Files:** Modify `Services/Notch/NotchAgentSupport.swift`, `UI/Notch/NotchAgentsView.swift`, `UI/Notch/NotchAgentComponents.swift`, `Core/Defaults.swift`; Test `Tests/NotchAgentTests.swift`.

**Interfaces:**
- Produces: `NotchAgentCard.ollamamodels` (symbol `chart.bar.xaxis`, `fullWidth` true, `followsPeriod` true); `DefaultsKey.notchAgentsCardOrder` unchanged (new cards append).

- [ ] **Step 1: Failing test** — card-order/allCases test includes `.ollamamodels`.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** — add the case + symbol + fullWidth/followsPeriod; `NotchAgentStrings.card(_:)` returns literal "Ollama models"; render in `card(_:)`: a `NotchAgentShareCard` from `snapshot.hermesModels.periods[shown]` and a slim 24-bar hour strip (quietest hours accented) from `hours`, reset markers from `snapshot.limits[.ollama]`.
- [ ] **Step 4: Run** — PASS. Commit `feat(agents): add Ollama model-usage card`.

### Task 4: Wiring + full verification

**Files:** Modify `AgentUsageService.swift`, `build.sh`.

- [ ] **Step 1:** `syncHermesModels()` started/stopped from `syncWithPreferences`/`pause`/`resume`/`stop`; store the reading on the usage queue.
- [ ] **Step 2:** add the new source to `TEST_SOURCES` in `build.sh`.
- [ ] **Step 3:** `./build.sh --dev` → exit 0.
- [ ] **Step 4:** `./build.sh --test-suite=agents` → `agents: OK`.
- [ ] **Step 5:** Commit `feat(agents): wire the Ollama model-usage card`.
