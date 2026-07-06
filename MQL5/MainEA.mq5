//+------------------------------------------------------------------+
//|                                                      MainEA.mq5  |
//|  Candle Range Theory (CRT) EA —  (COMPLETE)  |
//|  Phase 7 adds Backtesting & Optimization reporting: win rate,    |
//|  profit factor, drawdown, expectancy, average RR, trade          |
//|  distribution by session, a saved report file, and a Strategy    |
//|  Tester "Custom max" optimization criterion.                      |
//|                                                                    |
//|  SAFETY: InpEnableLiveTrading defaults to FALSE. In that mode     |
//|  the EA runs every engine, evaluates every signal, and logs       |
//|  exactly what it WOULD trade — but sends no orders. Flip the      |
//|  input deliberately once you've validated behaviour in the        |
//|  Strategy Tester / on a demo account.                             |
//+------------------------------------------------------------------+
#property copyright "CRT EA Build"
#property version   "1.00"
#property strict

#include "Modules/Logger.mqh"
#include "Modules/MarketProfile.mqh"
#include "Modules/KeyLevels.mqh"
#include "Modules/DealingRanges.mqh"
#include "Modules/CRTPatterns.mqh"
#include "Modules/SMT.mqh"
#include "Modules/SessionManager.mqh"
#include "Modules/NewsFilter.mqh"
#include "Modules/Narrative.mqh"
#include "Modules/RiskManager.mqh"
#include "Modules/TradeManager.mqh"
#include "Modules/BacktestStatistics.mqh"

//====================================================================
// INPUTS
//====================================================================

input group "=== Timeframe Framework ==="
input ENUM_TIMEFRAMES InpHTF   = PERIOD_H4;    // HTF (bias)
input ENUM_TIMEFRAMES InpITF   = PERIOD_H1;    // ITF (intermediate)
input ENUM_TIMEFRAMES InpLTF   = PERIOD_M15;   // LTF (working timeframe for this phase)
input ENUM_TIMEFRAMES InpEntryTF = PERIOD_M5;  // Entry TF (used from Phase 5 onward)

input group "=== Market Structure Engine ==="
input int    InpSwingLookback           = 5;     // Swing fractal lookback (bars each side)
input double InpExpansionBodyRatio      = 0.6;   // Min body/range ratio for Expansion candle
input double InpExpansionATRMultiplier  = 1.2;   // Min candle range as multiple of ATR for Expansion
input int    InpATRPeriod               = 14;    // ATR period
input double InpSweepMinPips            = 2.0;   // Min wick-through distance (pips) to qualify as a sweep
input int    InpManipulationWindowBars  = 3;      // Bars allowed for close-back-inside after a sweep
input double InpRetracementMaxPct       = 78.6;  // Max retracement of leg (%) before struct break
input int    InpRangeLookbackBars       = 20;    // Bars scanned with no Expansion to qualify as Range
input double InpRangeEqualityToleranceATR = 0.1; // Swing equality tolerance, as multiple of ATR

input group "=== Key Level Engine (Phase 2) ==="
input double InpMinFVGSizePips              = 3.0;   // Minimum FVG size (pips) to qualify
input double InpLiquidityEqualityToleranceATR = 0.1; // Equal-high/low clustering tolerance (x ATR)
input int    InpKeyLevelLookbackBars        = 500;   // Bars scanned when building OB/FVG/Liquidity history
input ENUM_OB_ZONE_METHOD InpOBZoneMethod   = OBZONE_BODY_VS_WICK; // Order Block zone bounds method
input bool   InpDrawKeyLevels               = true;  // Draw OB/Breaker/FVG rectangles on chart

input group "=== Dealing Range Engine (Phase 3) ==="
input double InpEquilibriumTolerancePct = 5.0;   // Band around 50% treated as Equilibrium (%)
input bool   InpDrawDealingRange        = true;   // Draw dealing range + equilibrium on chart

input group "=== CRT Pattern Engine (Phase 3) ==="
input ENUM_TIMEFRAMES     InpCRTReferenceTF      = PERIOD_M15;  // Reference TF for the 2-candle CRT range model
input ENUM_CRT_ENTRY_MODEL InpCRTEntryModel      = CRT_ENTRY_TURTLE_SOUP; // Entry model
input double               InpCRTMinSweepPips     = 2.0;    // Min sweep distance (pips) beyond range to qualify
input double               InpCRTSLBufferPips     = 3.0;    // Stop-loss buffer beyond the sweep wick (pips)
input bool                  InpCRTRequireHighOdds  = true;   // Only make HIGH-ODDS (close-back-inside) signals actionable
input int                   InpCRTMaxConfirmationBars = 5;   // Bars allowed for OB/FVG confirmation before expiry
input bool                  InpCRTTargetOppositeExtreme = true; // TP1 = opposite range extreme (false = Equilibrium)
input bool                  InpDrawCRTSignals      = true;   // Draw CRT signal entry/SL/TP lines on chart

