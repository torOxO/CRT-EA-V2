//+------------------------------------------------------------------+
//|                                                DealingRanges.mqh |
//|  PHASE 3 — Dealing Range Engine                                  |
//|                                                                    |
//|  Formation rule (spec §5): a Dealing Range is confirmed once     |
//|  price has taken out both a prior swing low and swing high and   |
//|  produced one clean Expansion leg connecting them.                |
//|                                                                    |
//|  Implementation: uses CMarketProfile's swing list (most recent   |
//|  swing high + most recent swing low) and confirms formation via  |
//|  CMarketProfile::HasExpansionSince() anchored to the later of     |
//|  the two swing times.                                             |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"
#include "MarketProfile.mqh"

enum ENUM_RANGE_ZONE
  {
   ZONE_PREMIUM = 0,
   ZONE_DISCOUNT,
   ZONE_EQUILIBRIUM, // within a small tolerance band of the 50% line
   ZONE_OUTSIDE_RANGE // price has traded beyond the range bounds
  };

struct DealingRange
  {
   datetime time;         // time the range was confirmed
   double   rangeHigh;
   double   rangeLow;
   double   equilibrium;
   bool     valid;
  };

class CDealingRanges
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   double            m_equilibriumTolerancePct; // band around 50% treated as "Equilibrium" rather than premium/discount

   DealingRange      m_current;
   DealingRange      m_history[]; // most recent first, kept for reference/drawing

   void              PushHistory(const DealingRange &r)
     {
      int n = ArraySize(m_history);
      ArrayResize(m_history, n + 1);
      for(int i = n; i > 0; i--) m_history[i] = m_history[i - 1];
      m_history[0] = r;
      if(ArraySize(m_history) > 100) ArrayResize(m_history, 100);
     }

public:
                     CDealingRanges(void) { m_current.valid = false; }

   void              Configure(string symbol, ENUM_TIMEFRAMES tf, double equilibriumTolerancePct = 5.0)
     {
      m_symbol = symbol; m_tf = tf; m_equilibriumTolerancePct = equilibriumTolerancePct;
     }

   bool              Init(void)
     {
      ArrayResize(m_history, 0);
      m_current.valid = false;
      g_Logger.Info(StringFormat("CDealingRanges initialised on %s %s", m_symbol, EnumToString(m_tf)));
      return true;
     }

   //--- call once per confirmed new bar; needs the same-timeframe Market Profile engine
   void              Update(CMarketProfile &mp)
     {
      SwingPoint lastHigh, lastLow;
      bool haveHigh = mp.GetLastSwingHigh(lastHigh);
      bool haveLow  = mp.GetLastSwingLow(lastLow);
      if(!haveHigh || !haveLow) return;

      if(lastHigh.price <= lastLow.price) return; // degenerate, wait for more history

      datetime laterSwingTime = MathMax((long)lastHigh.time, (long)lastLow.time);
      bool expansionConfirms = mp.HasExpansionSince(laterSwingTime);
      if(!expansionConfirms) return;

      // A new range only replaces the current one if its bounds actually changed
      // (avoids spamming history/redraw with an identical range every bar).
      if(m_current.valid && m_current.rangeHigh == lastHigh.price && m_current.rangeLow == lastLow.price)
         return;

      m_current.time = TimeCurrent();
      m_current.rangeHigh = lastHigh.price;
      m_current.rangeLow  = lastLow.price;
      m_current.equilibrium = (lastHigh.price + lastLow.price) / 2.0;
      m_current.valid = true;

      PushHistory(m_current);
      g_Logger.Info(StringFormat("Dealing Range confirmed: High=%.5f Low=%.5f EQ=%.5f",
                    m_current.rangeHigh, m_current.rangeLow, m_current.equilibrium));
     }

   bool              GetCurrent(DealingRange &out) const
     {
      if(!m_current.valid) return false;
      out = m_current;
      return true;
     }

   int               HistoryCount(void) const { return ArraySize(m_history); }
   bool              GetHistory(int index, DealingRange &out) const
     {
      if(index < 0 || index >= ArraySize(m_history)) return false;
      out = m_history[index];
      return true;
     }

   //--- classify a price within the current range (spec §5: Premium = upper half, Discount = lower half)
   ENUM_RANGE_ZONE   ClassifyPrice(double price) const
     {
      if(!m_current.valid) return ZONE_OUTSIDE_RANGE;
      if(price > m_current.rangeHigh || price < m_current.rangeLow) return ZONE_OUTSIDE_RANGE;

      double rangeSize = m_current.rangeHigh - m_current.rangeLow;
      if(rangeSize <= 0) return ZONE_OUTSIDE_RANGE;

      double distFromEQPct = MathAbs(price - m_current.equilibrium) / rangeSize * 100.0;
      if(distFromEQPct <= m_equilibriumTolerancePct) return ZONE_EQUILIBRIUM;

      return (price > m_current.equilibrium) ? ZONE_PREMIUM : ZONE_DISCOUNT;
     }

   string            ZoneToString(ENUM_RANGE_ZONE z) const
     {
      switch(z)
        {
         case ZONE_PREMIUM:        return "Premium";
         case ZONE_DISCOUNT:       return "Discount";
         case ZONE_EQUILIBRIUM:    return "Equilibrium";
         default:                  return "Outside Range";
        }
     }
  };
