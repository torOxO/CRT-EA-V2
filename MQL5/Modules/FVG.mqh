//+------------------------------------------------------------------+
//|                                                          FVG.mqh |
//|  PHASE 2 — Key Level Engine: Fair Value Gaps                     |
//|                                                                    |
//|  Definition (spec §4): 3-candle imbalance — gap between candle   |
//|  1's high/low and candle 3's low/high, with MinFVGSizePips as    |
//|  the minimum qualifying size.                                    |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

struct FVGZone
  {
   datetime time;       // time of the middle (impulse) candle
   int      barIndex;   // shift of the middle candle
   double   gapTop;
   double   gapBottom;
   bool     bullish;
   bool     filled;      // fully filled
   double   fillPct;      // 0..100, how much of the gap has been traded back into
  };

class CFairValueGaps
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   double            m_minSizePips;
   int               m_lookbackBars;

   FVGZone           m_gaps[]; // most recent first

   double            Pip(void) { return SymbolInfoDouble(m_symbol, SYMBOL_POINT) * ((SymbolInfoInteger(m_symbol, SYMBOL_DIGITS) % 2 == 1) ? 10 : 1); }

   void              PushGap(const FVGZone &g)
     {
      int n = ArraySize(m_gaps);
      ArrayResize(m_gaps, n + 1);
      for(int i = n; i > 0; i--) m_gaps[i] = m_gaps[i - 1];
      m_gaps[0] = g;
      if(ArraySize(m_gaps) > 300) ArrayResize(m_gaps, 300);
     }

public:
   void              Configure(string symbol, ENUM_TIMEFRAMES tf, double minSizePips = 3.0, int lookbackBars = 500)
     {
      m_symbol = symbol; m_tf = tf; m_minSizePips = minSizePips; m_lookbackBars = lookbackBars;
     }

   bool              Init(void)
     {
      ArrayResize(m_gaps, 0);
      RebuildFromHistory();
      g_Logger.Info(StringFormat("CFairValueGaps initialised on %s %s (%d gaps found)", m_symbol, EnumToString(m_tf), ArraySize(m_gaps)));
      return true;
     }

   void              RebuildFromHistory(void)
     {
      ArrayResize(m_gaps, 0);
      int bars = MathMin(m_lookbackBars, iBars(m_symbol, m_tf) - 3);
      if(bars <= 0) return;
      double pip = Pip();
      if(pip <= 0) return;

      // shift indexing: c1 = oldest (shift+2), c2 = middle (shift+1), c3 = newest (shift)
      for(int shift = bars; shift >= 1; shift--)
        {
         int c1 = shift + 2, c2 = shift + 1, c3 = shift;
         if(c1 > bars) continue;

         double c1High = iHigh(m_symbol, m_tf, c1);
         double c1Low  = iLow(m_symbol, m_tf, c1);
         double c3High = iHigh(m_symbol, m_tf, c3);
         double c3Low  = iLow(m_symbol, m_tf, c3);

         FVGZone g;
         bool qualifies = false;

         // Bullish FVG: gap between c1 high and c3 low
         if(c3Low > c1High && (c3Low - c1High) >= m_minSizePips * pip)
           {
            g.gapTop = c3Low; g.gapBottom = c1High; g.bullish = true; qualifies = true;
           }
         // Bearish FVG: gap between c3 high and c1 low
         else if(c3High < c1Low && (c1Low - c3High) >= m_minSizePips * pip)
           {
            g.gapTop = c1Low; g.gapBottom = c3High; g.bullish = false; qualifies = true;
           }

         if(!qualifies) continue;

         g.time = iTime(m_symbol, m_tf, c2);
         g.barIndex = c2;
         g.filled = false;
         g.fillPct = 0.0;

         double gapSize = g.gapTop - g.gapBottom;

         // check fill status using bars newer than c3 (k = c3-1 downto 1)
         double deepestFill = g.bullish ? g.gapTop : g.gapBottom; // start at the "far" edge, track toward the near edge
         for(int k = c3 - 1; k >= 1; k--)
           {
            double low  = iLow(m_symbol, m_tf, k);
            double high = iHigh(m_symbol, m_tf, k);
            if(g.bullish)
              {
               // filled from the top down; track lowest low that intruded into the gap
               double intrusion = MathMin(high, g.gapTop); // clamp
               if(low < deepestFill) deepestFill = MathMax(low, g.gapBottom);
               if(low <= g.gapBottom) { g.filled = true; deepestFill = g.gapBottom; break; }
              }
            else
              {
               double intrusion = MathMax(low, g.gapBottom);
               if(high > deepestFill) deepestFill = MathMin(high, g.gapTop);
               if(high >= g.gapTop) { g.filled = true; deepestFill = g.gapTop; break; }
              }
           }

         if(gapSize > 0)
           {
            g.fillPct = g.bullish
                        ? ((g.gapTop - deepestFill) / gapSize) * 100.0
                        : ((deepestFill - g.gapBottom) / gapSize) * 100.0;
            g.fillPct = MathMax(0.0, MathMin(100.0, g.fillPct));
           }

         PushGap(g);
        }
     }

   void              OnNewBar(void) { RebuildFromHistory(); }

   int               Count(void) const { return ArraySize(m_gaps); }
   bool              GetGap(int index, FVGZone &out) const
     {
      if(index < 0 || index >= ArraySize(m_gaps)) return false;
      out = m_gaps[index];
      return true;
     }

   bool              GetNearestUnfilled(double price, bool wantBullish, FVGZone &out) const
     {
      double bestDist = -1; bool found = false;
      for(int i = 0; i < ArraySize(m_gaps); i++)
        {
         if(m_gaps[i].filled) continue;
         if(m_gaps[i].bullish != wantBullish) continue;
         double mid = (m_gaps[i].gapTop + m_gaps[i].gapBottom) / 2.0;
         double dist = MathAbs(price - mid);
         if(!found || dist < bestDist) { bestDist = dist; out = m_gaps[i]; found = true; }
        }
      return found;
     }

   bool              IsAtKeyLevel(double price, bool &bullishOut) const
     {
      for(int i = 0; i < ArraySize(m_gaps); i++)
        {
         if(m_gaps[i].filled) continue;
         if(price <= m_gaps[i].gapTop && price >= m_gaps[i].gapBottom)
           { bullishOut = m_gaps[i].bullish; return true; }
        }
      return false;
     }
  };