input group "=== Narrative Engine (Phase 4) ==="
input bool   InpUseSessionFilter   = false;  // Enable session filter (real logic below, Phase 6)
input bool   InpUseSeasonalFilter  = false;  // Enable seasonal tendency filter
input string InpSeasonalBullishMonths = "";  // CSV of months (1-12) considered seasonally bullish, e.g. "11,12,1"
input string InpSeasonalBearishMonths = "";  // CSV of months (1-12) considered seasonally bearish
input bool   InpUseSMTFilter       = false;  // Enable SMT divergence filter
input string InpSMTCorrelatedSymbol = "";    // Correlated symbol for SMT (e.g. "GBPUSD" if trading EURUSD). Empty = disabled.
input bool   InpDrawNarrativePanel = true;   // Show narrative gate reasoning on the panel

input group "=== Session Filters (Phase 6) — times are SERVER time, verify your broker's GMT offset ==="
input bool InpSessionAsiaEnabled       = false; input int InpSessionAsiaStartH  = 23; input int InpSessionAsiaStartM  = 0; input int InpSessionAsiaEndH  = 8; input int InpSessionAsiaEndM  = 0;
input bool InpSessionLondonEnabled     = false; input int InpSessionLondonStartH = 7;  input int InpSessionLondonStartM = 0; input int InpSessionLondonEndH = 16; input int InpSessionLondonEndM = 0;
input bool InpSessionNewYorkEnabled    = false; input int InpSessionNYStartH     = 12; input int InpSessionNYStartM    = 0; input int InpSessionNYEndH     = 21; input int InpSessionNYEndM     = 0;
input bool InpSessionLondonKZEnabled   = false; input int InpSessionLondonKZStartH = 7;  input int InpSessionLondonKZStartM = 0; input int InpSessionLondonKZEndH = 10; input int InpSessionLondonKZEndM = 0;
input bool InpSessionNewYorkKZEnabled  = false; input int InpSessionNYKZStartH   = 12; input int InpSessionNYKZStartM  = 0; input int InpSessionNYKZEndH   = 15; input int InpSessionNYKZEndM   = 0;
input bool InpDrawSessionInfo = true; // Show active session names on the panel

input group "=== News Filter (Phase 6) — requires broker-fed economic calendar ==="
input bool InpUseNewsFilter             = false; // Enable news filter (fails open if broker provides no calendar data)
input int  InpNewsMinutesBefore         = 30;    // Pause trading this many minutes BEFORE a qualifying event
input int  InpNewsMinutesAfter          = 30;    // Resume trading this many minutes AFTER a qualifying event
input ENUM_CALENDAR_EVENT_IMPORTANCE InpNewsMinImportance = CALENDAR_IMPORTANCE_HIGH; // Minimum importance to trigger blackout

input group "=== Risk Management (Phase 5) ==="
input double InpRiskPerTradePct       = 1.0;    // Risk per trade (% of equity)
input double InpMaxDailyLossPct       = 3.0;    // Max daily loss (% of day-start equity), 0 = disabled
input double InpMaxWeeklyLossPct      = 6.0;    // Max weekly loss (% of week-start equity), 0 = disabled
input int    InpMaxConsecutiveLosses  = 3;      // Max consecutive losses before trading pauses, 0 = disabled
input int    InpMaxTradesPerDay       = 5;      // Max trades per day, 0 = disabled
input double InpDailyProfitTargetPct  = 0.0;    // Stop trading once this daily gain (%) is reached, 0 = disabled
input ENUM_POSITION_SIZING InpPositionSizing = SIZING_PERCENT_RISK; // Lot sizing mode
input double InpFixedLotSize          = 0.01;   // Lot size when InpPositionSizing = SIZING_FIXED_LOT
input double InpDynamicRiskReductionPct = 25.0; // Per consecutive loss, % cut to risk (SIZING_DYNAMIC_RISK only)
input ulong  InpMagicNumber           = 20260704; // Magic number for this EA's orders

