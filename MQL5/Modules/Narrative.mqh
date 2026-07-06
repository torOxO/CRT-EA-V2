//+------------------------------------------------------------------+
//|                                                    Narrative.mqh |
//|  PHASE 4 (+ Phase 6 upgrade) — Narrative Engine + Order Flow      |
//|                                                                    |
//|  Combines (spec §7): HTF Bias, Dealing Range position, Market    |
//|  Profile state, Key Level presence, Draw-on-Liquidity direction  |
//|  agreement, Session filter, News filter, (optional) Seasonal      |
//|  tendency, (optional) SMT Divergence — into one trade gate.       |
//|                                                                    |
//|  Order Flow table (spec §6 / build-brief Step 6), disambiguated: |
//|    Bullish Draw (HTF bias bullish):                              |
//|      Discount + Expansion -> REVERSAL   (tradeable, bullish)     |
//|      Premium  + Expansion -> RETRACEMENT (pause, not tradeable)  |
//|    Bearish Draw (HTF bias bearish):                              |
//|      Premium  + Expansion -> REVERSAL   (tradeable, bearish)     |
//|      Discount + Expansion -> RETRACEMENT (pause, not tradeable)  |
//|                                                                    |
//|  Rationale documented in spec §15 assumption — Premium/Discount  |
//|  are read relative to which zone matches the HTF draw direction, |
//|  not as a standalone bullish/bearish candle-colour signal.       |
//|                                                                    |
//|  PHASE 6 UPDATE: the session stub is now backed by a real          |
//|  CSessionManager, and a CNewsFilter gate has been added.           |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"
#include "MarketProfile.mqh"
#include "DealingRanges.mqh"
#include "KeyLevels.mqh"
#include "SMT.mqh"
#include "SessionManager.mqh"
#include "NewsFilter.mqh"

enum ENUM_HTF_BIAS
  {
   BIAS_BULLISH = 0,
   BIAS_BEARISH,
   BIAS_NEUTRAL   // HTF is not currently in a tradable (Expansion/Reversal) state -> no bias
  };

enum ENUM_ORDER_FLOW_OUTCOME
  {
   FLOW_REVERSAL = 0,
   FLOW_RETRACEMENT,
   FLOW_UNDEFINED
  };

struct NarrativeResult
  {
   bool              tradePermitted;
   bool              bullish;
   ENUM_HTF_BIAS     htfBias;
   ENUM_RANGE_ZONE   ltfZone;
   ENUM_MARKET_PROFILE ltfState;
   bool              keyLevelPresent;
   ENUM_ORDER_FLOW_OUTCOME orderFlow;
   bool              orderFlowAgrees;
   bool              sessionOk;
   bool              newsOk;
   bool              seasonalOk;
   bool              smtOk;
   string            reason;   // human-readable explanation, for logging/panel
  };

