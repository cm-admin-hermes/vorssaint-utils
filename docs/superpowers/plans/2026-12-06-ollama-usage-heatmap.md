# Ollama usage heatmap Implementation Plan (rev 2026-12-06b)

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Replace the `ollamamodels` card body with a weekday × hour heatmap of Ollama Cloud tokens, plus a top-models caption and the recommended (quietest) slot.

**Architecture:** The existing read-only `AgentHermesModels` source gains a 7×24 `weekdayHours` grid; the existing card body is rewritten to draw the heatmap from it.

**Tech Stack:** Swift 6 (`./build.sh`), SQLite3, SwiftUI.

**Spec:** `docs/superpowers/specs/2026-12-06-ollama-model-usage-card-design.md` (Revision 2026-12-06b)

## Global Constraints
- Same read-only sqlite rules as before; `billing_provider='ollama-cloud'`; skip NULL `first_seen`/`last_seen`; missing/locked DB → nil.
- Keep the card id `ollamamodels` (prefs + tests stable). Only the visible title changes.
- No new `AgentUsageStore` stored property required unless the reader's shape changes a stored one — if it does, list it in `Tests/AgentUsageArchiveTests` in declaration order as "not kept".
- Do not call new helpers from `AgentUsageService.start(session:providers:cancellation:)`.
- Match Vorssaint style (GPL header, English string via `NotchAgentStrings.card(_:)` literal).

## Review Focus
- Weekday mapping must be locale-correct (Sun=1…Sat=7 in `Calendar`); a Sunday row must land on row 0 of a Mon-first grid (or the card is off by one day).
- No timestamps in the window → heatmap drawn empty with the "no activity" text, not all-zero cells.
- One huge outlier day must not black out the scale — use sqrt or a quantile cap so mid-range cells stay legible.
- DB missing/locked → card shows nothing, no crash.

---

### Task 1: 7×24 grid in the reader

**Files:** Modify `Sources/Vorssaint/Services/AgentUsage/AgentHermesModels.swift`; Test `Tests/AgentHermesModelsTests.swift`.

**Interfaces:**
- Produces: `AgentHermesModels.weekdayHours: [[AgentTotals]]` — 7 rows (Mon…Sun), 24 columns (hour 0…23). `periods` unchanged.

- [ ] **Step 1: Failing test** — fixture DB with a row whose `last_seen` is a known Monday 23:00 local; assert `weekdayHours[0][23].tokens.total` equals that row's tokens and no other cell is non-zero; assert 7 rows × 24 columns.
- [ ] **Step 2: Run** `./build.sh --test-suite=agents` — FAIL.
- [ ] **Step 3: Implement** — bucket each row by `(weekdayIndex, hour)` with `calendar.component(.weekday/.hour, from: …)`, mapping weekday so Monday is index 0.
- [ ] **Step 4: Run** — PASS. Commit `feat(agents): 7x24 weekday-hour grid for the usage heatmap`.

### Task 2: Heatmap card body

**Files:** Modify `UI/Notch/NotchAgentsView.swift` (`NotchAgentOllamaModelsCard`), `Sources/Vorssaint/Core/NotchAgentStrings.swift` (title → "Ollama usage"); Test `Tests/NotchAgentTests.swift` if the title string is asserted.

**Interfaces:**
- Consumes: `AgentHermesModels.weekdayHours`, `.periods[.month]`.

- [ ] **Step 1: Failing test** — card string for `.ollamamodels` is "Ollama usage".
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** — draw a 7×24 grid (Mon–Sun rows, 0–23 cols) with cell opacity from `sqrt(tokens/peak)` on `AgentProvider.ollama.tint`; a small scale hint; a one-line caption "top models: A, B, C · <total> tokens"; accent the quietest contiguous 3-hour window. Empty grid → `text.noActivity`.
- [ ] **Step 4: Run** — PASS. Commit `feat(agents): weekday-hour heatmap for the Ollama usage card`.

### Task 3: Verify + ship

- [ ] **Step 1:** `./build.sh --dev` → exit 0.
- [ ] **Step 2:** `./build.sh --test-suite=agents` → `agents: OK`.
- [ ] **Step 3:** Commit any stragglers; report `git diff --stat` and result lines.