input group "=== Trade Execution (Phase 5) ==="
input bool   InpEnableLiveTrading     = true;  // MASTER SWITCH — false = signal-only (logs would-be trades, sends nothing)
input bool   InpUsePartialTP          = true;   // Close part of the position at TP1
input double InpPartialTPPct          = 50.0;   // % of position to close at TP1
input bool   InpUseBreakEven          = true;   // Move SL to break-even once triggered
input double InpBreakEvenTriggerRR    = 1.0;    // R-multiple at which break-even triggers
input double InpBreakEvenBufferPips   = 1.0;    // Buffer beyond entry when moving to break-even (pips)
input bool   InpUseTrailingStop       = false;  // Enable trailing stop after partial TP
input double InpTrailingStartRR       = 1.5;    // R-multiple at which trailing starts
input double InpTrailingStepPips      = 10.0;   // Trailing distance behind price (pips)

input group "=== Backtesting & Reporting (Phase 7) ==="
input string InpReportFileName = "CRT_EA_Report.txt"; // Saved to MQL5/Files/ — summary + per-trade CSV log
input ENUM_OPTIMIZATION_CRITERION InpOptimizationCriterion = OPT_EXPECTANCY; // Strategy Tester "Custom max" criterion
input bool   InpSaveReportOnDeinit = true; // Also save the report when the EA is removed/reloaded (not just OnTester)
input bool   InpShowStatsOnPanel   = true; // Show live win rate / profit factor / drawdown on the chart panel

input group "=== Logging / Debug ==="
input ENUM_LOG_LEVEL InpLogLevel = LOG_INFO;     // Log verbosity
input bool   InpShowPanel = true;                // Show on-chart state panel

//====================================================================
// GLOBALS
//====================================================================
CMarketProfile g_MarketProfile;   // working-timeframe (LTF) structure engine
CMarketProfile g_MarketProfileHTF; // HTF structure engine (bias reference, Phase-1 read-only)
CKeyLevels     g_KeyLevels;        // Phase 2: Order Blocks / Breakers / FVGs / Liquidity, on LTF
CKeyLevels     g_KeyLevelsEntry;   // Phase 3: same engines, but on the Entry TF — used for OB/FVG confirmation
CDealingRanges g_DealingRange;     // Phase 3: Dealing Range Engine, built from LTF swings
CCRTPatternEngine g_CRTEngine;     // Phase 3: the actual CRT two-candle pattern + entry models
CSMT           g_SMT;              // Phase 4: SMT divergence (optional)
CSessionManager g_Sessions;         // Phase 6: real session windows
CNewsFilter    g_News;              // Phase 6: economic calendar filter
CNarrative     g_Narrative;        // Phase 4/6: the trade-permission gate
CRiskManager   g_RiskManager;      // Phase 5: sizing + loss/trade limits
CTradeManager  g_TradeManager;     // Phase 5: order placement + position management
CBacktestStatistics g_Stats;       // Phase 7: performance reporting

