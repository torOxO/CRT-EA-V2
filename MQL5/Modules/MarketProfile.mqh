//+------------------------------------------------------------------+
//|                                                MarketProfile.mqh |
//|  PHASE 1 — Market Structure Engine                               |
//|  Implements: swing detection, Expansion / Manipulation /         |
//|  Retracement / Reversal / Range classification, and the          |
//|  Market Profile + Key Level outcome matrix from                  |
//|  01_CRT_EA_Specification.md section 2-3.                         |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

//--- Market Profile states (spec §3)
enum ENUM_MARKET_PROFILE
  {
   PROFILE_RANGE = 0,
   PROFILE_EXPANSION,
   PROFILE_RETRACEMENT,
   PROFILE_REVERSAL,
   PROFILE_MANIPULATION,
   PROFILE_UNDEFINED
  };

//--- Expected-outcome matrix result (spec §2)
enum ENUM_EXPECTED_OUTCOME
  {
   OUTCOME_RETRACEMENT_OR_RANGE = 0,
   OUTCOME_REVERSAL,
   OUTCOME_MANIPULATION,
   OUTCOME_EXPANSION,
   OUTCOME_RANGE,
   OUTCOME_RETRACEMENT,
   OUTCOME_UNDEFINED
  };

//--- Swing point record
struct SwingPoint
  {
   datetime time;
   double   price;
   bool     isHigh;   // true = swing high, false = swing low
   int      barIndex;
  };

//--- A single classified structure event, kept for history/debugging
struct ProfileEvent
  {
   datetime          time;
   ENUM_MARKET_PROFILE state;
   bool              bullish;     // direction of the event, if directional
   double            refPrice;
  };

//+------------------------------------------------------------------+
//| CMarketProfile - Market Structure Engine                         |
//+------------------------------------------------------------------+
class CMarketProfile
  {
private:
   //--- inputs (mirrored from EA inputs, set via Configure())
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   int               m_swingLookback;
   double            m_expansionBodyRatio;
   double            m_expansionATRMultiplier;
   int               m_atrPeriod;
   double            m_sweepMinPips;
   int               m_manipulationWindowBars;
   double            m_retracementMaxPct;
   int               m_rangeLookbackBars;
   double            m_rangeEqualityToleranceATR;

   int               m_atrHandle;

   //--- state
   SwingPoint        m_swings[];       // most recent first
   ProfileEvent      m_events[];       // most recent first
   ENUM_MARKET_PROFILE m_currentState;
   bool              m_currentBullish;
   datetime          m_lastBarTime;

   //--- helpers
   double            Pip(void) { return SymbolInfoDouble(m_symbol, SYMBOL_POINT) * ((SymbolInfoInteger(m_symbol, SYMBOL_DIGITS) % 2 == 1) ? 10 : 1); }
   double            ATRValue(int shift)
     {
      double buf[];
      if(m_atrHandle == INVALID_HANDLE) return 0.0;
      if(CopyBuffer(m_atrHandle, 0, shift, 1, buf) != 1) return 0.0;
      return buf[0];
     }

   void              DetectSwings(int barsToScan);
   bool              IsExpansionCandle(int shift, bool &bullishOut);
   bool              IsManipulationEvent(int shift, bool &bullishReversalDirection);
   bool              IsRetracement(int shift);
   bool              IsRangeCondition(int shift);
   void              PushEvent(ENUM_MARKET_PROFILE state, bool bullish, double refPrice);

public:
                     CMarketProfile(void);
                    ~CMarketProfile(void);

   //--- setup
   void              Configure(string symbol, ENUM_TIMEFRAMES tf,
                                int swingLookback = 5,
                                double expansionBodyRatio = 0.6,
                                double expansionATRMultiplier = 1.2,
                                int atrPeriod = 14,
                                double sweepMinPips = 2.0,
                                int manipulationWindowBars = 3,
                                double retracementMaxPct = 78.6,
                                int rangeLookbackBars = 20,
                                double rangeEqualityToleranceATR = 0.1);
   bool              Init(void);
   void              Deinit(void);

   //--- main update, call once per new bar close on m_tf
   void              Update(void);

   //--- accessors
   ENUM_MARKET_PROFILE CurrentState(void) const { return m_currentState; }
   bool              CurrentBullish(void) const { return m_currentBullish; }
   string            StateToString(ENUM_MARKET_PROFILE s) const;

   bool              GetLastSwingHigh(SwingPoint &out);
   bool              GetLastSwingLow(SwingPoint &out);
   int               SwingCount(void) const { return ArraySize(m_swings); }
   bool              GetSwing(int index, SwingPoint &out) const; // 0 = most recent

   //--- Phase 3 support: expose classified-event history for the Dealing Range Engine
   int               EventCount(void) const { return ArraySize(m_events); }
   bool              GetEvent(int index, ProfileEvent &out) const
     {
      if(index < 0 || index >= ArraySize(m_events)) return false;
      out = m_events[index];
      return true;
     }
   //--- has a qualifying Expansion/Reversal event occurred at or after `sinceTime`?
   bool              HasExpansionSince(datetime sinceTime) const
     {
      for(int i = 0; i < ArraySize(m_events); i++)
        {
         if(m_events[i].time < sinceTime) break; // events are most-recent-first
         if(m_events[i].state == PROFILE_EXPANSION || m_events[i].state == PROFILE_REVERSAL)
            return true;
        }
      return false;
     }

   //--- the Market Profile + Key Level matrix (spec §2)
   ENUM_EXPECTED_OUTCOME GetExpectedOutcome(ENUM_MARKET_PROFILE lastProfile, bool keyLevelPresent) const;
   string            OutcomeToString(ENUM_EXPECTED_OUTCOME o) const;

   //--- trade-eligibility filter per spec §3 ("only trade Expansion/Reversal")
   bool              IsTradableState(void) const
     {
      return (m_currentState == PROFILE_EXPANSION || m_currentState == PROFILE_REVERSAL);
     }
  };

