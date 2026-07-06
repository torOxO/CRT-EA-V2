//+------------------------------------------------------------------+
//|                                                          SMT.mqh |
//|  PHASE 4 support module — SMT Divergence                         |
//|                                                                    |
//|  Per spec §10 (discretionary notes): the PDF discusses degrees   |
//|  of divergence "conviction," which is inherently comparative and |
//|  subjective. This module implements the deterministic core only: |
//|  a binary divergence flag between the primary symbol and a       |
//|  correlated symbol, checked at the most recent swing points.     |
//|  Custom symbol pairs are supported via input (spec Step 12).     |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

class CSMT
  {
private:
   string            m_symbolA;   // primary (the symbol the EA trades)
   string            m_symbolB;   // correlated symbol
   ENUM_TIMEFRAMES   m_tf;
   int               m_swingLookback;
   bool              m_configured;

   bool              GetLastTwoSwingHighs(string sym, double &h1, double &h2)
     {
      int bars = iBars(sym, m_tf);
      int found = 0;
      for(int i = m_swingLookback; i < bars - m_swingLookback && found < 2; i++)
        {
         double high = iHigh(sym, m_tf, i);
         bool isSwingHigh = true;
         for(int j = 1; j <= m_swingLookback; j++)
           {
            if(iHigh(sym, m_tf, i - j) >= high || iHigh(sym, m_tf, i + j) >= high) { isSwingHigh = false; break; }
           }
         if(isSwingHigh)
           {
            if(found == 0) h1 = high; else h2 = high;
            found++;
           }
        }
      return (found >= 2);
     }

   bool              GetLastTwoSwingLows(string sym, double &l1, double &l2)
     {
      int bars = iBars(sym, m_tf);
      int found = 0;
      for(int i = m_swingLookback; i < bars - m_swingLookback && found < 2; i++)
        {
         double low = iLow(sym, m_tf, i);
         bool isSwingLow = true;
         for(int j = 1; j <= m_swingLookback; j++)
           {
            if(iLow(sym, m_tf, i - j) <= low || iLow(sym, m_tf, i + j) <= low) { isSwingLow = false; break; }
           }
         if(isSwingLow)
           {
            if(found == 0) l1 = low; else l2 = low;
            found++;
           }
        }
      return (found >= 2);
     }

public:
                     CSMT(void) { m_configured = false; }

   //--- pass an empty correlatedSymbol to disable SMT checking entirely
   void              Configure(string primarySymbol, string correlatedSymbol, ENUM_TIMEFRAMES tf, int swingLookback = 5)
     {
      m_symbolA = primarySymbol;
      m_symbolB = correlatedSymbol;
      m_tf = tf;
      m_swingLookback = swingLookback;
      m_configured = (StringLen(correlatedSymbol) > 0);
     }

   bool              Init(void)
     {
      if(!m_configured) { g_Logger.Info("CSMT: no correlated symbol configured, SMT filter disabled."); return true; }
      if(!SymbolSelect(m_symbolB, true))
        {
         g_Logger.Error("CSMT::Init — could not select correlated symbol " + m_symbolB + ". SMT filter disabled.");
         m_configured = false;
         return true; // non-fatal — EA proceeds with SMT filter effectively off
        }
      g_Logger.Info(StringFormat("CSMT initialised: %s vs %s on %s", m_symbolA, m_symbolB, EnumToString(m_tf)));
      return true;
     }

   bool              IsEnabled(void) const { return m_configured; }

   //--- bullish SMT divergence: primary makes a LOWER low while correlated does NOT (fails to confirm)
   bool              HasBullishDivergence(void)
     {
      if(!m_configured) return false;
      double aL1, aL2, bL1, bL2;
      if(!GetLastTwoSwingLows(m_symbolA, aL1, aL2)) return false;
      if(!GetLastTwoSwingLows(m_symbolB, bL1, bL2)) return false;
      bool aMadeLowerLow = aL1 < aL2;
      bool bFailedToMakeLowerLow = bL1 >= bL2;
      return (aMadeLowerLow && bFailedToMakeLowerLow);
     }

   //--- bearish SMT divergence: primary makes a HIGHER high while correlated does NOT
   bool              HasBearishDivergence(void)
     {
      if(!m_configured) return false;
      double aH1, aH2, bH1, bH2;
      if(!GetLastTwoSwingHighs(m_symbolA, aH1, aH2)) return false;
      if(!GetLastTwoSwingHighs(m_symbolB, bH1, bH2)) return false;
      bool aMadeHigherHigh = aH1 > aH2;
      bool bFailedToMakeHigherHigh = bH1 <= bH2;
      return (aMadeHigherHigh && bFailedToMakeHigherHigh);
     }

   //--- convenience: does a divergence exist supporting the given trade direction?
   bool              ConfirmsDirection(bool wantBullish)
     {
      if(!m_configured) return true; // filter disabled -> don't block the trade
      return wantBullish ? HasBullishDivergence() : HasBearishDivergence();
     }
  };