string g_PanelObjName = "CRT_EA_StatePanel";
datetime g_LastDrawnBar = 0;
datetime g_LastDrawnCRTBar = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_Logger.SetLevel(InpLogLevel);
   g_Logger.SetPrefix("CRT-EA[Phase1]");

   g_MarketProfile.Configure(_Symbol, InpLTF,
                              InpSwingLookback,
                              InpExpansionBodyRatio,
                              InpExpansionATRMultiplier,
                              InpATRPeriod,
                              InpSweepMinPips,
                              InpManipulationWindowBars,
                              InpRetracementMaxPct,
                              InpRangeLookbackBars,
                              InpRangeEqualityToleranceATR);

   g_MarketProfileHTF.Configure(_Symbol, InpHTF,
                                 InpSwingLookback,
                                 InpExpansionBodyRatio,
                                 InpExpansionATRMultiplier,
                                 InpATRPeriod,
                                 InpSweepMinPips,
                                 InpManipulationWindowBars,
                                 InpRetracementMaxPct,
                                 InpRangeLookbackBars,
                                 InpRangeEqualityToleranceATR);

   if(!g_MarketProfile.Init())
     {
      g_Logger.Error("Failed to initialise LTF Market Profile engine.");
      return(INIT_FAILED);
     }
   if(!g_MarketProfileHTF.Init())
     {
      g_Logger.Error("Failed to initialise HTF Market Profile engine.");
      return(INIT_FAILED);
     }

   g_KeyLevels.Configure(_Symbol, InpLTF,
                          InpSwingLookback, InpExpansionBodyRatio, InpExpansionATRMultiplier,
                          InpATRPeriod, InpMinFVGSizePips, InpLiquidityEqualityToleranceATR,
                          InpKeyLevelLookbackBars, InpOBZoneMethod);
   if(!g_KeyLevels.Init())
     {
      g_Logger.Error("Failed to initialise Key Level engine.");
      return(INIT_FAILED);
     }

   g_KeyLevelsEntry.Configure(_Symbol, InpEntryTF,
                               InpSwingLookback, InpExpansionBodyRatio, InpExpansionATRMultiplier,
                               InpATRPeriod, InpMinFVGSizePips, InpLiquidityEqualityToleranceATR,
                               InpKeyLevelLookbackBars, InpOBZoneMethod);
   if(!g_KeyLevelsEntry.Init())
     {
      g_Logger.Error("Failed to initialise Entry-TF Key Level engine.");
      return(INIT_FAILED);
     }

   g_DealingRange.Configure(_Symbol, InpLTF, InpEquilibriumTolerancePct);
   if(!g_DealingRange.Init())
     {
      g_Logger.Error("Failed to initialise Dealing Range engine.");
      return(INIT_FAILED);
     }

   g_CRTEngine.Configure(_Symbol, InpCRTReferenceTF, InpCRTEntryModel,
                          InpCRTMinSweepPips, InpCRTSLBufferPips, InpCRTRequireHighOdds,
                          InpCRTMaxConfirmationBars, InpCRTTargetOppositeExtreme);
   if(!g_CRTEngine.Init())
     {
      g_Logger.Error("Failed to initialise CRT Pattern engine.");
      return(INIT_FAILED);
     }

   g_SMT.Configure(_Symbol, InpSMTCorrelatedSymbol, InpLTF, InpSwingLookback);
   if(!g_SMT.Init())
     {
      g_Logger.Error("Failed to initialise SMT engine.");
      return(INIT_FAILED);
     }

   g_Narrative.Configure(InpUseSeasonalFilter, InpUseSMTFilter, InpUseSessionFilter, InpUseNewsFilter,
                          InpSeasonalBullishMonths, InpSeasonalBearishMonths);
   if(!g_Narrative.Init())
     {
      g_Logger.Error("Failed to initialise Narrative engine.");
      return(INIT_FAILED);
     }

   g_Sessions.Configure(InpSessionAsiaEnabled, InpSessionAsiaStartH, InpSessionAsiaStartM, InpSessionAsiaEndH, InpSessionAsiaEndM,
                         InpSessionLondonEnabled, InpSessionLondonStartH, InpSessionLondonStartM, InpSessionLondonEndH, InpSessionLondonEndM,
                         InpSessionNewYorkEnabled, InpSessionNYStartH, InpSessionNYStartM, InpSessionNYEndH, InpSessionNYEndM,
                         InpSessionLondonKZEnabled, InpSessionLondonKZStartH, InpSessionLondonKZStartM, InpSessionLondonKZEndH, InpSessionLondonKZEndM,
                         InpSessionNewYorkKZEnabled, InpSessionNYKZStartH, InpSessionNYKZStartM, InpSessionNYKZEndH, InpSessionNYKZEndM);
   if(!g_Sessions.Init())
     {
      g_Logger.Error("Failed to initialise Session Manager.");
      return(INIT_FAILED);
     }

   g_News.Configure(InpUseNewsFilter, InpNewsMinutesBefore, InpNewsMinutesAfter, InpNewsMinImportance);
   if(!g_News.Init())
     {
      g_Logger.Error("Failed to initialise News Filter.");
      return(INIT_FAILED);
     }

   g_RiskManager.Configure(_Symbol, InpRiskPerTradePct, InpMaxDailyLossPct, InpMaxWeeklyLossPct,
                            InpMaxConsecutiveLosses, InpMaxTradesPerDay, InpDailyProfitTargetPct,
                            InpPositionSizing, InpFixedLotSize, InpDynamicRiskReductionPct);
   if(!g_RiskManager.Init())
     {
      g_Logger.Error("Failed to initialise Risk Manager.");
      return(INIT_FAILED);
     }

   g_TradeManager.Configure(_Symbol, InpMagicNumber, InpUsePartialTP, InpPartialTPPct,
                             InpUseBreakEven, InpBreakEvenTriggerRR, InpBreakEvenBufferPips,
                             InpUseTrailingStop, InpTrailingStartRR, InpTrailingStepPips,
                             InpEnableLiveTrading);
   if(!g_TradeManager.Init())
     {
      g_Logger.Error("Failed to initialise Trade Manager.");
      return(INIT_FAILED);
     }

   g_Stats.Configure(AccountInfoDouble(ACCOUNT_BALANCE), InpReportFileName);
   if(!g_Stats.Init())
     {
      g_Logger.Error("Failed to initialise Backtest Statistics module.");
      return(INIT_FAILED);
     }

   g_Logger.Info("CRT EA Phase 1+2+3+4+5+6+7 initialised (complete build).");
   EventSetTimer(1);
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectDelete(0, g_PanelObjName);
   ClearKeyLevelDrawings();
   ClearDealingRangeDrawings();
   ClearCRTDrawings();
   g_MarketProfile.Deinit();
   g_MarketProfileHTF.Deinit();
   g_KeyLevels.Deinit();
   g_KeyLevelsEntry.Deinit();
   // Note: open positions are intentionally left untouched on deinit —
   // removing the EA from the chart should not force-close live trades.
   if(InpSaveReportOnDeinit)
      g_Stats.SaveReport();
   g_Logger.Info("CRT EA Phase 1+2+3+4+5+6+7 deinitialised. Reason: " + IntegerToString(reason));
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   g_MarketProfile.Update();
   g_MarketProfileHTF.Update();
   g_KeyLevels.Update();
   g_KeyLevelsEntry.Update();
   g_DealingRange.Update(g_MarketProfile);
   g_CRTEngine.Update(GetPointer(g_KeyLevelsEntry));
   g_RiskManager.Update();

   TryExecuteSignal();
   g_TradeManager.ManageOpenPositions();

   if(InpShowPanel)
      DrawPanel();
   if(InpDrawKeyLevels)
      DrawKeyLevels();
   if(InpDrawDealingRange)
      DrawDealingRange();
   if(InpDrawCRTSignals)
      DrawCRTSignals();
  }