//+------------------------------------------------------------------+
CMarketProfile::CMarketProfile(void)
  {
   m_symbol = _Symbol;
   m_tf = PERIOD_CURRENT;
   m_atrHandle = INVALID_HANDLE;
   m_currentState = PROFILE_UNDEFINED;
   m_currentBullish = false;
   m_lastBarTime = 0;
  }

CMarketProfile::~CMarketProfile(void)
  {
   Deinit();
  }

void CMarketProfile::Configure(string symbol, ENUM_TIMEFRAMES tf,
                                int swingLookback,
                                double expansionBodyRatio,
                                double expansionATRMultiplier,
                                int atrPeriod,
                                double sweepMinPips,
                                int manipulationWindowBars,
                                double retracementMaxPct,
                                int rangeLookbackBars,
                                double rangeEqualityToleranceATR)
  {
   m_symbol                    = symbol;
   m_tf                        = tf;
   m_swingLookback             = swingLookback;
   m_expansionBodyRatio        = expansionBodyRatio;
   m_expansionATRMultiplier    = expansionATRMultiplier;
   m_atrPeriod                 = atrPeriod;
   m_sweepMinPips              = sweepMinPips;
   m_manipulationWindowBars    = manipulationWindowBars;
   m_retracementMaxPct         = retracementMaxPct;
   m_rangeLookbackBars         = rangeLookbackBars;
   m_rangeEqualityToleranceATR = rangeEqualityToleranceATR;
  }

bool CMarketProfile::Init(void)
  {
   m_atrHandle = iATR(m_symbol, m_tf, m_atrPeriod);
   if(m_atrHandle == INVALID_HANDLE)
     {
      g_Logger.Error(StringFormat("CMarketProfile::Init failed to create ATR handle for %s %s", m_symbol, EnumToString(m_tf)));
      return false;
     }
   ArrayResize(m_swings, 0);
   ArrayResize(m_events, 0);
   DetectSwings(500); // seed history
   g_Logger.Info(StringFormat("CMarketProfile initialised on %s %s (swings found: %d)", m_symbol, EnumToString(m_tf), ArraySize(m_swings)));
   return true;
  }

void CMarketProfile::Deinit(void)
  {
   if(m_atrHandle != INVALID_HANDLE)
     {
      IndicatorRelease(m_atrHandle);
      m_atrHandle = INVALID_HANDLE;
     }
  }

