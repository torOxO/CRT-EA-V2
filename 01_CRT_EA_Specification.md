# Candle Range Theory (CRT) EA — Trading Specification
Source: *The Candle Range Theory - Sham CPI.pdf* (116 pages) + build brief
Status: Phase 1 baseline (Market Structure Engine). Will be extended as later phases land.

---

## 1. Definitions

| Term | Working Definition | Determinism |
|---|---|---|
| **Candle Range Theory (CRT)** | A model that reads the *range* of a reference candle (typically the prior HTF candle) as a proxy for a dealing range: the candle's high/low are treated as liquidity, and the subsequent candle's manipulation-then-expansion behaviour relative to that range generates the trade. | Deterministic once reference candle + ATR/body filters are fixed. |
| **Market Profile** | The current behavioural "state" of price: one of Range, Expansion, Retracement, Reversal, Manipulation. | Deterministic — see §3 rules. |
| **Key Level** | A price level price is expected to react to: swing high/low, order block, breaker block, FVG. | Deterministic detection, see §4. |
| **Dealing Range** | The range created once price has taken *both* a swing high and a swing low and produced a clean expansion leg between them. | Deterministic, see §5. |
| **Premium / Discount** | Dealing range split at the 50% (equilibrium) level. Upper half = Premium (favor shorts/sell-side draw). Lower half = Discount (favor longs/buy-side draw). | Deterministic arithmetic. |
| **Expansion** | Directional displacement through/beyond a prior structural point, confirmed by candle body size and close-through. | Deterministic — ATR/body-ratio threshold, configurable. |
| **Reversal** | A Manipulation event immediately followed by Expansion in the opposite direction. | Deterministic composite of Manipulation + Expansion. |
| **Manipulation** | Price wicks through a swing point (sweeps liquidity) but closes back inside the prior range within N candles — a false break. | Deterministic — wick-beyond + close-back-inside + bar-count window. |
| **Retracement** | A pullback inside an existing expansion leg that does **not** take out the leg's originating swing point. | Deterministic — Fibonacci/percentage-of-leg threshold, configurable. |
| **Draw on Liquidity (DoL)** | The next objective price is being driven toward — opposing swing point, unfilled FVG, or session high/low. | Deterministic, resolved through the Order Flow Engine (§6). |
| **PD Array Matrix** | The ranked set of PD arrays (order blocks, breakers, FVGs, liquidity pools) used to time entries within a dealing range. | Deterministic ranking; documented in §4. |
| **Narrative** | The composite directional bias formed by combining HTF bias + dealing range position + market profile + key levels + DoL + session + (optional) SMT/seasonality. | Deterministic AND of sub-signals (§7). |
| **Order Flow** | The sequence of expansion/manipulation/retracement events that describes *how* price is delivering toward the draw on liquidity. | Deterministic composite, see §6. |

---

## 2. Market Profile + Key Level Outcome Matrix (core state machine)

This table is the heart of the state engine and drives `CMarketProfile::GetExpectedOutcome()`.

| Last Profile | Key Level Present at current price? | Expected Next Outcome |
|---|---|---|
| Expansion | No | Retracement / Range |
| Expansion | Yes | Reversal |
| Ranging | No | Manipulation |
| Ranging | Yes | Expansion |
| Reversal | No | Retracement |
| Reversal | Yes | Range |
| Retracement | Yes | Expansion |
| Manipulation | Any | Expansion |

Implementation note: "Key Level Present" = price is currently trading inside/at a detected Order Block, Breaker Block, or unmitigated FVG (see §4). This is evaluated fresh on every new bar close of the working timeframe.

---

## 3. Market Structure Rules (deterministic thresholds — Phase 1 defaults, all configurable inputs)

- **Swing detection**: fractal-style, `SwingLookback` bars either side (default 5).
- **Expansion**: a close beyond the last opposite swing point, where the breakout candle's body ≥ `ExpansionBodyRatio` (default 0.6) of its range AND range ≥ `ExpansionATRMultiplier` (default 1.2) × ATR(`ATRPeriod`, default 14).
- **Manipulation**: a wick pierces a swing point by ≥ `SweepMinPips` but price closes back inside the prior range within `ManipulationWindowBars` (default 3) candles, without a qualifying Expansion candle in between.
- **Reversal**: a confirmed Manipulation event where the very next Expansion event fires in the opposite direction to the swept structure.
- **Retracement**: price pulls back into an existing Expansion leg without breaching the leg's originating swing, and remains within `RetracementMaxPct` (default 78.6%) of the leg.
- **Range**: no Expansion event within `RangeLookbackBars` (default 20) and successive swing highs/lows within `RangeEqualityTolerance` (default 0.1 × ATR) of each other.