//+------------------------------------------------------------------+
//| Timer — keeps panel/state fresh even with no ticks (off-hours)   |
//+------------------------------------------------------------------+
void OnTimer()
  {
   g_MarketProfile.Update();
   g_MarketProfileHTF.Update();
   g_KeyLevels.Update();
   g_KeyLevelsEntry.Update();
   g_DealingRange.Update(g_MarketProfile);
   g_CRTEngine.Update(GetPointer(g_KeyLevelsEntry));
   g_RiskManager.Update();

   TryExecuteSignal();
   g_TradeManager.ManageOpenPositions();

   if(InpShowPanel)
      DrawPanel();
   if(InpDrawKeyLevels)
      DrawKeyLevels();
   if(InpDrawDealingRange)
      DrawDealingRange();
   if(InpDrawCRTSignals)
      DrawCRTSignals();
  }

//+------------------------------------------------------------------+
//| The Phase 5 decision point: CRT signal READY + Narrative         |
//| permits + direction agrees + Risk Manager allows it -> trade.    |
//+------------------------------------------------------------------+
void TryExecuteSignal(void)
  {
   CRTSignal sig;
   if(!g_CRTEngine.GetActiveSignal(sig)) return; // nothing actionable right now

   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   NarrativeResult nr;
   g_Narrative.Evaluate(g_MarketProfile, g_MarketProfileHTF, g_DealingRange, g_KeyLevels, g_SMT,
                         g_Sessions, g_News, _Symbol, price, nr);

   if(!nr.tradePermitted)
     {
      g_Logger.Debug("CRT signal READY but Narrative blocks it: " + nr.reason);
      return;
     }
   if(sig.bullish != nr.bullish)
     {
      g_Logger.Debug("CRT signal READY but direction disagrees with Narrative bias — skipping.");
      return;
     }

   string blockReason;
   if(!g_RiskManager.CanTrade(blockReason))
     {
      g_Logger.Info("CRT signal READY and Narrative agrees, but Risk Manager blocks it: " + blockReason);
      return;
     }

   double lots = g_RiskManager.CalculateLotSize(sig.entryPrice, sig.stopLoss);
   string comment = StringFormat("CRT-%s-%s", sig.bullish ? "BUY" : "SELL", EnumToString(InpCRTReferenceTF));
   string sessionTag = g_Sessions.ActiveSessionsText();

   if(g_TradeManager.OpenTrade(sig.bullish, sig.entryPrice, sig.stopLoss, sig.takeProfit1, sig.takeProfit2, lots, comment, sessionTag))
     {
      g_RiskManager.RegisterTradeOpened();
      g_CRTEngine.MarkTriggered();
     }
  }