class CNarrative
  {
private:
   bool              m_useSeasonalFilter;
   bool              m_useSMTFilter;
   bool              m_useSessionFilter;
   bool              m_useNewsFilter;
   int               m_seasonalBullishMonths[]; // 1-12, parsed from input CSV
   int               m_seasonalBearishMonths[];

   void              ParseMonthList(string csv, int &out[])
     {
      ArrayResize(out, 0);
      string parts[];
      int n = StringSplit(csv, ',', parts);
      for(int i = 0; i < n; i++)
        {
         string s = parts[i];
         StringTrimLeft(s); StringTrimRight(s);
         if(StringLen(s) == 0) continue;
         int m = (int)StringToInteger(s);
         if(m >= 1 && m <= 12)
           {
            int sz = ArraySize(out);
            ArrayResize(out, sz + 1);
            out[sz] = m;
           }
        }
     }

   bool              MonthInList(int month, const int &list[]) const
     {
      for(int i = 0; i < ArraySize(list); i++) if(list[i] == month) return true;
      return false;
     }

public:
   void              Configure(bool useSeasonalFilter, bool useSMTFilter, bool useSessionFilter, bool useNewsFilter,
                                string seasonalBullishMonthsCSV = "", string seasonalBearishMonthsCSV = "")
     {
      m_useSeasonalFilter = useSeasonalFilter;
      m_useSMTFilter = useSMTFilter;
      m_useSessionFilter = useSessionFilter;
      m_useNewsFilter = useNewsFilter;
      ParseMonthList(seasonalBullishMonthsCSV, m_seasonalBullishMonths);
      ParseMonthList(seasonalBearishMonthsCSV, m_seasonalBearishMonths);
     }

   bool              Init(void)
     {
      g_Logger.Info(StringFormat("CNarrative initialised (seasonal=%s, smt=%s, session=%s, news=%s)",
                    m_useSeasonalFilter ? "on" : "off", m_useSMTFilter ? "on" : "off",
                    m_useSessionFilter ? "on" : "off", m_useNewsFilter ? "on" : "off"));
      return true;
     }

   //--- the Order Flow table (spec §6), as a standalone lookup for diagnostics/panel use
   ENUM_ORDER_FLOW_OUTCOME GetOrderFlowExpectation(ENUM_HTF_BIAS bias, ENUM_RANGE_ZONE zone, bool isExpansionOrReversal) const
     {
      if(!isExpansionOrReversal || bias == BIAS_NEUTRAL) return FLOW_UNDEFINED;

      if(bias == BIAS_BULLISH)
        {
         if(zone == ZONE_DISCOUNT) return FLOW_REVERSAL;
         if(zone == ZONE_PREMIUM)  return FLOW_RETRACEMENT;
        }
      else if(bias == BIAS_BEARISH)
        {
         if(zone == ZONE_PREMIUM)  return FLOW_REVERSAL;
         if(zone == ZONE_DISCOUNT) return FLOW_RETRACEMENT;
        }
      return FLOW_UNDEFINED; // Equilibrium / Outside-Range zones don't resolve a clean order-flow read
     }

   //--- Session filter — Phase 6: delegates to the real CSessionManager.
   bool              IsSessionOk(CSessionManager &sessions) const
     {
      if(!m_useSessionFilter) return true;
      return sessions.IsSessionOk();
     }

   //--- News filter — Phase 6.
   bool              IsNewsOk(CNewsFilter &news, string symbol, string &blockReasonOut) const
     {
      if(!m_useNewsFilter) return true;
      string reason;
      bool blackout = news.IsNewsBlackout(symbol, reason);
      blockReasonOut = reason;
      return !blackout;
     }

   bool              IsSeasonalOk(bool wantBullish) const
     {
      if(!m_useSeasonalFilter) return true;
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      if(wantBullish) return MonthInList(dt.mon, m_seasonalBullishMonths) || (ArraySize(m_seasonalBullishMonths) == 0);
      else            return MonthInList(dt.mon, m_seasonalBearishMonths) || (ArraySize(m_seasonalBearishMonths) == 0);
     }

   //--- main gate — call once per LTF bar (or per tick; it's a pure function of current state)
   void              Evaluate(CMarketProfile &ltfMP, CMarketProfile &htfMP, CDealingRanges &dr,
                               CKeyLevels &kl, CSMT &smt, CSessionManager &sessions, CNewsFilter &news,
                               string symbol, double price, NarrativeResult &out)
     {
      // 1. HTF Bias
      if(htfMP.IsTradableState())
         out.htfBias = htfMP.CurrentBullish() ? BIAS_BULLISH : BIAS_BEARISH;
      else
         out.htfBias = BIAS_NEUTRAL;

      // 2. Dealing Range position
      out.ltfZone = dr.ClassifyPrice(price);

      // 3. Market Profile state (LTF)
      out.ltfState = ltfMP.CurrentState();
      bool ltfIsExpansionOrReversal = ltfMP.IsTradableState();

      // 4. Key Level presence
      bool klBullish;
      out.keyLevelPresent = kl.IsAtKeyLevel(price, klBullish);

      // 5. Draw on Liquidity / Order Flow agreement
      out.orderFlow = GetOrderFlowExpectation(out.htfBias, out.ltfZone, ltfIsExpansionOrReversal);
      bool wantBullish = (out.htfBias == BIAS_BULLISH);
      out.orderFlowAgrees = (out.orderFlow == FLOW_REVERSAL) &&
                             (out.ltfState == PROFILE_REVERSAL) &&
                             (ltfMP.CurrentBullish() == wantBullish);

      // 6/7/8/9. Session / News / Seasonal / SMT
      string newsBlockReason = "";
      out.sessionOk  = IsSessionOk(sessions);
      out.newsOk     = IsNewsOk(news, symbol, newsBlockReason);
      out.seasonalOk = IsSeasonalOk(wantBullish);
      out.smtOk      = (!m_useSMTFilter) || smt.ConfirmsDirection(wantBullish);

      // Final AND gate
      out.tradePermitted = (out.htfBias != BIAS_NEUTRAL) &&
                            out.orderFlowAgrees &&
                            out.keyLevelPresent &&
                            out.sessionOk &&
                            out.newsOk &&
                            out.seasonalOk &&
                            out.smtOk;
      out.bullish = wantBullish;

      // Build a human-readable reason string — invaluable for debugging why a
      // seemingly-good setup didn't fire.
      if(out.tradePermitted)
        {
         out.reason = StringFormat("ALL CONDITIONS ALIGNED — %s narrative confirmed.", wantBullish ? "Bullish" : "Bearish");
        }
      else
        {
         string missing = "";
         if(out.htfBias == BIAS_NEUTRAL) missing += "HTF bias neutral; ";
         if(!out.orderFlowAgrees) missing += StringFormat("order flow not aligned (zone=%s, state=%s); ",
                                              dr.ZoneToString(out.ltfZone), ltfMP.StateToString(out.ltfState));
         if(!out.keyLevelPresent) missing += "no key level at price; ";
         if(!out.sessionOk) missing += "outside session; ";
         if(!out.newsOk) missing += StringFormat("news blackout (%s); ", newsBlockReason);
         if(!out.seasonalOk) missing += "seasonal filter blocked; ";
         if(!out.smtOk) missing += "no SMT confirmation; ";
         out.reason = "BLOCKED — " + missing;
        }
     }
  };
