//+------------------------------------------------------------------+
//|                                                 CRTPatterns.mqh  |
//|  PHASE 3 — Candle Range Theory Pattern Engine                    |
//|                                                                    |
//|  Implements the core two-candle CRT model from the source PDF   |
//|  (Ch. "First Candle - The Ranging Candle" / "Second Candle -     |
//|  The Manipulation Candle"):                                      |
//|                                                                    |
//|    Candle 1 (Reference/Range candle): its high/low IS the range. |
//|    Candle 2 (Manipulation candle): sweeps beyond one side of      |
//|      the range (a "turtle soup") then either:                    |
//|        - closes back INSIDE the range -> HIGH ODDS reversal      |
//|          toward the opposite end of the range, or                |
//|        - closes OUTSIDE the range -> LOW ODDS, caution required. |
//|                                                                    |
//|  Entry Models (Ch. 27, spec §8):                                 |
//|    Turtle Soup  — most advanced, no confirmation candle needed,  |
//|                    trade the manipulation candle's close/reject. |
//|    Order Block   — conformational entry type-1: wait for an       |
//|                    Order Block to form in the trade direction     |
//|                    on the entry timeframe before entering.        |
//|    Fair Value Gap — conformational entry type-2: wait for an FVG  |
//|                    to form in the trade direction before entering.|
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"
#include "KeyLevels.mqh"

enum ENUM_CRT_ENTRY_MODEL
  {
   CRT_ENTRY_TURTLE_SOUP = 0,   // aggressive, no confirmation
   CRT_ENTRY_ORDER_BLOCK,        // conformational type-1
   CRT_ENTRY_FVG                 // conformational type-2
  };

enum ENUM_CRT_STATUS
  {
   CRT_STATUS_PENDING_CONFIRMATION = 0,  // waiting for OB/FVG confirmation (conformational models only)
   CRT_STATUS_READY,                      // actionable — Phase 5 Trade Execution Engine may act on this
   CRT_STATUS_TRIGGERED,                   // Phase 5 has taken the trade (set externally)
   CRT_STATUS_INVALIDATED,                 // price closed beyond stop loss before triggering
   CRT_STATUS_EXPIRED                      // confirmation window elapsed with no OB/FVG
  };

struct CRTSignal
  {
   datetime          refCandleTime;
   datetime          manipCandleTime;
   bool              bullish;
   double            rangeHigh;      // candle 1 high
   double            rangeLow;       // candle 1 low
   double            sweepExtreme;   // furthest wick point of the manipulation candle
   double            manipClose;
   bool              highOdds;        // candle 2 closed back inside the range
   ENUM_CRT_ENTRY_MODEL entryModel;
   ENUM_CRT_STATUS   status;
   double            entryPrice;
   double            stopLoss;
   double            takeProfit1;     // opposite end of the range (or Equilibrium, input-selectable)
   double            takeProfit2;     // extended draw on liquidity, refined via CKeyLevels if available
   int               barsWaited;      // bars elapsed on reference TF since manipulation candle, for expiry
  };

class CCRTPatternEngine
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_refTF;             // timeframe the 2-candle CRT pattern is read on
   ENUM_CRT_ENTRY_MODEL m_entryModel;
   double            m_minSweepPips;
   double            m_slBufferPips;
   bool              m_requireHighOdds;    // if true, low-odds (close-outside) patterns are not made READY
   int               m_maxConfirmationBars; // bars allowed for OB/FVG confirmation before expiry
   bool              m_targetOppositeExtreme; // true = TP1 at opposite range extreme, false = TP1 at Equilibrium

   CRTSignal         m_signals[]; // most recent first
   datetime          m_lastProcessedBar;

   void              PushSignal(const CRTSignal &s)
     {
      int n = ArraySize(m_signals);
      ArrayResize(m_signals, n + 1);
      for(int i = n; i > 0; i--) m_signals[i] = m_signals[i - 1];
      m_signals[0] = s;
      if(ArraySize(m_signals) > 150) ArrayResize(m_signals, 150);
     }

   double            Pip(void) { return SymbolInfoDouble(m_symbol, SYMBOL_POINT) * ((SymbolInfoInteger(m_symbol, SYMBOL_DIGITS) % 2 == 1) ? 10 : 1); }