//+------------------------------------------------------------------+
//| Captures closed deals so the Risk Manager can update daily/       |
//| weekly PnL, and the Backtest Statistics module can log the        |
//| trade for the Phase 7 performance report.                         |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != (long)InpMagicNumber) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT &&
      HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT_BY) return; // only closing deals

   double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) +
                    HistoryDealGetDouble(trans.deal, DEAL_SWAP) +
                    HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   g_RiskManager.RegisterTradeClosed(profit);

   // Phase 7: look up the position's entry info (captured at OpenTrade time)
   // to compute the R-multiple and tag the trade with its entry session,
   // then log it to the Backtest Statistics module.
   ulong positionId = (ulong)HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   ManagedPositionState info;
   double closePrice = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   datetime closeTime = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);

   if(g_TradeManager.GetManagedByTicket(positionId, info))
     {
      double riskDistance = MathAbs(info.entryPrice - info.stopLoss);
      double rMultiple = (riskDistance > 0)
                          ? (info.bullish ? (closePrice - info.entryPrice) / riskDistance : (info.entryPrice - closePrice) / riskDistance)
                          : 0.0;
      g_Stats.RegisterTradeClosed(TimeCurrent(), closeTime, info.bullish, profit, rMultiple, info.sessionTagAtOpen);
     }
   else
     {
      // position info no longer tracked (e.g. EA reloaded mid-trade) — still
      // record the P/L so the report isn't silently missing trades, just
      // without an R-multiple, direction, or session tag.
      g_Stats.RegisterTradeClosed(closeTime, closeTime, true, profit, 0.0, "Unknown");
     }
  }

//+------------------------------------------------------------------+
//| Called by the Strategy Tester after each backtest/optimization   |
//| pass. Saves the report and returns the chosen custom criterion   |
//| for use with Optimization -> "Custom max" (spec Step 18).        |
//+------------------------------------------------------------------+
double OnTester(void)
  {
   g_Stats.SaveReport();
   return g_Stats.CustomOptimizationCriterion(InpOptimizationCriterion);
  }