Trade filter (per the brief): **only trade Expansion and Reversal states; Range, Manipulation, and Retracement are stand-down states** (Manipulation is used as a *setup trigger* for the following Reversal/Expansion, not a state to enter on directly).

---

## 4. Key Level Engine

- **Swing High/Low**: fractal pivot, `SwingLookback` bars.
- **Order Block**: *"The candle that dips below a low (or above a high) and is later engulfed."* → last opposite-colour candle immediately preceding a qualifying Expansion move, whose range is later fully traded through (engulfed) by price.
- **Breaker Block**: *"The high that takes out a low, or the low that takes out a high, and is later retested."* → a failed swing point (former Order Block that gets invalidated) that flips polarity and is revisited.
- **Fair Value Gap (FVG)**: 3-candle imbalance — gap between candle 1's high/low and candle 3's low/high, with `MinFVGSizePips` as the minimum qualifying size (input).

Ranking for the PD Array Matrix (nearest-to-price first, most recent first): unmitigated FVG → Order Block → Breaker Block → Swing liquidity.

---

## 5. Dealing Range Engine

- **Formation rule**: a Dealing Range is confirmed once price has taken out both a prior swing low and swing high and produced one clean Expansion leg connecting them.
- **Range High / Range Low**: the two swing extremes that bound the leg.
- **Equilibrium**: `(RangeHigh + RangeLow) / 2`.
- **Premium**: price between Equilibrium and RangeHigh → sell-side bias.
- **Discount**: price between Equilibrium and RangeLow → buy-side bias.

---

## 6. Order Flow / Draw on Liquidity Rules

| Position in Range | Current Profile | Draw Direction |
|---|---|---|
| Premium Key Level | Expansion | Retracement expected (bullish leg pausing) |
| Discount Key Level | Expansion | Reversal expected (bullish → bearish) |
| Discount Key Level | Expansion | Retracement expected (bearish leg pausing) |
| Premium Key Level | Expansion | Reversal expected (bearish → bullish) |

*(Directional pairing resolved against current HTF bias — implemented in the Narrative Engine, Phase 4.)*

---

## 7. Narrative Engine (Phase 4 — stub only in Phase 1)

Trade permission = logical AND of: HTF Bias, Dealing Range position (Premium/Discount), Market Profile state (Expansion/Reversal only), Key Level presence, Draw on Liquidity direction agreement, Session filter, (optional) Seasonal tendency, (optional) SMT confirmation.

---

## 8. Timeframe Framework

| Mode | HTF | ITF | LTF | Entry |
|---|---|---|---|---|
| Intraday | Daily / H4 | H1 | M15 | M15 / M5 / M1 |
| Scalping | M15 | M5 | M1 | M1 |

All timeframes are `ENUM_TIMEFRAMES` inputs — no hardcoding.

---

## 9. Assumptions Made (Phase 1)

1. Numeric thresholds (ATR multiplier, body ratio, sweep window, retracement %) are **not stated as hard numbers in the PDF's discretionary text** — the PDF describes them conceptually. I've set conventional ICT/CRT-community defaults and exposed every one as an EA input so they can be optimized rather than baked in.
2. "Engulfed" for Order Blocks is implemented as *fully traded through by a later candle's range*, the standard ICT interpretation — the PDF doesn't give a pixel-level rule.
3. Manipulation → Reversal linkage assumes the reversal Expansion must be the *first* qualifying Expansion after the sweep (no intervening opposite Expansion). This is the most common CRT community interpretation; alternative readings (allowing multiple sweep attempts) are noted as a future input `AllowMultiSweepReversal`.

## 10. Discretionary / Not-Yet-Automatable Sections (to revisit)

- **Narrative weighting when signals conflict** (e.g., HTF bullish bias but LTF Manipulation → Reversal bearish) — the PDF treats this as trader judgment; Phase 4 will need an explicit priority/override rule confirmed with you before it's coded.
- **Seasonal tendencies** — described qualitatively in the PDF (e.g. month-of-year, day-of-week biases); needs a lookup table, will be built as data-driven config in Phase 4.
- **SMT Divergence "strength"** — the PDF discusses degrees of divergence conviction, which is inherently comparative/subjective; Phase 1 defers this to a binary divergence/no-divergence flag, refined later if needed.