public:
                     CCRTPatternEngine(void) { m_lastProcessedBar = 0; }

   void              Configure(string symbol, ENUM_TIMEFRAMES refTF,
                                ENUM_CRT_ENTRY_MODEL entryModel = CRT_ENTRY_TURTLE_SOUP,
                                double minSweepPips = 2.0,
                                double slBufferPips = 3.0,
                                bool requireHighOdds = true,
                                int maxConfirmationBars = 5,
                                bool targetOppositeExtreme = true)
     {
      m_symbol = symbol; m_refTF = refTF; m_entryModel = entryModel;
      m_minSweepPips = minSweepPips; m_slBufferPips = slBufferPips;
      m_requireHighOdds = requireHighOdds; m_maxConfirmationBars = maxConfirmationBars;
      m_targetOppositeExtreme = targetOppositeExtreme;
     }

   bool              Init(void)
     {
      ArrayResize(m_signals, 0);
      m_lastProcessedBar = 0;
      g_Logger.Info(StringFormat("CCRTPatternEngine initialised on %s %s, entry model=%d", m_symbol, EnumToString(m_refTF), (int)m_entryModel));
      return true;
     }

   //--- call once per new bar on m_refTF: detects new CRT patterns
   //--- entryKL (optional): a CKeyLevels engine on the ENTRY timeframe, used to refine TP2
   //--- and, for conformational models, to check confirmation immediately if it already exists.
   void              Update(CKeyLevels *entryKL = NULL)
     {
      datetime barTime = iTime(m_symbol, m_refTF, 0);
      if(barTime == m_lastProcessedBar) { AgeAndInvalidate(entryKL); return; }
      m_lastProcessedBar = barTime;

      double pip = Pip();
      if(pip <= 0) return;

      // shift 1 = manipulation candle (just closed), shift 2 = reference/range candle
      double refHigh  = iHigh(m_symbol, m_refTF, 2);
      double refLow   = iLow(m_symbol, m_refTF, 2);
      double manipHigh = iHigh(m_symbol, m_refTF, 1);
      double manipLow  = iLow(m_symbol, m_refTF, 1);
      double manipClose = iClose(m_symbol, m_refTF, 1);

      bool bullishSweep = (refLow - manipLow) >= (m_minSweepPips * pip) && manipClose > refLow;
      bool bearishSweep = (manipHigh - refHigh) >= (m_minSweepPips * pip) && manipClose < refHigh;

      if(!bullishSweep && !bearishSweep) { AgeAndInvalidate(entryKL); return; }
      if(bullishSweep && bearishSweep) { AgeAndInvalidate(entryKL); return; } // ambiguous outside candle, skip

      CRTSignal s;
      s.refCandleTime = iTime(m_symbol, m_refTF, 2);
      s.manipCandleTime = iTime(m_symbol, m_refTF, 1);
      s.rangeHigh = refHigh;
      s.rangeLow = refLow;
      s.manipClose = manipClose;
      s.barsWaited = 0;
      s.entryModel = m_entryModel;

      if(bullishSweep)
        {
         s.bullish = true;
         s.sweepExtreme = manipLow;
         s.highOdds = (manipClose <= refHigh); // closed back inside the range
         s.stopLoss = manipLow - m_slBufferPips * pip;
         s.takeProfit1 = m_targetOppositeExtreme ? refHigh : (refHigh + refLow) / 2.0;
        }
      else
        {
         s.bullish = false;
         s.sweepExtreme = manipHigh;
         s.highOdds = (manipClose >= refLow);
         s.stopLoss = manipHigh + m_slBufferPips * pip;
         s.takeProfit1 = m_targetOppositeExtreme ? refLow : (refHigh + refLow) / 2.0;
        }

      // TP2: extend one range-width beyond TP1 by default; refine to nearest
      // unswept liquidity pool beyond TP1 in the trade direction if a
      // KeyLevels engine was supplied.
      double rangeSize = refHigh - refLow;
      s.takeProfit2 = s.bullish ? (s.takeProfit1 + rangeSize) : (s.takeProfit1 - rangeSize);
      if(entryKL != NULL)
        {
         LiquidityPool pool;
         if(entryKL.Liquidity().GetNearestUnswept(s.takeProfit1, /*wantHighSide=*/s.bullish, pool))
           {
            bool poolBeyondTP1 = s.bullish ? (pool.price > s.takeProfit1) : (pool.price < s.takeProfit1);
            if(poolBeyondTP1) s.takeProfit2 = pool.price;
           }
        }

      if(!s.highOdds && m_requireHighOdds)
        {
         s.status = CRT_STATUS_INVALIDATED; // recorded for visibility, but not actionable
         g_Logger.Info(StringFormat("CRT pattern (LOW ODDS, filtered) %s @ %s", s.bullish ? "bullish" : "bearish",
                       TimeToString(s.manipCandleTime, TIME_DATE | TIME_MINUTES)));
         PushSignal(s);
         return;
        }

      if(m_entryModel == CRT_ENTRY_TURTLE_SOUP)
        {
         s.status = CRT_STATUS_READY;
         s.entryPrice = manipClose;
        }
      else
        {
         s.status = CRT_STATUS_PENDING_CONFIRMATION;
         s.entryPrice = 0.0; // resolved once confirmation forms
         if(entryKL != NULL)
            TryConfirm(s, entryKL); // maybe confirmation already exists this bar
        }

      g_Logger.Info(StringFormat("CRT pattern detected: %s %s odds, model=%d, status=%d, range[%.5f-%.5f], sweep=%.5f",
                    s.bullish ? "bullish" : "bearish", s.highOdds ? "HIGH" : "low",
                    (int)m_entryModel, (int)s.status, refLow, refHigh, s.sweepExtreme));
      PushSignal(s);
     }

   //--- attempt to resolve a PENDING_CONFIRMATION signal against the entry-TF key levels
   void              TryConfirm(CRTSignal &s, CKeyLevels *entryKL)
     {
      if(entryKL == NULL) return;

      if(m_entryModel == CRT_ENTRY_ORDER_BLOCK)
        {
         OrderBlockZone z;
         double refPrice = s.bullish ? s.rangeLow : s.rangeHigh;
         if(entryKL.OrderBlocks().GetNearestUnmitigated(refPrice, s.bullish, z))
           {
            // OB must have formed at/after the manipulation candle to count as confirmation of THIS signal
            if(z.time >= s.manipCandleTime)
              {
               s.entryPrice = s.bullish ? z.zoneHigh : z.zoneLow; // enter on retest of the near edge
               s.status = CRT_STATUS_READY;
              }
           }
        }
      else if(m_entryModel == CRT_ENTRY_FVG)
        {
         FVGZone g;
         double refPrice = s.bullish ? s.rangeLow : s.rangeHigh;
         if(entryKL.FVGs().GetNearestUnfilled(refPrice, s.bullish, g))
           {
            if(g.time >= s.manipCandleTime)
              {
               s.entryPrice = s.bullish ? g.gapTop : g.gapBottom;
               s.status = CRT_STATUS_READY;
              }
           }
        }
     }

   //--- age pending signals, expire or invalidate them; call every tick/bar
   void              AgeAndInvalidate(CKeyLevels *entryKL = NULL)
     {
      double price = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      for(int i = 0; i < ArraySize(m_signals); i++)
        {
         if(m_signals[i].status == CRT_STATUS_PENDING_CONFIRMATION)
           {
            if(entryKL != NULL) TryConfirm(m_signals[i], entryKL);

            if(m_signals[i].status == CRT_STATUS_PENDING_CONFIRMATION)
              {
               // invalidate if price has already closed beyond the stop loss
               bool blownThrough = m_signals[i].bullish ? (price < m_signals[i].stopLoss) : (price > m_signals[i].stopLoss);
               if(blownThrough) { m_signals[i].status = CRT_STATUS_INVALIDATED; continue; }

               datetime nowBar = iTime(m_symbol, m_refTF, 0);
               int barsSince = iBarShift(m_symbol, m_refTF, m_signals[i].manipCandleTime, false);
               if(barsSince > m_maxConfirmationBars) m_signals[i].status = CRT_STATUS_EXPIRED;
              }
           }
         else if(m_signals[i].status == CRT_STATUS_READY)
           {
            bool blownThrough = m_signals[i].bullish ? (price < m_signals[i].stopLoss) : (price > m_signals[i].stopLoss);
            if(blownThrough) m_signals[i].status = CRT_STATUS_INVALIDATED;
           }
        }
     }

   //--- most recent actionable signal (status == READY), if any
   bool              GetActiveSignal(CRTSignal &out) const
     {
      for(int i = 0; i < ArraySize(m_signals); i++)
        {
         if(m_signals[i].status == CRT_STATUS_READY) { out = m_signals[i]; return true; }
        }
      return false;
     }

   //--- mark the current active signal as triggered (Phase 5 will call this once it places the trade)
   void              MarkTriggered(void)
     {
      if(ArraySize(m_signals) > 0 && m_signals[0].status == CRT_STATUS_READY)
         m_signals[0].status = CRT_STATUS_TRIGGERED;
     }

   int               Count(void) const { return ArraySize(m_signals); }
   bool              GetSignal(int index, CRTSignal &out) const
     {
      if(index < 0 || index >= ArraySize(m_signals)) return false;
      out = m_signals[index];
      return true;
     }

   string            StatusToString(ENUM_CRT_STATUS s) const
     {
      switch(s)
        {
         case CRT_STATUS_PENDING_CONFIRMATION: return "Pending Confirmation";
         case CRT_STATUS_READY:                return "READY";
         case CRT_STATUS_TRIGGERED:            return "Triggered";
         case CRT_STATUS_INVALIDATED:          return "Invalidated";
         case CRT_STATUS_EXPIRED:              return "Expired";
         default:                              return "Unknown";
        }
     }
  };