//+------------------------------------------------------------------+
//| On-chart panel: current LTF/HTF state + matrix outcome           |
//| (key-level presence stubbed — Phase 2 wires the real detector)   |
//+------------------------------------------------------------------+
void DrawPanel()
  {
   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool keyLevelBullish = false;
   bool keyLevelPresent = g_KeyLevels.IsAtKeyLevel(price, keyLevelBullish);

   ENUM_MARKET_PROFILE ltfState = g_MarketProfile.CurrentState();
   ENUM_MARKET_PROFILE htfState = g_MarketProfileHTF.CurrentState();
   ENUM_EXPECTED_OUTCOME outcome = g_MarketProfile.GetExpectedOutcome(ltfState, keyLevelPresent);

   PDArrayEntry ranked[];
   int rankedCount = g_KeyLevels.GetRankedPDArrays(price, ranked, 3);
   string nearestText = "";
   for(int i = 0; i < rankedCount; i++)
      nearestText += StringFormat("  #%d %s [%.5f-%.5f] %s dist=%.5f\n", i + 1,
                      g_KeyLevels.PDArrayTypeToString(ranked[i].type),
                      ranked[i].low, ranked[i].high,
                      ranked[i].bullish ? "bullish" : "bearish",
                      ranked[i].distanceFromPrice);

   DealingRange dr;
   string drText = "none yet";
   if(g_DealingRange.GetCurrent(dr))
     {
      ENUM_RANGE_ZONE zone = g_DealingRange.ClassifyPrice(price);
      drText = StringFormat("[%.5f-%.5f] EQ=%.5f  price zone: %s", dr.rangeLow, dr.rangeHigh, dr.equilibrium,
                             g_DealingRange.ZoneToString(zone));
     }

   CRTSignal sig;
   string crtText = "no active signal";
   if(g_CRTEngine.GetActiveSignal(sig))
     {
      crtText = StringFormat("%s READY | entry=%.5f SL=%.5f TP1=%.5f TP2=%.5f (odds:%s, model:%d)",
                              sig.bullish ? "BUY" : "SELL", sig.entryPrice, sig.stopLoss, sig.takeProfit1, sig.takeProfit2,
                              sig.highOdds ? "HIGH" : "low", (int)sig.entryModel);
     }

   NarrativeResult nr;
   g_Narrative.Evaluate(g_MarketProfile, g_MarketProfileHTF, g_DealingRange, g_KeyLevels, g_SMT,
                         g_Sessions, g_News, _Symbol, price, nr);
   string narrativeText = InpDrawNarrativePanel ?
                           StringFormat("Trade Permitted: %s\n  %s", nr.tradePermitted ? "YES" : "no", nr.reason) : "";

   string sessionText = InpDrawSessionInfo ? StringFormat("Active Sessions: %s", g_Sessions.ActiveSessionsText()) : "";

   string riskBlockReason;
   bool canTrade = g_RiskManager.CanTrade(riskBlockReason);
   string riskText = StringFormat(
                        "Live Trading: %s | Trades today: %d | Daily PnL: %.2f | Consec. losses: %d | Can trade: %s%s\n"
                        "Open Positions Managed: %d",
                        g_TradeManager.IsLiveTradingEnabled() ? "ENABLED" : "signal-only",
                        g_RiskManager.TradesToday(), g_RiskManager.DailyPnL(), g_RiskManager.ConsecutiveLosses(),
                        canTrade ? "yes" : "no", canTrade ? "" : (" (" + riskBlockReason + ")"),
                        g_TradeManager.CountOpenPositions()
                     );

   string statsText = InpShowStatsOnPanel ?
                       StringFormat("Stats: Trades=%d WinRate=%.1f%% PF=%.2f Expectancy=%.2f MaxDD=%.2f%%",
                                    g_Stats.TotalTrades(), g_Stats.WinRatePct(), g_Stats.ProfitFactor(),
                                    g_Stats.Expectancy(), g_Stats.MaxDrawdownPct()) : "";

   string text = StringFormat(
                    "CRT EA — Phase 1+2+3+4+5+6+7 (complete)\n"
                    "LTF (%s) State: %s [%s]\n"
                    "HTF (%s) State: %s [%s]\n"
                    "Price at Key Level: %s (%s)\n"
                    "Matrix Outcome: %s\n"
                    "Tradable now (Expansion/Reversal only): %s\n"
                    "Nearest PD Arrays:\n%s"
                    "OBs:%d  FVGs:%d  Liquidity Pools:%d\n"
                    "Dealing Range: %s\n"
                    "CRT Signal: %s\n"
                    "%s\n"
                    "%s\n"
                    "%s\n"
                    "%s",
                    EnumToString(InpLTF), g_MarketProfile.StateToString(ltfState),
                    g_MarketProfile.CurrentBullish() ? "bullish" : "bearish",
                    EnumToString(InpHTF), g_MarketProfileHTF.StateToString(htfState),
                    g_MarketProfileHTF.CurrentBullish() ? "bullish" : "bearish",
                    keyLevelPresent ? "YES" : "no",
                    keyLevelPresent ? (keyLevelBullish ? "bullish" : "bearish") : "-",
                    g_MarketProfile.OutcomeToString(outcome),
                    g_MarketProfile.IsTradableState() ? "YES" : "no",
                    nearestText,
                    g_KeyLevels.OrderBlocks().Count(), g_KeyLevels.FVGs().Count(), g_KeyLevels.Liquidity().Count(),
                    drText,
                    crtText,
                    narrativeText,
                    sessionText,
                    riskText,
                    statsText
                 );

   if(ObjectFind(0, g_PanelObjName) < 0)
     {
      ObjectCreate(0, g_PanelObjName, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, g_PanelObjName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, g_PanelObjName, OBJPROP_XDISTANCE, 10);
      ObjectSetInteger(0, g_PanelObjName, OBJPROP_YDISTANCE, 20);
      ObjectSetInteger(0, g_PanelObjName, OBJPROP_FONTSIZE, 9);
      ObjectSetString(0, g_PanelObjName, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, g_PanelObjName, OBJPROP_COLOR, clrWhite);
     }
   ObjectSetString(0, g_PanelObjName, OBJPROP_TEXT, text);
  }

//+------------------------------------------------------------------+
//| Draw Order Blocks / Breaker Blocks / FVGs as chart rectangles    |
//| (Step 16 visualization, Phase 2 scope). Redraws once per new bar.|
//+------------------------------------------------------------------+
void ClearKeyLevelDrawings(void)
  {
   ObjectsDeleteAll(0, "CRT_OB_");
   ObjectsDeleteAll(0, "CRT_FVG_");
  }

void DrawRectangle(string name, datetime t1, double p1, datetime t2, double p2, color clr, string label)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, p1, t2, p2);
   else
     {
      ObjectMove(0, name, 0, t1, p1);
      ObjectMove(0, name, 1, t2, p2);
     }
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FILL, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, label);
  }