---

## 11. Build Phases (as recommended)

1. **Market Structure Engine** ✅ delivered
2. **Key Levels Engine** ✅ delivered
3. **Dealing Range + CRT Pattern Engine** ✅ delivered
4. **Narrative Engine + Order Flow** ✅ delivered
5. **Entry/Trade Execution + Risk Management** ✅ delivered
6. **Session + News filters** ✅ delivered
7. **Backtesting & Optimization reporting** ✅ delivered (this update — see §20)

**All seven phases complete.** See `02_Installation_Backtesting_Optimization_Guide.md` for the remaining deliverables (installation, backtesting, and optimization instructions).

---

## 12. Phase 2 — Key Level Engine (implementation notes)

**Order Blocks** (`OrderBlocks.mqh`): the last opposite-colour candle immediately before a qualifying Expansion candle (same Expansion test as §3: body ratio + ATR multiple). Zone bounds use the **wick-vs-body rule** from the source material (p.20): if the candle's wick (on the side facing the expansion) is larger than its body, the zone is the full candle range; otherwise it's body-only. The alternative rule shown on the same page — basing it on where the *next* candle's close falls relative to the OB candle's open/high/low — was not used because it requires knowing the future candle at zone-creation time, making the zone retroactively defined; this is flagged as an assumption below in case you'd prefer that interpretation instead.

**Breaker Blocks**: created automatically the moment an Order Block is *mitigated* (price fully trades through/closes beyond the zone) — the zone flips polarity per the spec's "high that takes out a low... and is later retested" definition. `breakerRetested` flags once price revisits the flipped zone.

**Fair Value Gaps** (`FVG.mqh`): classic 3-candle imbalance, minimum size gated by `InpMinFVGSizePips`. Tracks partial fill percentage, not just filled/unfilled, since partial fill is commonly used as a confluence weight later (Phase 4 Narrative Engine can threshold on this rather than only a binary flag).

**Liquidity Pools** (`Liquidity.mqh`): equal-highs / equal-lows clustering using the same ATR-relative tolerance as the Range-detection rule in Phase 1, for consistency. Session-based liquidity (Asian/London/NY highs-lows) is **not** in this phase — it depends on the Session Manager (Phase 6) and is called out again here as a deferred item.

**`KeyLevels.mqh`** is the aggregator the rest of the EA talks to. It exposes:
- `IsAtKeyLevel(price, bullishOut)` — now wired into the Market Structure Engine's matrix lookup (`MainEA.mq5` no longer stubs this).
- `GetRankedPDArrays(price, out[])` — nearest-first, ranked FVG → Order Block → Breaker Block → Liquidity per §4.

**Chart visualization**: Order Blocks, Breakers, and unfilled FVGs are now drawn as rectangles (`DrawKeyLevels()` in `MainEA.mq5`), redrawn once per new LTF bar and capped at 40 objects per type for chart performance. Dealing ranges / Premium-Discount zones are deferred to Phase 3 since they depend on the Dealing Range Engine.

### Assumptions added in Phase 2
4. Order Block zone-bounds use the wick-vs-body heuristic, not the close-position heuristic (see above) — revisit if the accompanying video course defines one as primary.
5. A mitigated Order Block is assumed to *always* flip into a Breaker Block — no separate "dead zone with no breaker" case is currently modelled.
6. Liquidity pool clustering requires ≥2 swing points within tolerance to register as a "pool" — a lone, unrepeated swing high/low is treated as ordinary swing structure (Phase 1), not liquidity, to avoid double-counting every swing as a pool.

---

## 13. Phase 3 — Dealing Range + CRT Pattern Engine (implementation notes)

### Dealing Range Engine (`DealingRanges.mqh`)
Formation exactly follows spec §5: the engine watches the LTF Market Profile's most recent swing high and swing low, and confirms a Dealing Range only once `CMarketProfile::HasExpansionSince()` reports a qualifying Expansion/Reversal event at or after the later of those two swings — i.e. the range isn't just "the last swing high and low," it requires the connecting expansion leg the spec calls for. Premium/Discount classification adds a configurable **Equilibrium band** (`InpEquilibriumTolerancePct`, default 5%) around the exact 50% line, since treating a single tick either side of true equilibrium as "Premium" or "Discount" is noisy in practice — this is a Phase 3 addition beyond what the spec strictly states, flagged as an assumption below.