//+------------------------------------------------------------------+
//| Fractal-style swing detection over the last barsToScan bars      |
//+------------------------------------------------------------------+
void CMarketProfile::DetectSwings(int barsToScan)
  {
   ArrayResize(m_swings, 0);
   int total = MathMin(barsToScan, iBars(m_symbol, m_tf) - m_swingLookback * 2 - 1);
   if(total <= 0) return;

   for(int i = m_swingLookback; i < total; i++)
     {
      double high = iHigh(m_symbol, m_tf, i);
      double low  = iLow(m_symbol, m_tf, i);
      bool isSwingHigh = true, isSwingLow = true;

      for(int j = 1; j <= m_swingLookback; j++)
        {
         if(iHigh(m_symbol, m_tf, i - j) >= high || iHigh(m_symbol, m_tf, i + j) >= high) isSwingHigh = false;
         if(iLow(m_symbol, m_tf, i - j)  <= low  || iLow(m_symbol, m_tf, i + j)  <= low)  isSwingLow  = false;
         if(!isSwingHigh && !isSwingLow) break;
        }

      if(isSwingHigh)
        {
         int n = ArraySize(m_swings);
         ArrayResize(m_swings, n + 1);
         m_swings[n].time = iTime(m_symbol, m_tf, i);
         m_swings[n].price = high;
         m_swings[n].isHigh = true;
         m_swings[n].barIndex = i;
        }
      if(isSwingLow)
        {
         int n = ArraySize(m_swings);
         ArrayResize(m_swings, n + 1);
         m_swings[n].time = iTime(m_symbol, m_tf, i);
         m_swings[n].price = low;
         m_swings[n].isHigh = false;
         m_swings[n].barIndex = i;
        }
     }
   // Sort most-recent-first (ascending barIndex means older->i is farther; bar 0 = current)
   // m_swings currently ordered oldest->newest already since i increases; reverse for "most recent first"
   int n = ArraySize(m_swings);
   for(int a = 0, b = n - 1; a < b; a++, b--)
     {
      SwingPoint tmp = m_swings[a];
      m_swings[a] = m_swings[b];
      m_swings[b] = tmp;
     }
  }

//+------------------------------------------------------------------+
//| Expansion candle test (spec §3)                                  |
//+------------------------------------------------------------------+
bool CMarketProfile::IsExpansionCandle(int shift, bool &bullishOut)
  {
   double open  = iOpen(m_symbol, m_tf, shift);
   double close = iClose(m_symbol, m_tf, shift);
   double high  = iHigh(m_symbol, m_tf, shift);
   double low   = iLow(m_symbol, m_tf, shift);
   double range = high - low;
   if(range <= 0) return false;

   double body = MathAbs(close - open);
   double atr  = ATRValue(shift);
   if(atr <= 0) return false;

   if((body / range) < m_expansionBodyRatio) return false;
   if(range < (m_expansionATRMultiplier * atr)) return false;

   SwingPoint lastHigh, lastLow;
   bool haveHigh = GetLastSwingHigh(lastHigh);
   bool haveLow  = GetLastSwingLow(lastLow);

   if(close > open && haveHigh && close > lastHigh.price)
     { bullishOut = true;  return true; }
   if(close < open && haveLow && close < lastLow.price)
     { bullishOut = false; return true; }

   return false;
  }

//+------------------------------------------------------------------+
//| Manipulation test: wick beyond swing, close back inside within   |
//| m_manipulationWindowBars, without an intervening Expansion.      |
//+------------------------------------------------------------------+
bool CMarketProfile::IsManipulationEvent(int shift, bool &bullishReversalDirection)
  {
   SwingPoint lastHigh, lastLow;
   bool haveHigh = GetLastSwingHigh(lastHigh);
   bool haveLow  = GetLastSwingLow(lastLow);
   double pip = Pip();
   if(pip <= 0) return false;

   double high = iHigh(m_symbol, m_tf, shift);
   double low  = iLow(m_symbol, m_tf, shift);
   double close = iClose(m_symbol, m_tf, shift);

   // Sweep above a swing high, close back below it -> bearish reversal setup
   if(haveHigh && (high - lastHigh.price) >= (m_sweepMinPips * pip) && close < lastHigh.price)
     {
      for(int k = 1; k <= m_manipulationWindowBars; k++)
        {
         if(shift + k >= iBars(m_symbol, m_tf)) break;
         if(iClose(m_symbol, m_tf, shift + k) < lastHigh.price)
           { bullishReversalDirection = false; return true; }
        }
     }

   // Sweep below a swing low, close back above it -> bullish reversal setup
   if(haveLow && (lastLow.price - low) >= (m_sweepMinPips * pip) && close > lastLow.price)
     {
      for(int k = 1; k <= m_manipulationWindowBars; k++)
        {
         if(shift + k >= iBars(m_symbol, m_tf)) break;
         if(iClose(m_symbol, m_tf, shift + k) > lastLow.price)
           { bullishReversalDirection = true; return true; }
        }
     }

   return false;
  }

