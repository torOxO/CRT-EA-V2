//+------------------------------------------------------------------+
//|                                                 OrderBlocks.mqh  |
//|  PHASE 2 — Key Level Engine: Order Blocks + Breaker Blocks       |
//|                                                                    |
//|  Order Block definition (spec §4):                               |
//|    "The candle that dips below a low (or above a high) and is    |
//|     later engulfed" -> the last opposite-colour candle           |
//|     immediately preceding a qualifying Expansion move, whose     |
//|     zone is later fully traded through by price.                 |
//|                                                                    |
//|  Breaker Block definition (spec §4):                              |
//|    "The high that takes out a low, or the low that takes out a   |
//|     high, and is later retested" -> a mitigated Order Block       |
//|     flips polarity and is revisited.                              |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

enum ENUM_OB_ZONE_METHOD
  {
   OBZONE_BODY_VS_WICK = 0,   // use the larger of body/wick to decide zone bounds (default, spec §4 note)
   OBZONE_ALWAYS_FULL_RANGE   // always use full candle high/low
  };

struct OrderBlockZone
  {
   datetime time;
   int      barIndex;
   double   zoneHigh;
   double   zoneLow;
   bool     bullish;      // true = bullish OB (support, formed before bullish expansion)
   bool     mitigated;    // fully traded through -> becomes eligible to flip into a Breaker
   bool     isBreaker;    // true once flipped
   bool     breakerRetested;
  };

class COrderBlocks
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   double            m_expansionBodyRatio;
   double            m_expansionATRMultiplier;
   int               m_atrPeriod;
   int               m_lookbackBars;
   ENUM_OB_ZONE_METHOD m_zoneMethod;
   int               m_atrHandle;

   OrderBlockZone    m_zones[];   // most recent first

   double            ATRValue(int shift)
     {
      double buf[];
      if(m_atrHandle == INVALID_HANDLE) return 0.0;
      if(CopyBuffer(m_atrHandle, 0, shift, 1, buf) != 1) return 0.0;
      return buf[0];
     }

   bool              IsExpansionCandle(int shift, bool &bullishOut)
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
      bullishOut = (close > open);
      return true;
     }

   void              ComputeZone(int obShift, bool bullishOB, double &zoneHigh, double &zoneLow)
     {
      double open  = iOpen(m_symbol, m_tf, obShift);
      double close = iClose(m_symbol, m_tf, obShift);
      double high  = iHigh(m_symbol, m_tf, obShift);
      double low   = iLow(m_symbol, m_tf, obShift);

      if(m_zoneMethod == OBZONE_ALWAYS_FULL_RANGE)
        {
         zoneHigh = high; zoneLow = low;
         return;
        }

      double bodyHigh = MathMax(open, close);
      double bodyLow  = MathMin(open, close);
      double bodySize = bodyHigh - bodyLow;
      // relevant wick is the one on the side the OB is "protecting":
      // for a bullish OB (down candle before bullish expansion) that's the lower wick;
      // for a bearish OB (up candle before bearish expansion) that's the upper wick.
      double wickSize = bullishOB ? (bodyLow - low) : (high - bodyHigh);

      if(wickSize > bodySize)
        { zoneHigh = high; zoneLow = low; }       // wick-dominant -> use full range
      else
        { zoneHigh = bodyHigh; zoneLow = bodyLow; } // body-dominant -> use body only
     }

   void              PushZone(const OrderBlockZone &z)
     {
      int n = ArraySize(m_zones);
      ArrayResize(m_zones, n + 1);
      for(int i = n; i > 0; i--) m_zones[i] = m_zones[i - 1];
      m_zones[0] = z;
      if(ArraySize(m_zones) > 300) ArrayResize(m_zones, 300);
     }

