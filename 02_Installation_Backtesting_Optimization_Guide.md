# CRT EA — Installation, Backtesting & Optimization Guide

Companion to `01_CRT_EA_Specification.md`. This covers the remaining deliverables from the original build brief: installation instructions, backtesting instructions, and an optimization guide.

---

## 1. Installation

1. Copy the whole `MQL5` folder from this delivery into your terminal's data folder, merging it with the existing `MQL5` folder (MetaTrader 5 → File → Open Data Folder → `MQL5\`). Specifically:
   - `MainEA.mq5` → `MQL5\Experts\`
   - `Modules\*.mqh` → `MQL5\Experts\Modules\` (keep this as a subfolder of wherever `MainEA.mq5` lives — the `#include "Modules/X.mqh"` paths are relative)
2. Open MetaEditor (F4 from MT5, or the MetaEditor icon), locate `MainEA.mq5` in the Navigator, and press **Compile** (F7). Confirm zero errors. Warnings about unused variables are expected in a few places (defensive code paths) and are not a problem.
3. In MT5, open the Navigator (Ctrl+N), find **MainEA** under Expert Advisors, and drag it onto a chart of the symbol you intend to trade.
4. On the input dialog, **leave `InpEnableLiveTrading` at its default `false`** for your first run — see §3 below.
5. Confirm in the Experts/Journal tab that you see initialisation log lines from every module (`CMarketProfile initialised...`, `COrderBlocks initialised...`, etc.) with no `[ERROR]` lines. If any module fails to initialise, `OnInit` returns `INIT_FAILED` and the EA won't attach — check the Journal for which module and why (most common cause: an invalid/unavailable correlated symbol for SMT, or an invalid timeframe combination).

### Requirements
- MetaTrader 5 (build with Economic Calendar support if you intend to use the Phase 6 news filter — see §5 of the specification document).
- The symbol you attach the EA to must have its standard price/tick info available (this is automatic for all normal MT5 symbols).
- If using SMT (`InpUseSMTFilter = true`), the correlated symbol (`InpSMTCorrelatedSymbol`) must be visible in your Market Watch, or the EA will attempt to auto-select it — confirm in the Journal that this succeeded.

---

## 2. First Run — Validate Before Trusting It

Before anything else: attach the EA with `InpShowPanel = true` and watch the on-chart panel against live or historical price action you already understand. Confirm:
- The LTF/HTF Market Profile states change the way you'd expect when you watch the corresponding candles form.
- Order Block / FVG rectangles appear where you'd manually mark them.
- The Dealing Range box and Equilibrium line match your own reading of the chart.
- CRT signals appear on the two-candle sweep-and-reclaim pattern you'd expect, with sensible SL/TP lines.

This step matters more than backtesting accuracy, because it validates that the *deterministic rules actually match your mental model of the strategy* — backtesting will faithfully replay whatever the code does, bugs and all.

---

## 3. Backtesting (Strategy Tester)

1. Open the **Strategy Tester** (Ctrl+R in MT5).
2. Select **MainEA** as the Expert Advisor, choose your symbol, and pick a date range. Use **"Every tick based on real ticks"** modeling for the most realistic fills, especially since the CRT Pattern Engine and Key Level engines are candle-close-driven — tick-level modeling will not slow this EA down materially since most of the logic gates on `iTime(...,0)` bar-change checks, not per-tick computation.
3. **Leave `InpEnableLiveTrading` at its default (`false`) for your very first backtest pass.** This sounds counterintuitive for a backtest, but it lets you read the Journal log of `[SIGNAL-ONLY] Would open BUY/SELL...` lines and sanity-check the signals the pipeline is generating before any simulated money moves — the Strategy Tester still runs every engine identically either way.
4. Once you're satisfied with the signal quality, set `InpEnableLiveTrading = true` and run again. This time trades are actually simulated.
5. After the run completes, two things happen automatically (Phase 7):
   - The **Journal/Results tabs** show MT5's own built-in statistics.
   - A **custom report file** is written to `MQL5\Files\<InpReportFileName>` (default `CRT_EA_Report.txt`) containing: win rate, profit factor, expectancy per trade, average R-multiple (all trades and winners-only), max drawdown (absolute and %), and a full breakdown of trade count/win-rate/P&L **by session** — this last one directly answers "is this strategy actually working in the session I think it is?"
