//+------------------------------------------------------------------+
//|                                                   KeyLevels.mqh  |
//|  PHASE 2 — Key Level Engine aggregator                           |
//|                                                                    |
//|  Combines Order Blocks / Breaker Blocks, Fair Value Gaps, and    |
//|  Liquidity pools into a single "is price at a key level right    |
//|  now" check, and a ranked PD Array list (spec §4 ranking:        |
//|  unmitigated FVG -> Order Block -> Breaker Block -> Swing         |
//|  liquidity, nearest-to-price first).                             |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"
#include "OrderBlocks.mqh"
#include "FVG.mqh"
#include "Liquidity.mqh"

enum ENUM_PD_ARRAY_TYPE
  {
   PD_ARRAY_FVG = 0,
   PD_ARRAY_ORDER_BLOCK,
   PD_ARRAY_BREAKER_BLOCK,
   PD_ARRAY_LIQUIDITY
  };

struct PDArrayEntry
  {
   ENUM_PD_ARRAY_TYPE type;
   double             high;
   double             low;
   bool               bullish;
   double             distanceFromPrice;
  };

class CKeyLevels
  {
private:
   COrderBlocks      m_orderBlocks;
   CFairValueGaps    m_fvgs;
   CLiquidity        m_liquidity;
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;

public:
   void              Configure(string symbol, ENUM_TIMEFRAMES tf,
                                int swingLookback, double expansionBodyRatio, double expansionATRMultiplier,
                                int atrPeriod, double minFVGSizePips, double liquidityEqualityToleranceATR,
                                int lookbackBars, ENUM_OB_ZONE_METHOD obZoneMethod)
     {
      m_symbol = symbol; m_tf = tf;
      m_orderBlocks.Configure(symbol, tf, expansionBodyRatio, expansionATRMultiplier, atrPeriod, lookbackBars, obZoneMethod);
      m_fvgs.Configure(symbol, tf, minFVGSizePips, lookbackBars);
      m_liquidity.Configure(symbol, tf, swingLookback, liquidityEqualityToleranceATR, atrPeriod, lookbackBars);
     }

   bool              Init(void)
     {
      bool ok = true;
      ok &= m_orderBlocks.Init();
      ok &= m_fvgs.Init();
      ok &= m_liquidity.Init();
      if(!ok) g_Logger.Error("CKeyLevels::Init — one or more sub-engines failed to initialise.");
      return ok;
     }

   void              Deinit(void)
     {
      m_orderBlocks.Deinit();
      m_liquidity.Deinit();
     }

   //--- call once per confirmed new bar
   void              Update(void)
     {
      m_orderBlocks.OnNewBar();
      m_fvgs.OnNewBar();
      m_liquidity.OnNewBar();
     }

   //--- direct accessors, for drawing / diagnostics / later-phase engines
   COrderBlocks     *OrderBlocks(void)   { return GetPointer(m_orderBlocks); }
   CFairValueGaps   *FVGs(void)          { return GetPointer(m_fvgs); }
   CLiquidity       *Liquidity(void)     { return GetPointer(m_liquidity); }

   //--- the single check the Market Structure Engine needs (spec §2/§3):
   //--- "is price currently at/inside a key level?"
   bool              IsAtKeyLevel(double price, bool &bullishOut)
     {
      bool obBullish, isBreaker;
      if(m_orderBlocks.IsAtKeyLevel(price, obBullish, isBreaker))
        { bullishOut = obBullish; return true; }

      bool fvgBullish;
      if(m_fvgs.IsAtKeyLevel(price, fvgBullish))
        { bullishOut = fvgBullish; return true; }

      return false;
     }

   //--- Ranked PD Array Matrix (spec §4): nearest-first, priority order
   //--- FVG > Order Block > Breaker Block > Liquidity
   int               GetRankedPDArrays(double price, PDArrayEntry &out[], int maxEntries = 20)
     {
      PDArrayEntry all[];
      int idx = 0;

      // FVGs (unfilled only, already filtered by the module's storage semantics via .filled flag)
      for(int i = 0; i < m_fvgs.Count(); i++)
        {
         FVGZone g;
         if(!m_fvgs.GetGap(i, g)) continue;
         if(g.filled) continue;
         ArrayResize(all, idx + 1);
         all[idx].type = PD_ARRAY_FVG;
         all[idx].high = g.gapTop; all[idx].low = g.gapBottom; all[idx].bullish = g.bullish;
         all[idx].distanceFromPrice = MathAbs(price - (g.gapTop + g.gapBottom) / 2.0);
         idx++;
        }

      // Order Blocks + Breakers
      for(int i = 0; i < m_orderBlocks.Count(); i++)
        {
         OrderBlockZone z;
         if(!m_orderBlocks.GetZone(i, z)) continue;
         if(z.mitigated && !z.isBreaker) continue; // dead zone, not yet flipped
         ArrayResize(all, idx + 1);
         all[idx].type = z.isBreaker ? PD_ARRAY_BREAKER_BLOCK : PD_ARRAY_ORDER_BLOCK;
         all[idx].high = z.zoneHigh; all[idx].low = z.zoneLow;
         all[idx].bullish = z.isBreaker ? !z.bullish : z.bullish;
         all[idx].distanceFromPrice = MathAbs(price - (z.zoneHigh + z.zoneLow) / 2.0);
         idx++;
        }

      // Liquidity pools (unswept only)
      for(int i = 0; i < m_liquidity.Count(); i++)
        {
         LiquidityPool p;
         if(!m_liquidity.GetPool(i, p)) continue;
         if(p.swept) continue;
         ArrayResize(all, idx + 1);
         all[idx].type = PD_ARRAY_LIQUIDITY;
         all[idx].high = p.price; all[idx].low = p.price;
         all[idx].bullish = !p.isHighSide; // buy-side liquidity (equal lows) = bullish draw target
         all[idx].distanceFromPrice = MathAbs(price - p.price);
         idx++;
        }

      // sort by (type priority, then distance) — simple insertion sort, arrays are small
      for(int i = 1; i < idx; i++)
        {
         PDArrayEntry key = all[i];
         int j = i - 1;
         while(j >= 0 && ( (int)all[j].type > (int)key.type ||
                            ((int)all[j].type == (int)key.type && all[j].distanceFromPrice > key.distanceFromPrice) ))
           {
            all[j + 1] = all[j];
            j--;
           }
         all[j + 1] = key;
        }

      int n = MathMin(idx, maxEntries);
      ArrayResize(out, n);
      for(int i = 0; i < n; i++) out[i] = all[i];
      return n;
     }

   string            PDArrayTypeToString(ENUM_PD_ARRAY_TYPE t) const
     {
      switch(t)
        {
         case PD_ARRAY_FVG:            return "FVG";
         case PD_ARRAY_ORDER_BLOCK:    return "Order Block";
         case PD_ARRAY_BREAKER_BLOCK:  return "Breaker Block";
         case PD_ARRAY_LIQUIDITY:      return "Liquidity Pool";
         default:                      return "Unknown";
        }
     }
  };
