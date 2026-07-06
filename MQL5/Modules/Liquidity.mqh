//+------------------------------------------------------------------+
//|                                                    Liquidity.mqh |
//|  PHASE 2 — Key Level Engine: Liquidity Pools                     |
//|                                                                    |
//|  Detects equal-highs / equal-lows clusters (resting liquidity)   |
//|  and tracks whether each pool has since been swept.              |
//|  Session-high/low liquidity is deferred to Phase 6               |
//|  (Session Manager), noted in the spec as a follow-up.            |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

struct LiquidityPool
  {
   datetime time;       // time of the first point in the cluster
   double   price;       // pool level (average of clustered points)
   bool     isHighSide;  // true = resting sell-side liquidity (equal highs), false = equal lows
   int      touches;      // how many swing points contributed to this pool
   bool     swept;         // has price traded through it since formation
  };

class CLiquidity
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   int               m_swingLookback;
   double            m_equalityToleranceATR;
   int               m_atrPeriod;
   int               m_lookbackBars;
   int               m_atrHandle;

   LiquidityPool     m_pools[]; // most recent first

   double            ATRValue(int shift)
     {
      double buf[];
      if(m_atrHandle == INVALID_HANDLE) return 0.0;
      if(CopyBuffer(m_atrHandle, 0, shift, 1, buf) != 1) return 0.0;
      return buf[0];
     }

   void              PushPool(const LiquidityPool &p)
     {
      int n = ArraySize(m_pools);
      ArrayResize(m_pools, n + 1);
      for(int i = n; i > 0; i--) m_pools[i] = m_pools[i - 1];
      m_pools[0] = p;
      if(ArraySize(m_pools) > 200) ArrayResize(m_pools, 200);
     }

public:
                     CLiquidity(void) { m_atrHandle = INVALID_HANDLE; }
                    ~CLiquidity(void) { Deinit(); }

   void              Configure(string symbol, ENUM_TIMEFRAMES tf,
                                int swingLookback = 5,
                                double equalityToleranceATR = 0.1,
                                int atrPeriod = 14,
                                int lookbackBars = 500)
     {
      m_symbol = symbol; m_tf = tf; m_swingLookback = swingLookback;
      m_equalityToleranceATR = equalityToleranceATR; m_atrPeriod = atrPeriod;
      m_lookbackBars = lookbackBars;
     }

   bool              Init(void)
     {
      m_atrHandle = iATR(m_symbol, m_tf, m_atrPeriod);
      if(m_atrHandle == INVALID_HANDLE)
        {
         g_Logger.Error("CLiquidity::Init failed to create ATR handle for " + m_symbol);
         return false;
        }
      ArrayResize(m_pools, 0);
      RebuildFromHistory();
      g_Logger.Info(StringFormat("CLiquidity initialised on %s %s (%d pools found)", m_symbol, EnumToString(m_tf), ArraySize(m_pools)));
      return true;
     }

   void              Deinit(void)
     {
      if(m_atrHandle != INVALID_HANDLE) { IndicatorRelease(m_atrHandle); m_atrHandle = INVALID_HANDLE; }
     }

   void              RebuildFromHistory(void)
     {
      ArrayResize(m_pools, 0);
      int bars = MathMin(m_lookbackBars, iBars(m_symbol, m_tf) - m_swingLookback * 2 - 1);
      if(bars <= 0) return;

      double atr = ATRValue(1);
      if(atr <= 0) return;
      double tolerance = m_equalityToleranceATR * atr;

      // collect raw swings first (oldest -> newest)
      double highs[]; datetime highTimes[]; int highShift[];
      double lows[];  datetime lowTimes[];  int lowShift[];
      ArrayResize(highs, 0); ArrayResize(lows, 0);

      for(int i = bars; i >= m_swingLookback; i--)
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
            int n = ArraySize(highs); ArrayResize(highs, n + 1); ArrayResize(highTimes, n + 1); ArrayResize(highShift, n + 1);
            highs[n] = high; highTimes[n] = iTime(m_symbol, m_tf, i); highShift[n] = i;
           }
         if(isSwingLow)
           {
            int n = ArraySize(lows); ArrayResize(lows, n + 1); ArrayResize(lowTimes, n + 1); ArrayResize(lowShift, n + 1);
            lows[n] = low; lowTimes[n] = iTime(m_symbol, m_tf, i); lowShift[n] = i;
           }
        }

      // cluster equal highs (sell-side liquidity)
      bool usedHigh[]; ArrayResize(usedHigh, ArraySize(highs)); ArrayInitialize(usedHigh, false);
      for(int a = 0; a < ArraySize(highs); a++)
        {
         if(usedHigh[a]) continue;
         double sum = highs[a]; int count = 1; datetime earliest = highTimes[a]; int minShift = highShift[a];
         usedHigh[a] = true;
         for(int b = a + 1; b < ArraySize(highs); b++)
           {
            if(usedHigh[b]) continue;
            if(MathAbs(highs[b] - highs[a]) <= tolerance)
              { sum += highs[b]; count++; usedHigh[b] = true; if(highShift[b] < minShift) minShift = highShift[b]; }
           }
         if(count >= 2)
           {
            LiquidityPool p;
            p.time = earliest; p.price = sum / count; p.isHighSide = true; p.touches = count;
            p.swept = CheckSwept(p.price, true, minShift);
            PushPool(p);
           }
        }

      // cluster equal lows (buy-side liquidity)
      bool usedLow[]; ArrayResize(usedLow, ArraySize(lows)); ArrayInitialize(usedLow, false);
      for(int a = 0; a < ArraySize(lows); a++)
        {
         if(usedLow[a]) continue;
         double sum = lows[a]; int count = 1; datetime earliest = lowTimes[a]; int minShift = lowShift[a];
         usedLow[a] = true;
         for(int b = a + 1; b < ArraySize(lows); b++)
           {
            if(usedLow[b]) continue;
            if(MathAbs(lows[b] - lows[a]) <= tolerance)
              { sum += lows[b]; count++; usedLow[b] = true; if(lowShift[b] < minShift) minShift = lowShift[b]; }
           }
         if(count >= 2)
           {
            LiquidityPool p;
            p.time = earliest; p.price = sum / count; p.isHighSide = false; p.touches = count;
            p.swept = CheckSwept(p.price, false, minShift);
            PushPool(p);
           }
        }
     }

   bool              CheckSwept(double level, bool highSide, int formedAtShift)
     {
      for(int k = formedAtShift - 1; k >= 1; k--)
        {
         if(highSide && iHigh(m_symbol, m_tf, k) > level) return true;
         if(!highSide && iLow(m_symbol, m_tf, k) < level) return true;
        }
      return false;
     }

   void              OnNewBar(void) { RebuildFromHistory(); }

   int               Count(void) const { return ArraySize(m_pools); }
   bool              GetPool(int index, LiquidityPool &out) const
     {
      if(index < 0 || index >= ArraySize(m_pools)) return false;
      out = m_pools[index];
      return true;
     }

   //--- nearest unswept pool in a given direction
   bool              GetNearestUnswept(double price, bool wantHighSide, LiquidityPool &out) const
     {
      double bestDist = -1; bool found = false;
      for(int i = 0; i < ArraySize(m_pools); i++)
        {
         if(m_pools[i].swept) continue;
         if(m_pools[i].isHighSide != wantHighSide) continue;
         double dist = MathAbs(price - m_pools[i].price);
         if(!found || dist < bestDist) { bestDist = dist; out = m_pools[i]; found = true; }
        }
      return found;
     }
  };