//+------------------------------------------------------------------+
//| Retracement test: inside an existing expansion leg, within       |
//| m_retracementMaxPct of the leg, no new swing break.               |
//+------------------------------------------------------------------+
bool CMarketProfile::IsRetracement(int shift)
  {
   if(ArraySize(m_events) == 0) return false;

   // Find the most recent Expansion event
   int expIdx = -1;
   for(int i = 0; i < ArraySize(m_events); i++)
     {
      if(m_events[i].state == PROFILE_EXPANSION) { expIdx = i; break; }
     }
   if(expIdx < 0) return false;

   SwingPoint lastHigh, lastLow;
   bool haveHigh = GetLastSwingHigh(lastHigh);
   bool haveLow  = GetLastSwingLow(lastLow);
   if(!haveHigh || !haveLow) return false;

   double legHigh = MathMax(lastHigh.price, m_events[expIdx].refPrice);
   double legLow  = MathMin(lastLow.price, m_events[expIdx].refPrice);
   double legRange = legHigh - legLow;
   if(legRange <= 0) return false;

   double close = iClose(m_symbol, m_tf, shift);
   double retracePct = m_events[expIdx].bullish
                        ? ((legHigh - close) / legRange) * 100.0
                        : ((close - legLow) / legRange) * 100.0;

   bool brokeStructure = m_events[expIdx].bullish ? (close < legLow) : (close > legHigh);

   return (!brokeStructure && retracePct > 0 && retracePct <= m_retracementMaxPct);
  }

//+------------------------------------------------------------------+
//| Range test: no Expansion within lookback, swings roughly equal   |
//+------------------------------------------------------------------+
bool CMarketProfile::IsRangeCondition(int shift)
  {
   for(int i = shift; i < shift + m_rangeLookbackBars && i < iBars(m_symbol, m_tf); i++)
     {
      bool bullishDummy;
      if(IsExpansionCandle(i, bullishDummy)) return false;
     }

   if(ArraySize(m_swings) < 4) return false;
   double atr = ATRValue(shift);
   if(atr <= 0) return false;
   double tolerance = m_rangeEqualityToleranceATR * atr;

   // Compare last two highs and last two lows for near-equality
   double h1 = 0, h2 = 0, l1 = 0, l2 = 0;
   int hCount = 0, lCount = 0;
   for(int i = 0; i < ArraySize(m_swings) && (hCount < 2 || lCount < 2); i++)
     {
      if(m_swings[i].isHigh && hCount < 2) { if(hCount == 0) h1 = m_swings[i].price; else h2 = m_swings[i].price; hCount++; }
      if(!m_swings[i].isHigh && lCount < 2) { if(lCount == 0) l1 = m_swings[i].price; else l2 = m_swings[i].price; lCount++; }
     }
   if(hCount < 2 || lCount < 2) return false;

   return (MathAbs(h1 - h2) <= tolerance && MathAbs(l1 - l2) <= tolerance);
  }

void CMarketProfile::PushEvent(ENUM_MARKET_PROFILE state, bool bullish, double refPrice)
  {
   int n = ArraySize(m_events);
   ArrayResize(m_events, n + 1);
   // shift everything down (insert at front)
   for(int i = n; i > 0; i--) m_events[i] = m_events[i - 1];
   m_events[0].time = TimeCurrent();
   m_events[0].state = state;
   m_events[0].bullish = bullish;
   m_events[0].refPrice = refPrice;
   if(ArraySize(m_events) > 200) ArrayResize(m_events, 200); // cap history
  }