### CRT Pattern Engine (`CRTPatterns.mqh`) — the actual Candle Range Theory model
This is the two-candle model directly from the source PDF's "Ranging Candle" / "Manipulation Candle" chapter:

- **Candle 1 (Reference/Range candle)**: its high and low *are* the dealing range for this pattern (distinct from the Phase 3 Dealing Range Engine above — this is a per-signal, local range, read fresh off `InpCRTReferenceTF`).
- **Candle 2 (Manipulation candle)**: must wick beyond one side of candle 1's range by at least `InpCRTMinSweepPips`.
  - **Bullish setup**: wicks below candle 1's low, closes back above it → high-odds bullish reversal targeting the opposite end of the range (candle 1's high) as TP1.
  - **Bearish setup**: wicks above candle 1's high, closes back below it → high-odds bearish reversal targeting candle 1's low as TP1.
  - **High vs low odds**: exactly per the PDF — if candle 2's close lands back *inside* the range, it's flagged `highOdds = true`; if it closes beyond the swept level (outside the range), `highOdds = false` and (by default, `InpCRTRequireHighOdds = true`) the signal is recorded but never made actionable.
- **Invalidation**: price closing beyond the stop-loss level (sweep wick + `InpCRTSLBufferPips`) before the signal triggers.
- **Stop Loss**: sweep extreme (the manipulation candle's wick tip) plus a buffer — one of the seven SL methods the PDF lists (§9 assumption below covers why this one was chosen as the Phase 3 default).
- **Targets**: TP1 = opposite end of the local range (or Equilibrium, if `InpCRTTargetOppositeExtreme = false`); TP2 = one range-width extension beyond TP1, refined to the nearest unswept liquidity pool beyond TP1 if the Entry-TF Key Level engine has one (this is the Draw-on-Liquidity concept from §6, applied concretely).

### Entry Models (spec §8 / PDF Ch. 27)
- **Turtle Soup** (`CRT_ENTRY_TURTLE_SOUP`, default): no confirmation candle required — the signal is `READY` the moment the manipulation candle closes.
- **Order Block** (`CRT_ENTRY_ORDER_BLOCK`): waits for a qualifying Order Block to form *after* the manipulation candle, in the trade direction, on `InpEntryTF` (checked via the Entry-TF `CKeyLevels` instance added this phase). Entry price = the near edge of that OB zone.
- **Fair Value Gap** (`CRT_ENTRY_FVG`): same idea, waits for a same-direction FVG on `InpEntryTF`.
- Both conformational models expire (`CRT_STATUS_EXPIRED`) if no confirmation forms within `InpCRTMaxConfirmationBars` bars of the reference timeframe, and invalidate if price closes through the stop-loss while still pending.

Signals never place trades in this phase — they reach `CRT_STATUS_READY` and sit there for Phase 5's Trade Execution Engine to consume via `GetActiveSignal()` / `MarkTriggered()`.

### Assumptions added in Phase 3
7. **Equilibrium tolerance band** (`InpEquilibriumTolerancePct`) is a Phase 3 addition not explicitly specified in the PDF's Premium/Discount definition — the source material draws a hard 50% line. Set the input to 0 to restore a strict, non-banded 50% split if you'd rather match the PDF literally.
8. **Stop-loss method**: the PDF lists seven valid ways to place a stop (HTF key levels, LTF refined key levels, standard deviations, OB stop-loss, swing points at key times, fixed pips, or a combination) and explicitly says the *combination* approach is the recommended one once you've gathered data on what works. Phase 3 implements the simplest single method — sweep-wick-plus-buffer — as the deterministic default so the pattern engine is usable standalone; Phase 5 (Risk Management) is the right place to layer in OB-based or key-level-based stops as selectable alternatives, since that's where the position-sizing math also lives.
9. **TP2 liquidity refinement** only looks at liquidity *pools* (equal highs/lows) from the Entry-TF Key Level engine, not unfilled FVGs beyond TP1 — the PDF treats both as valid draws. Worth revisiting once the Narrative Engine (Phase 4) formally ranks competing draws on liquidity.
10. The CRT reference candle timeframe (`InpCRTReferenceTF`) is independent from `InpLTF` by design, since the PDF's examples show the pattern read on whatever timeframe fits the trader's style (the brief's own Scalping table uses M15 as the "HTF" reference) — defaulted to M15 here but fully configurable.

---

## 15. Phase 4 — Narrative Engine + Order Flow (implementation notes)

### The AND-gate (`Narrative.mqh`, `CNarrative::Evaluate()`)
Exactly the composite from spec §7: a trade is permitted only when **all** of the following hold simultaneously:

1. **HTF Bias is not neutral** — the HTF Market Profile engine (already running since Phase 1) must currently be in a tradable state (Expansion or Reversal); its direction becomes the HTF Bias. If the HTF is Ranging, Retracing, or Manipulating, bias = Neutral and no trade is permitted, full stop.
2. **Order Flow agrees with HTF Bias** (see disambiguation below).
3. **A Key Level is present** at the current price (Phase 2 engine).
4. **Session filter passes** (Phase 6 stub — always `true` for now, isolated into `IsSessionOk()` so only that one function needs replacing later).
5. **Seasonal filter passes** (optional, off by default).
6. **SMT filter passes** (optional, off by default, needs a correlated symbol configured).

### Disambiguating the Order Flow table (spec §6)
The original table listed four rows that look contradictory in isolation ("Discount + Expansion → Reversal" *and* "Discount + Expansion → Retracement" both appearing). Cross-checking against the build brief's Step 6 phrasing ("Bullish Draw: Premium KL + Expansion = Retracement, Discount KL + Expansion = Reversal — Bearish Draw: Discount KL + Expansion = Retracement, Premium KL + Expansion = Reversal") clarifies that the table is keyed by **which side the current HTF draw favors**, not by candle colour alone. Implemented as:

| HTF Bias (Draw) | LTF Zone | LTF must show | Meaning |
|---|---|---|---|
| Bullish | Discount | Reversal (bullish) | Discount = buy-side zone agrees with a bullish draw → this is the launch leg. **Tradeable.** |
| Bullish | Premium | (Retracement) | Premium opposes a bullish draw → just a pause, not a signal. **Not tradeable.** |
| Bearish | Premium | Reversal (bearish) | Premium = sell-side zone agrees with a bearish draw → launch leg. **Tradeable.** |
| Bearish | Discount | (Retracement) | Discount opposes a bearish draw → pause only. **Not tradeable.** |

Only the two "Tradeable" rows produce `orderFlowAgrees = true`; this is intentionally the strictest possible reading — no continuation/retracement entries are modelled in Phase 4. If you'd rather also permit continuation entries *after* the Retracement completes (i.e., late-entry with the trend rather than only reversal-off-the-level entries), that's a Phase 5 decision about which CRT/entry-model signals it chooses to act on, since Narrative's job here is only to gate direction and permission, not to pick which signal fires.

### SMT Divergence (`SMT.mqh`)
Deterministic, binary implementation per spec §10: compares the primary symbol's last two swing highs/lows against a correlated symbol's (`InpSMTCorrelatedSymbol`, any pair — not limited to the PDF's example lists of EURUSD/GBPUSD or NAS100/US30). A bullish divergence = primary makes a lower low while the correlated symbol fails to; bearish = mirror image. No "strength" scoring — off by default (`InpUseSMTFilter = false`) and simply doesn't block trades if left disabled or if no correlated symbol is set.

### Seasonal Tendency
Implemented as a lightweight CSV input (`InpSeasonalBullishMonths` / `InpSeasonalBearishMonths`, e.g. `"11,12,1"`) rather than a full historical-seasonality calculator — the PDF's seasonal chapter shows 15–40 year seasonal average charts, which is a data-sourcing problem (you'd need historical seasonal averages per instrument, not something derivable from the chart history MT5 gives an EA) rather than a rules problem. This input lets you hand-encode your own seasonal read per symbol; a proper seasonal-database version is a candidate for a later add-on once you have a data source for it. Off by default.

### Session Filter
Deliberately left as a one-line stub (`CNarrative::IsSessionOk()`) that always returns `true` — the real session windows (London/NY/Asia, Kill Zones) are Phase 6's job (`SessionManager.mqh`, per the original architecture). Isolating it now means Phase 6 only touches one function rather than every caller of the Narrative engine.

### What Phase 5 will consume
`CNarrative::Evaluate()` returns a `NarrativeResult` with a `tradePermitted` flag, direction, and a human-readable `reason` string. The Trade Execution Engine (Phase 5) is expected to only act on a `CRTSignal` (Phase 3) that's `READY` **and** occurs while `tradePermitted == true` and the CRT signal's direction matches `NarrativeResult.bullish` — that final AND is Phase 5's responsibility, not Phase 4's, since Phase 4 doesn't know about specific CRT signals, only the macro narrative.

### Assumptions added in Phase 4
11. The Order Flow table's ambiguity (two contradictory-looking rows) was resolved using the build brief's own Step 6 phrasing as the tie-breaker (see disambiguation above) — worth a sanity check against your own understanding of the material before this becomes load-bearing for real trades.
12. Only Reversal-off-the-level entries are gated as tradeable; Retracement continuation entries are explicitly excluded from Phase 4's permission gate (see above) — flagged in case that's not the intended trading style.
13. Seasonal tendency is data-input-driven (manual CSV), not a computed historical average, since MT5's own price history isn't a reliable source for 15–40-year seasonal patterns.
14. SMT divergence uses simple last-two-swing comparison, not a ranked "conviction" score — per the original discretionary-items list in §10.

---

## 16. Phase 5 — Trade Execution + Risk Management (implementation notes)

### ⚠️ Safety switch — read this before running on a live account
`InpEnableLiveTrading` defaults to **false**. In that mode the EA runs every engine end-to-end, evaluates every CRT signal against the Narrative gate and Risk Manager exactly as it would live, and logs precisely what it *would* have traded (`[SIGNAL-ONLY] Would open BUY EURUSD 0.10 lots @ ...`) — but sends nothing to the broker. Flip it to `true` only after you've watched that log against real price action (ideally in the Strategy Tester first, then a demo account) and you're satisfied the logic matches your expectations. This isn't a formality — it's the recommended way to validate four phases of inference-heavy pattern detection before it touches money.

### Risk Manager (`RiskManager.mqh`) — every Step 10 input, implemented
- **Position sizing**: three modes exactly per spec — `SIZING_FIXED_LOT`, `SIZING_PERCENT_RISK` (lot size derived from `%` of equity ÷ stop-loss distance, using the symbol's actual tick value so it's correct across FX/metals/indices), and `SIZING_DYNAMIC_RISK`.
- **MaxDailyLoss / MaxWeeklyLoss**: tracked against equity at the start of the calendar day/week (broker server time), reset automatically at each boundary.
- **MaxConsecutiveLosses / MaxTradesPerDay / DailyProfitTarget**: straightforward counters, all optional (set to 0 to disable).
- All six checks are ANDed in `CanTrade()` — a single failing check blocks the trade and reports which one, surfaced on the chart panel.

### Trade Manager (`TradeManager.mqh`)
- Uses MT5's standard `CTrade` library for order sends/modifications rather than hand-rolled `OrderSend` calls — this is the well-tested, standard approach and avoids reinventing retry/fill-mode handling.
- **Partial Take-Profit**: closes `InpPartialTPPct`% of the position at TP1, then extends the remaining runner's target to TP2 (the CRT Pattern Engine's extended draw-on-liquidity target from Phase 3).
- **Break-even**: moves the stop to entry (+ small buffer) once price reaches `InpBreakEvenTriggerRR` multiples of the original risk.
- **Trailing stop** (optional, off by default): trails behind price by a fixed pip distance once `InpTrailingStartRR` is reached.
- Position state (has break-even been applied? has the partial fired?) is tracked in an internal ticket-indexed array, since MT5 positions don't natively carry custom EA state — this is standard practice, not a workaround for a bug.

### Wiring (`MainEA.mq5`, `TryExecuteSignal()`)
A trade is only sent when **all** of these are true simultaneously, evaluated fresh every tick:
1. CRT Pattern Engine has a signal at `CRT_STATUS_READY` (Phase 3).
2. Narrative Engine's `tradePermitted == true` **and** its bias direction matches the signal's direction (Phase 4).
3. Risk Manager's `CanTrade()` returns true (Phase 5, this update).

Only then is lot size computed and the order sent (or logged, in signal-only mode); the signal is marked `TRIGGERED` so it won't be acted on twice.

### Assumptions added in Phase 5
15. **"Dynamic lot size"** has no formula specified in the source PDF. `SIZING_DYNAMIC_RISK` was implemented as percent-risk that shrinks by `InpDynamicRiskReductionPct`% per consecutive loss (floored at 25% of base risk) — a conservative, defensible interpretation, but genuinely a judgment call. If you have a different formula in mind (e.g., scaling with win-rate, or with account drawdown rather than loss streak), this is the function to swap: `CRiskManager::CalculateLotSize()`.
16. **TP1 vs TP2 order placement**: the broker-side order is placed with TP1 as its take-profit; TP2 is applied programmatically to the remaining runner only after the partial close fires. This avoids relying on multi-target order types that not all brokers/symbols support identically.
17. **Break-even and trailing stop both check every tick**, not just on new bars — this matches how these features are conventionally expected to behave (they shouldn't wait for a candle close to protect profit), unlike the pattern-detection engines which are intentionally bar-based for determinism.
18. Closing positions on EA removal (`OnDeinit`) was deliberately **not** implemented — removing the EA from a chart (e.g., to update it) should never force-close a live trade. Manage open positions manually or via `CTradeManager::CloseAll()` if you want that behaviour; it's exposed but not auto-invoked.

---

## 17. Current Full Input Reference (Phases 1–5)

All thresholds and behaviours described in §§1–16 are live EA inputs — see `MainEA.mq5` input groups: *Timeframe Framework*, *Market Structure Engine*, *Key Level Engine*, *Dealing Range Engine*, *CRT Pattern Engine*, *Narrative Engine*, *Risk Management*, *Trade Execution*, *Logging/Debug*. Nothing is hardcoded without a corresponding input, including the live-trading safety switch itself.

---

## 18. Phase 6 — Session + News Filters (implementation notes)

### Session Manager (`SessionManager.mqh`)
Implements all five windows from spec Step 11 — Asia, London, New York, London Kill Zone, New York Kill Zone — each independently toggle-able with its own start/end time. Replaces the Phase 4 stub in `CNarrative::IsSessionOk()`, which now delegates to this module.

**⚠️ Read this before enabling any session window**: all times are entered and compared in **the trade server's time** (`TimeCurrent()`), not your local time, not GMT, and not broker-GMT-offset-adjusted time. Broker servers commonly run GMT+2 or GMT+3 (sometimes with their own DST rules that don't match yours), so the default windows shipped here (e.g. London 07:00–16:00, New York 12:00–21:00 server time) are reasonable approximations assuming a GMT+2/3 server — but you should verify against your specific broker (`Journal` tab shows server time, or compare `TimeCurrent()` to `TimeGMT()` in a quick script) before trusting these defaults for live trading. This is exactly the kind of detail that's easy to get subtly wrong and silently trade the wrong hours.

If no session window is enabled, the filter imposes no restriction (matches spec default — sessions are opt-in, not opt-out).

### News Filter (`NewsFilter.mqh`)
Implements spec Step 13 using MT5's native Economic Calendar API (`CalendarValueHistory`, `CalendarEventById`, `CalendarCountryById`) — no third-party data source required, but with an important caveat: **not every broker feeds this calendar**. Some brokers (mainly MetaQuotes-run demo servers and larger retail brokers) populate it fully; others provide sparse or no data. The filter is deliberately **fail-open**: if the calendar returns zero events for the query window, it does not block trading (it logs a one-time warning instead) — the alternative (fail-closed) would silently freeze a live EA forever on a broker that simply doesn't support the calendar, which is a worse failure mode than occasionally trading through an unflagged news event.

Currency matching is done against the traded symbol's base and profit currencies (`SYMBOL_CURRENCY_BASE` / `SYMBOL_CURRENCY_PROFIT`), so it works for any symbol, not just the PDF's FX examples — applies equally to metals/indices where the "currency" match is more about the underlying's quote currency.

### What changed in `Narrative.mqh`
- `NarrativeResult` gained a `newsOk` field alongside the existing `sessionOk`.
- `CNarrative::Evaluate()` now takes `CSessionManager&` and `CNewsFilter&` (plus the trading symbol) as additional parameters, and both are included in the final AND-gate and in the human-readable block `reason` string.
- The SMT correlated-symbol default pairs mentioned in the original brief (EURUSD/GBPUSD, NAS100/US30) were never hardcoded — Phase 4 already made `InpSMTCorrelatedSymbol` a free-text input, so any pair works. Nothing changed there in Phase 6; noted here only to confirm Step 12 is fully covered by the Phase 4 delivery, not left partially done.

### Assumptions added in Phase 6
19. Session windows are compared in server time, not local/GMT time — see the warning above. This is the single most likely thing to be silently wrong for a new user without checking it first.
20. News filter defaults to high-importance-only (`CALENDAR_IMPORTANCE_HIGH`), matching the spec's "high-impact news" wording, and defaults to *disabled* (`InpUseNewsFilter = false`) since not every broker supports the underlying calendar feed.
21. The news filter's fail-open behavior on missing calendar data is a deliberate safety choice, not an oversight — a fail-closed design would be strictly more "correct" in principle but would break the EA outright on brokers without calendar support, which is worse in practice than occasionally missing a news flag.

---

## 19. Current Full Input Reference (Phases 1–6)

All thresholds and behaviours described in §§1–18 are live EA inputs — see `MainEA.mq5` input groups: *Timeframe Framework*, *Market Structure Engine*, *Key Level Engine*, *Dealing Range Engine*, *CRT Pattern Engine*, *Narrative Engine*, *Session Filters*, *News Filter*, *Risk Management*, *Trade Execution*, *Logging/Debug*.

---

## 20. Phase 7 — Backtesting & Optimization Reporting (implementation notes)

### Backtest Statistics (`BacktestStatistics.mqh`)
Implements every metric from spec Step 17: win rate, profit factor, drawdown (absolute + %), expectancy, average RR (both across all trades and winners-only, since these tell different stories — see the guide doc), and trade distribution by session. Every closed trade is captured via `OnTradeTransaction` (already listening for closing deals since Phase 5's Risk Manager needed the same hook) and logged with its R-multiple and the session tags active at the moment it was *opened* (not closed — captured in `TradeManager`'s per-position state precisely so this distinction doesn't get muddled).

A full report — summary plus a per-trade CSV-style log — is written to `MQL5\Files\<InpReportFileName>` both at the end of a Strategy Tester pass (`OnTester()`) and, optionally, whenever the EA is deinitialised (`InpSaveReportOnDeinit`, default on) so the same reporting also works for demo/live monitoring, not just backtests.

### Optimization support (spec Step 18)
Two things were built, matching the two different meanings "optimization" has in the brief:
1. **A `OnTester()`-backed custom optimization criterion** (`InpOptimizationCriterion`), so MT5's Strategy Tester "Custom max" optimization mode has something meaningful to maximize beyond raw profit — five selectable criteria (net profit, profit factor, expectancy, a Sharpe-like consistency score, and win-rate × trade-count), documented with trade-offs in the companion guide.
2. **Recommended parameter ranges** for Stop Loss, RR, session filters, confirmation filters, FVG size, and liquidity sweep size — these are inherently a documentation deliverable (Strategy Tester optimization ranges are configured in the Expert Properties dialog, not in code), so they live in `02_Installation_Backtesting_Optimization_Guide.md` rather than as EA inputs.

### Assumptions added in Phase 7
22. **Drawdown is computed from the closed-trade equity curve**, not tick-by-tick floating equity — flagged explicitly in both this doc and the guide, with MT5's own built-in Strategy Tester drawdown statistic recommended as the authoritative cross-check.
23. **Session tag on a trade record reflects which sessions were active at entry**, using the same `CSessionManager::ActiveSessionsText()` used elsewhere — if multiple session windows are enabled and overlap, a trade gets tagged with all of them concatenated (e.g. "London NewYorkKZ"), which the session-distribution report treats as its own distinct bucket rather than double-counting the trade into two buckets. This is a simplification worth knowing about if you enable many overlapping session windows at once.
24. The five optimization-criterion options are a judgment call about what "good" means for this strategy — none of them is uniquely correct, which is exactly why all five are exposed rather than picking one silently. The guide's advice to cross-check top results across multiple criteria is the practical mitigation for this.

---

## 21. Summary — All Deliverables

Per the original brief's "Final Deliverables" list:
1. **Trading specification document** — this file.
2. **Complete MQL5 source code** — `MainEA.mq5` + 13 modules under `Modules/`, organized per the requested architecture (Market Structure, Key Levels, Order Blocks, FVG, Liquidity, Dealing Ranges, CRT Patterns, Narrative, SMT, Session Manager, News Filter, Risk Manager, Trade Manager, Backtest Statistics, Logger).
3. **Installation instructions** — `02_Installation_Backtesting_Optimization_Guide.md` §1.
4. **Backtesting instructions** — same guide, §2–3.
5. **Optimization guide** — same guide, §4.
6. **List of assumptions made** — §9 (Phase 1) and every phase's "Assumptions added" subsection (§12, §15, §16, §18, §20 above) — 24 in total, each tied to the specific function or design choice it affects.
7. **Discretionary sections that remain not-fully-automatable** — §10, and revisited per-phase where new discretionary elements surfaced (e.g., "dynamic lot size" formula in §16, narrative conflict-resolution in §15).

This is a working baseline, not a finished trading system — every phase's assumptions section exists specifically so you can find and challenge the judgment calls that most affect your read of the strategy before trusting it with real capital.