6. Open that file (Strategy Tester → right-click a completed pass → "Open XML" won't show it; instead browse to the terminal's `MQL5\Files\` folder directly, or use File → Open Data Folder from MT5).

### Reading the report
- **Profit Factor** below 1.0 means the strategy lost money over the test period — gross wins didn't cover gross losses.
- **Expectancy** is the average $ result per trade — the single most useful number for "is this worth running," since it already accounts for win rate and average win/loss size together.
- **Average RR (winners)** vs **Average RR (all)**: a large gap between these usually means either your stop-loss placement is too tight relative to how far winners run (leaving R on the table), or your loss rate is high enough to drag the "all trades" average down substantially — worth investigating either way.
- **Session distribution**: if one session dominates both trade count and profitability, that's a strong candidate for a session filter (Phase 6) restricting trading to just that window in live use, rather than running 24 hours a day on the strength of one session's edge.

### Known backtesting limitation (documented, not hidden)
The drawdown figures in the custom report are computed from the **closed-trade equity curve**, not tick-by-tick floating equity. MT5's own built-in Strategy Tester drawdown statistic (visible in the standard Results tab) *does* account for floating equity and should be treated as the authoritative drawdown number; the custom report's drawdown is a useful cross-check, not a replacement.

---

## 4. Optimization Guide

Use MT5's Strategy Tester **Optimization** tab. For each input you want to optimize, check its "optimize" checkbox in the Expert Properties inputs table and set Start/Step/Stop. Recommended starting ranges, per the build brief's Step 18:

| Input | Suggested Range | Step | Notes |
|---|---|---|---|
| `InpCRTSLBufferPips` (Stop Loss buffer) | 1 – 10 | 1 | Wider isn't always better — this interacts with `InpCRTMinSweepPips` (below); optimize them together, not independently, if you can afford the combinatorial cost. |
| `InpCRTTargetOppositeExtreme` (RR / target selection) | `true` / `false` | — | Boolean — tests "opposite range extreme" vs "Equilibrium" as TP1. |
| `InpBreakEvenTriggerRR` | 0.5 – 2.0 | 0.25 | Interacts with `InpPartialTPPct` — a very early break-even combined with a large partial-close can strangle winners. |
| `InpUseSessionFilter` + individual session toggles | `true`/`false` combinations | — | Use the Phase 7 session-distribution report *first* to see which sessions actually carry the edge before blindly optimizing all five toggles — five independent booleans is a large search space for little insight if you already have the data pointing at one or two sessions. |
| `InpCRTEntryModel` | Turtle Soup / Order Block / FVG | — | Categorical — run as three separate optimizations (one per model) rather than treating it as a continuous parameter, since the three models have fundamentally different signal timing. |
| `InpMinFVGSizePips` | 1 – 10 | 1 | Only matters when `InpCRTEntryModel = CRT_ENTRY_FVG`; also affects the Key Level engine's `IsAtKeyLevel()` check used by the Narrative gate regardless of entry model. |
| `InpSweepMinPips` / `InpCRTMinSweepPips` | 1 – 8 | 1 | "Liquidity sweep size" from the brief — the two sweep-size inputs (Market Structure Engine's general one, and the CRT Pattern Engine's own) can be optimized together or independently depending on whether you want them coupled. |

### Optimization criterion (`InpOptimizationCriterion`)
Set the Strategy Tester's optimization criterion to **"Custom max"** and this EA's `OnTester()` will supply the value based on `InpOptimizationCriterion`:
- `OPT_NET_PROFIT` — raw $ profit. Simple, but rewards over-leveraging and long test periods equally; use with caution.
- `OPT_PROFIT_FACTOR` — rewards consistency, but can be gamed by very low trade counts (one big winner, one tiny loser = huge profit factor on garbage sample size). The engine already discards zero-trade parameter sets, but a 2-trade result can still slip through — sanity check trade count on your best results.
- `OPT_EXPECTANCY` (default) — average $ per trade. A reasonable general-purpose default; balances win rate and win/loss size without being as gameable as raw profit factor.
- `OPT_SHARPE_LIKE` — expectancy divided by the standard deviation of trade P&L, scaled by √(trade count). Rewards *consistency* more than either of the above; better for finding robust parameter regions rather than lucky spikes.
- `OPT_WINRATE_X_TRADES` — win rate × trade count. Deliberately biases toward parameter sets that both win often *and* trade frequently — useful if you specifically want to avoid over-fit, low-frequency parameter combinations, at the cost of potentially preferring a mediocre-but-frequent setup over a excellent-but-rare one.

**Practical advice**: run the same optimization with two or three different criteria and compare the top results across all of them. A parameter combination that ranks well under every criterion is a much stronger candidate than one that only wins under a single metric — that's usually a sign of curve-fitting to that metric's specific blind spot.

### Walk-forward is on you
This EA does not implement automated walk-forward analysis. MT5's Strategy Tester supports it manually (optimize on an earlier date range, then run — not optimize — on a later out-of-sample range with the winning parameters locked in). Given how much pattern-matching this strategy does (candle-range sweeps, key levels, order flow), out-of-sample validation matters more here than for a simpler indicator-crossover system — strongly recommend not skipping this step before considering live deployment.

---

## 5. Where to Go From Here

- Cross-reference every design decision against `01_CRT_EA_Specification.md` §§9, 12 (Phase 2 assumptions), 13 (Phase 3), 15 (Phase 4), 16 (Phase 5), 18 (Phase 6) — every deterministic-vs-discretionary judgment call made while building this is documented there, not buried in code comments only.
- If any interpretation doesn't match what you understood from the accompanying video course, the relevant single function is usually named directly in the assumption text (e.g., "revisit `CRiskManager::CalculateLotSize()`") — these are all isolated, single-function changes, not deep architectural rewrites.