//+------------------------------------------------------------------+
//| Main update — call once per confirmed new bar                    |
//+------------------------------------------------------------------+
void CMarketProfile::Update(void)
  {
   datetime barTime = iTime(m_symbol, m_tf, 0);
   if(barTime == m_lastBarTime) return; // no new bar yet
   m_lastBarTime = barTime;

   DetectSwings(500);

   int shift = 1; // evaluate the last CLOSED candle
   bool bullish = false;

   // Priority order matters: Manipulation is checked first because it can
   // set up a Reversal on this same evaluation window; Expansion after a
   // recent Manipulation (still within window, no intervening opposite
   // expansion) is classified as Reversal per spec §3.
   bool manipBullish;
   bool isManip = IsManipulationEvent(shift, manipBullish);

   bool isExpansion = IsExpansionCandle(shift, bullish);

   ENUM_MARKET_PROFILE newState = PROFILE_UNDEFINED;
   bool newBullish = bullish;

   if(isExpansion)
     {
      // Was the most recent event (within window) a Manipulation in the
      // opposite direction? If so this Expansion is a Reversal.
      bool recentOppositeManip = false;
      if(ArraySize(m_events) > 0 &&
         m_events[0].state == PROFILE_MANIPULATION &&
         m_events[0].bullish == bullish)
        {
         recentOppositeManip = true;
        }

      newState = recentOppositeManip ? PROFILE_REVERSAL : PROFILE_EXPANSION;
      newBullish = bullish;
      PushEvent(newState, newBullish, iClose(m_symbol, m_tf, shift));
     }
   else if(isManip)
     {
      newState = PROFILE_MANIPULATION;
      newBullish = manipBullish;
      PushEvent(newState, newBullish, iClose(m_symbol, m_tf, shift));
     }
   else if(IsRetracement(shift))
     {
      newState = PROFILE_RETRACEMENT;
      newBullish = (ArraySize(m_events) > 0) ? m_events[0].bullish : false;
      PushEvent(newState, newBullish, iClose(m_symbol, m_tf, shift));
     }
   else if(IsRangeCondition(shift))
     {
      newState = PROFILE_RANGE;
      newBullish = false;
      PushEvent(newState, newBullish, iClose(m_symbol, m_tf, shift));
     }
   else
     {
      // No clean classification this bar — retain previous state
      g_Logger.Debug("CMarketProfile::Update — no clean state classification this bar, retaining previous state.");
      return;
     }

   m_currentState = newState;
   m_currentBullish = newBullish;
   g_Logger.Info(StringFormat("MarketProfile state -> %s (%s) @ %s",
                 StateToString(newState), newBullish ? "bullish" : "bearish",
                 TimeToString(barTime, TIME_DATE | TIME_MINUTES)));
  }

string CMarketProfile::StateToString(ENUM_MARKET_PROFILE s) const
  {
   switch(s)
     {
      case PROFILE_RANGE:         return "Range";
      case PROFILE_EXPANSION:     return "Expansion";
      case PROFILE_RETRACEMENT:   return "Retracement";
      case PROFILE_REVERSAL:      return "Reversal";
      case PROFILE_MANIPULATION:  return "Manipulation";
      default:                    return "Undefined";
     }
  }

bool CMarketProfile::GetLastSwingHigh(SwingPoint &out)
  {
   for(int i = 0; i < ArraySize(m_swings); i++)
      if(m_swings[i].isHigh) { out = m_swings[i]; return true; }
   return false;
  }

bool CMarketProfile::GetLastSwingLow(SwingPoint &out)
  {
   for(int i = 0; i < ArraySize(m_swings); i++)
      if(!m_swings[i].isHigh) { out = m_swings[i]; return true; }
   return false;
  }

bool CMarketProfile::GetSwing(int index, SwingPoint &out) const
  {
   if(index < 0 || index >= ArraySize(m_swings)) return false;
   out = m_swings[index];
   return true;
  }

//+------------------------------------------------------------------+
//| The Market Profile + Key Level outcome matrix (spec §2)          |
//+------------------------------------------------------------------+
ENUM_EXPECTED_OUTCOME CMarketProfile::GetExpectedOutcome(ENUM_MARKET_PROFILE lastProfile, bool keyLevelPresent) const
  {
   switch(lastProfile)
     {
      case PROFILE_EXPANSION:
         return keyLevelPresent ? OUTCOME_REVERSAL : OUTCOME_RETRACEMENT_OR_RANGE;
      case PROFILE_RANGE:
         return keyLevelPresent ? OUTCOME_EXPANSION : OUTCOME_MANIPULATION;
      case PROFILE_REVERSAL:
         return keyLevelPresent ? OUTCOME_RANGE : OUTCOME_RETRACEMENT;
      case PROFILE_RETRACEMENT:
         return keyLevelPresent ? OUTCOME_EXPANSION : OUTCOME_UNDEFINED; // spec only defines the "Yes" branch
      case PROFILE_MANIPULATION:
         return OUTCOME_EXPANSION; // "Any" per spec matrix
      default:
         return OUTCOME_UNDEFINED;
     }
  }

string CMarketProfile::OutcomeToString(ENUM_EXPECTED_OUTCOME o) const
  {
   switch(o)
     {
      case OUTCOME_RETRACEMENT_OR_RANGE: return "Retracement/Range";
      case OUTCOME_REVERSAL:             return "Reversal";
      case OUTCOME_MANIPULATION:         return "Manipulation";
      case OUTCOME_EXPANSION:            return "Expansion";
      case OUTCOME_RANGE:                return "Range";
      case OUTCOME_RETRACEMENT:          return "Retracement";
      default:                           return "Undefined";
     }
  }