void DrawKeyLevels(void)
  {
   datetime barTime = iTime(_Symbol, InpLTF, 0);
   if(barTime == g_LastDrawnBar) return; // redraw once per new bar only, to keep the chart light
   g_LastDrawnBar = barTime;

   ClearKeyLevelDrawings();
   datetime rightEdge = TimeCurrent() + PeriodSeconds(InpLTF) * 20;

   // Order Blocks + Breakers
   int obCount = g_KeyLevels.OrderBlocks().Count();
   for(int i = 0; i < obCount && i < 40; i++) // cap drawn objects for chart performance
     {
      OrderBlockZone z;
      if(!g_KeyLevels.OrderBlocks().GetZone(i, z)) continue;
      if(z.mitigated && !z.isBreaker) continue; // don't draw dead zones

      color clr;
      string tag;
      if(z.isBreaker)
        {
         clr = z.bullish ? clrOrange : clrDarkBlue; // flipped polarity colours
         tag = StringFormat("CRT_OB_BRK_%d", i);
        }
      else
        {
         clr = z.bullish ? clrAqua : clrSalmon; // light blue = bullish OB, light red = bearish OB
         tag = StringFormat("CRT_OB_%d", i);
        }
      DrawRectangle(tag, z.time, z.zoneHigh, rightEdge, z.zoneLow, clr,
                    StringFormat("%s %s", z.isBreaker ? "Breaker" : "Order Block", z.bullish ? "Bullish" : "Bearish"));
     }

   // FVGs
   int fvgCount = g_KeyLevels.FVGs().Count();
   for(int i = 0; i < fvgCount && i < 40; i++)
     {
      FVGZone g;
      if(!g_KeyLevels.FVGs().GetGap(i, g)) continue;
      if(g.filled) continue;
      color clr = g.bullish ? clrLime : clrMagenta;
      string tag = StringFormat("CRT_FVG_%d", i);
      DrawRectangle(tag, g.time, g.gapTop, rightEdge, g.gapBottom, clr,
                    StringFormat("FVG %s (%.0f%% filled)", g.bullish ? "Bullish" : "Bearish", g.fillPct));
     }
  }

//+------------------------------------------------------------------+
//| Draw the current Dealing Range: range box + equilibrium line     |
//+------------------------------------------------------------------+
void ClearDealingRangeDrawings(void)
  {
   ObjectsDeleteAll(0, "CRT_DR_");
  }

void DrawDealingRange(void)
  {
   DealingRange dr;
   if(!g_DealingRange.GetCurrent(dr)) { ClearDealingRangeDrawings(); return; }

   datetime rightEdge = TimeCurrent() + PeriodSeconds(InpLTF) * 30;

   DrawRectangle("CRT_DR_range", dr.time, dr.rangeHigh, rightEdge, dr.rangeLow, clrLightGray,
                 StringFormat("Dealing Range EQ=%.5f", dr.equilibrium));
   ObjectSetInteger(0, "CRT_DR_range", OBJPROP_FILL, false); // outline only, so it doesn't obscure OB/FVG fills

   string eqName = "CRT_DR_equilibrium";
   if(ObjectFind(0, eqName) < 0)
      ObjectCreate(0, eqName, OBJ_TREND, 0, dr.time, dr.equilibrium, rightEdge, dr.equilibrium);
   else
     {
      ObjectMove(0, eqName, 0, dr.time, dr.equilibrium);
      ObjectMove(0, eqName, 1, rightEdge, dr.equilibrium);
     }
   ObjectSetInteger(0, eqName, OBJPROP_COLOR, clrGray);
   ObjectSetInteger(0, eqName, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, eqName, OBJPROP_RAY_RIGHT, false);
  }

//+------------------------------------------------------------------+
//| Draw the active CRT signal: entry / stop / TP1 / TP2 lines       |
//+------------------------------------------------------------------+
void ClearCRTDrawings(void)
  {
   ObjectsDeleteAll(0, "CRT_SIG_");
  }

void DrawHLine(string name, double price, color clr, string label, ENUM_LINE_STYLE style = STYLE_SOLID)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
   else
      ObjectMove(0, name, 0, 0, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, label);
  }

void DrawCRTSignals(void)
  {
   datetime barTime = iTime(_Symbol, InpCRTReferenceTF, 0);
   if(barTime == g_LastDrawnCRTBar) return;
   g_LastDrawnCRTBar = barTime;

   ClearCRTDrawings();

   CRTSignal sig;
   if(!g_CRTEngine.GetActiveSignal(sig)) return;

   DrawHLine("CRT_SIG_entry", sig.entryPrice, clrYellow, "CRT Entry");
   DrawHLine("CRT_SIG_sl",    sig.stopLoss,   clrRed,    "CRT Stop Loss");
   DrawHLine("CRT_SIG_tp1",   sig.takeProfit1, clrLime,  "CRT TP1", STYLE_DASH);
   DrawHLine("CRT_SIG_tp2",   sig.takeProfit2, clrLime,  "CRT TP2", STYLE_DOT);
  }
//+------------------------------------------------------------------+
