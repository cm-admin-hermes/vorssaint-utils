# Ollama model-usage card — design (short)

Date: 2026-12-06
Fork: cm-admin-hermes/vorssaint-utils, branch feat/ollama-ai-agents-provider
Status: proposed — awaiting approval

## Intent / why
Cineth wants to see, on the Vorssaint AI page, two things drawn from his own
Ollama Cloud usage:

1. Which Ollama Cloud **models he uses**, as a graph (deepseek-v4.1-flash,
   glm-5.3, minimax-m3.1-flash, kimi-k3.1-pro / k2.7-code, deepseek-v4-pro …).
2. His **"best times"** — when he spends quota, so a heavy job can be started
   when the weekly/session allowance is freshest.

Ollama Cloud has no time-of-day rate limit: it is a **weekly quota** plus a
rolling **5-hour session window** whose resets are fixed UTC instants. So
"off-peak" is not congestion; it is *when did I burn quota, and when does a
window renew*. The second chart is an hour-of-day reading, not a rate-limit map.

## Goals
- A graph of per-model usage for the Ollama Cloud models, over the period the
  island already selects (today / week / month).
- An hour-of-day band (last 30 days) showing when usage concentrates, marking
  the quietest hours and the fixed reset windows.

## Non-goals / anti-goals
- No local Ollama model tracking (no `/api/ps`, no model pulls) — unchanged from
  the limits provider decision.
- Not a spend/cost report (Ollama Cloud rows carry $0 cost by design).
- Must not slow or block the existing log-reading path.

## Constraints
- Data source is `~/.hermes/state.db`, table `session_model_usage`
  (`model`, `billing_provider`, `api_call_count`, token columns, `first_seen`,
  `last_seen` epoch seconds). Open **read-only**
  (`SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX`) with `sqlite3_busy_timeout`,
  on the card's own queue, at most once a minute — same shape as
  `AgentOpenCodeReader` and `AgentOllamaMonitor`.
- Read `billing_provider = 'ollama-cloud'` only. Do **not** `GROUP BY model` when
  splitting today vs week (a model used across days folds older tokens into
  today); bucket with `SUM(CASE WHEN last_seen >= ? THEN …)`.
- Timestamps are epoch seconds → format with `'unixepoch','localtime'` in SQL or
  `Calendar.startOfDay` in Swift; keep one explicit `now`.

## Approaches considered
- **A — dedicated full-width card** (chosen). New `NotchAgentCard` case, its own
  snapshot field fed by a Hermes-DB monitor. Cleanest fit for "Ollama models +
  best times"; doesn't distort the existing cards' meaning, and the off-peak
  band is a new visual idiom anyway. Cost: a new card case + a DB reader + tests.
- **B — reuse the existing `models` and `activity` cards.** Feed Hermes-sourced
  rows into the snapshot so `models` shows the Ollama models and `activity`
  gains an hourly band. Less code, but `models` measures share-of-spend across
  providers (Ollama rows are $0, so shares break), and `activity` is agent work,
  not a quiet-hours reading. Rejected.

## Design (approach A)
- New card `ollamamodels`, full-width (`fullWidth`), `followsPeriod`, symbol
  `cpu`/`chart.bar.xaxis`; string literal in `NotchAgentStrings.card(_:)`
  (English, no per-locale field).
- Data rides on `AgentUsageSnapshot` as a new field, filled in `AgentUsageStore`
  from a `AgentHermesModelsMonitor` (mirrors `AgentOllamaMonitor`): one
  read-only query per minute → per-period per-model totals and a 30-day
  hour-of-day histogram. New store properties listed in
  `Tests/AgentUsageArchiveTests` as "not kept", in declaration order.
- Card render (`NotchAgentsView.card(_:)`):
  1. per-model bar chart for the selected period (top N models, model name +
     token count), coloured like the provider tint;
  2. a slim hour-of-day strip (0–23) with the quietest hours accented and the
     session-reset / weekly-reset instants marked from the `.ollama` limits.
- Visibility gates per `references/notch-ui-gates.md`: add `.ollamamodels` to
  `NotchAgentCard.allCases` handling and to any card-order tests; add
  `DefaultsKey.notchAgentsCardOrder` default handling (new cards append).
- Enabled only while the AI page is on; stopped in `pause()`/`stop()`.

## My calls (changeable)
- Name `ollamamodels`; English-only string; card visible by default.
- Show top 6 models; the rest folded into "other".
- Hour band window = last 30 days; reset markers drawn from the `.ollama`
  limits' `resetsAt` (session 5h window, weekly 7d window).
- The graph is tokens by default (calls shown in the row text).

## What's left to the builder
- Exact Swift chart primitives to match the existing `trend` card's look.
- Query shape and indexing; whether to cache the 30-day histogram between reads.

---

## Revision 2026-12-06b — heatmap (option B chosen)
Cineth saw the built card (static per-model bars + hour strip) and asked for a
better one; chose **B, the "when you use AI" heatmap**.

- The card renders a **weekday × hour heatmap**: 7 rows (Mon–Sun) × 24 columns
  (0–23), each cell shaded by the Ollama Cloud tokens used in that slot over the
  last 30 days. Pale cells = your cheapest hours to run AI.
- Per-model chart dropped. **My call (changeable):** keep a one-line caption with
  the top 3 models by tokens + the window total, so "which models" survives.
- **My call:** accent the quietest contiguous 3-hour window as the recommended
  slot.
- Card id stays `ollamamodels` (prefs/tests stable); visible title becomes
  "Ollama usage".
- Reader change: replace the flat 24-hour histogram with a **7×24
  `weekdayHours` grid** (weekday from the locale calendar); keep `periods` for the
  caption.

---

## Revision 2026-12-06c — sleeker / glanceable
Cineth: "more sleek and more useful … better to understand at a glance."
Calls (view-only; the 7x24 reader grid is unchanged, folded 24→6 in the view):

- **Insight headline** under the header: one plain-English line — the peak
  weekday-window and the quietest slot ("Peak: … · Quietest: … — run jobs here").
  This replaces reading 168 cells to find the pattern.
- **Grid coarsened to 7 days x 6 four-hour bands** (00/04/08/12/16/20): 42 larger
  cells instead of 168 tiny ones. Weekday-hours are summed into bands in the view.
- **Polish:** rounded cells, small gaps, empty cells dimmed to a faint grid so used
  bands stand out; a compact gradient legend in the header; the top-models caption
  demoted to a smaller secondary line.
- Empty/nil grid still -> `text.noActivity`.