public:
                     COrderBlocks(void) { m_atrHandle = INVALID_HANDLE; }
                    ~COrderBlocks(void) { Deinit(); }

   void              Configure(string symbol, ENUM_TIMEFRAMES tf,
                                double expansionBodyRatio = 0.6,
                                double expansionATRMultiplier = 1.2,
                                int atrPeriod = 14,
                                int lookbackBars = 500,
                                ENUM_OB_ZONE_METHOD zoneMethod = OBZONE_BODY_VS_WICK)
     {
      m_symbol = symbol; m_tf = tf;
      m_expansionBodyRatio = expansionBodyRatio;
      m_expansionATRMultiplier = expansionATRMultiplier;
      m_atrPeriod = atrPeriod;
      m_lookbackBars = lookbackBars;
      m_zoneMethod = zoneMethod;
     }

   bool              Init(void)
     {
      m_atrHandle = iATR(m_symbol, m_tf, m_atrPeriod);
      if(m_atrHandle == INVALID_HANDLE)
        {
         g_Logger.Error("COrderBlocks::Init failed to create ATR handle for " + m_symbol);
         return false;
        }
      ArrayResize(m_zones, 0);
      RebuildFromHistory();
      g_Logger.Info(StringFormat("COrderBlocks initialised on %s %s (%d zones found)", m_symbol, EnumToString(m_tf), ArraySize(m_zones)));
      return true;
     }

   void              Deinit(void)
     {
      if(m_atrHandle != INVALID_HANDLE) { IndicatorRelease(m_atrHandle); m_atrHandle = INVALID_HANDLE; }
     }

   //--- full rescan (called at Init, or periodically to self-heal)
   void              RebuildFromHistory(void)
     {
      ArrayResize(m_zones, 0);
      int bars = MathMin(m_lookbackBars, iBars(m_symbol, m_tf) - 3);
      if(bars <= 0) return;

      // scan oldest -> newest so mitigation checks only look at bars after the OB formed
      for(int shift = bars; shift >= 1; shift--)
        {
         bool bullish;
         if(!IsExpansionCandle(shift, bullish)) continue;

         int obShift = shift + 1; // candle immediately preceding the expansion
         if(obShift > bars) continue;

         double obOpen  = iOpen(m_symbol, m_tf, obShift);
         double obClose = iClose(m_symbol, m_tf, obShift);
         bool obIsOppositeColour = bullish ? (obClose < obOpen) : (obClose > obOpen);
         if(!obIsOppositeColour) continue;

         OrderBlockZone z;
         z.time = iTime(m_symbol, m_tf, obShift);
         z.barIndex = obShift;
         z.bullish = bullish;
         z.mitigated = false;
         z.isBreaker = false;
         z.breakerRetested = false;
         ComputeZone(obShift, bullish, z.zoneHigh, z.zoneLow);

         // check mitigation / breaker-flip / retest using bars between obShift-1 .. 1 (newer bars)
         for(int k = obShift - 1; k >= 1; k--)
           {
            double c = iClose(m_symbol, m_tf, k);
            if(!z.mitigated)
              {
               // "later engulfed" = fully traded through the zone
               bool tradedThrough = z.bullish ? (c < z.zoneLow) : (c > z.zoneHigh);
               if(tradedThrough)
                 {
                  z.mitigated = true;
                  z.isBreaker = true; // per spec: mitigated OB flips into a Breaker
                 }
              }
            else if(z.isBreaker && !z.breakerRetested)
              {
               double h = iHigh(m_symbol, m_tf, k);
               double l = iLow(m_symbol, m_tf, k);
               bool retested = (h >= z.zoneLow && l <= z.zoneHigh); // price re-entered the zone
               if(retested) z.breakerRetested = true;
              }
           }

         PushZone(z);
        }
     }

   //--- incremental update, call once per new bar
   void              OnNewBar(void)
     {
      RebuildFromHistory(); // Phase-2 simplicity: full rescan; optimize to incremental in a later pass if needed
     }

   int               Count(void) const { return ArraySize(m_zones); }
   bool              GetZone(int index, OrderBlockZone &out) const
     {
      if(index < 0 || index >= ArraySize(m_zones)) return false;
      out = m_zones[index];
      return true;
     }

   //--- nearest unmitigated OB to a price, optionally direction-filtered
   bool              GetNearestUnmitigated(double price, bool wantBullish, OrderBlockZone &out) const
     {
      double bestDist = -1;
      bool found = false;
      for(int i = 0; i < ArraySize(m_zones); i++)
        {
         if(m_zones[i].mitigated) continue;
         if(m_zones[i].bullish != wantBullish) continue;
         double mid = (m_zones[i].zoneHigh + m_zones[i].zoneLow) / 2.0;
         double dist = MathAbs(price - mid);
         if(!found || dist < bestDist) { bestDist = dist; out = m_zones[i]; found = true; }
        }
      return found;
     }

   //--- is `price` currently sitting inside any unmitigated OB or retested breaker?
   bool              IsAtKeyLevel(double price, bool &bullishOut, bool &isBreakerOut) const
     {
      for(int i = 0; i < ArraySize(m_zones); i++)
        {
         if(price <= m_zones[i].zoneHigh && price >= m_zones[i].zoneLow)
           {
            if(!m_zones[i].mitigated || (m_zones[i].isBreaker))
              {
               bullishOut = m_zones[i].isBreaker ? !m_zones[i].bullish : m_zones[i].bullish; // breaker = opposite polarity
               isBreakerOut = m_zones[i].isBreaker;
               return true;
              }
           }
        }
      return false;
     }
  };
