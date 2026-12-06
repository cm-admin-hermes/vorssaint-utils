# Ollama usage heatmap — sleek/glanceable Implementation Plan (rev 2026-12-06c)

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans.

**Goal:** Make the `ollamamodels` card glanceable: a plain-English insight headline + a coarser 7×6 four-hour-band heatmap with polish.

**Architecture:** View-only change to `NotchAgentOllamaModelsCard` — fold the existing 7×24 `weekdayHours` grid into 6 four-hour bands and render the new layout. No reader/store/snapshot change.

**Tech Stack:** Swift 6 (`./build.sh`), SwiftUI.

**Spec:** `docs/superpowers/specs/2026-12-06-ollama-model-usage-card-design.md` (Revision 2026-12-06c)

## Global Constraints
- No change to `AgentHermesModels`, the store, the snapshot, or `build.sh` TEST_SOURCES.
- Keep the card id `ollamamodels` and title "Ollama usage".
- Keep the quietest-slot logic (min 3-hour sum across the week) — now also used for the headline.
- GPL header + English inline literals (existing precedent for this card).
- Match the island's visual language: `NotchAgentCardChrome`, `NotchAgentCardHeader`, `AgentProvider.ollama.tint`.

## Review Focus
- All-zero / nil grid → `text.noActivity`, no empty headline.
- Peak/quietest computed from the same 30-day data the grid shows (don't disagree with the cells).
- Fits the card's fixed height (~full-width, chart ~92px) without clipping at the smallest width.

---

### Task 1: Sleeker card body

**Files:** Modify `Sources/Vorssaint/UI/Notch/NotchAgentsView.swift` (`NotchAgentOllamaModelsCard` only); Test `Tests/NotchAgentTests.swift` only if a title/string is asserted.

- [ ] **Step 1:** Fold `weekdayHours` (7×24) into `bands: [[Int]]` = 7×6, band b = hours `4b…4b+3`.
- [ ] **Step 2:** Compute headline facts from the same grid: peak band+rows (max 4-hour band sum, and which weekdays are above a threshold) and the quietest 3-hour window (existing `quietestHours`).
- [ ] **Step 3:** Render: `NotchAgentCardHeader("Ollama usage", symbol, tint) { compact legend }`; an **insight headline** line ("Peak: <days> <HH:00–HH:00> · Quietest: <HH:00>–<HH+3:00>"); the 7×6 band grid (rounded cells, small gaps, empty cells dimmed to a faint grid, sqrt opacity, band labels 00/04/08/12/16/20, Mon-first weekday letters); a demoted smaller top-models caption.
- [ ] **Step 4:** `./build.sh --dev` → exit 0; `./build.sh --test-suite=agents` → `agents: OK`. Commit `feat(agents): sleeker glanceable Ollama usage heatmap`.
- [ ] **Step 5:** Report `git diff --stat` + result lines. Do NOT push; do NOT install.
