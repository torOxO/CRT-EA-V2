//+------------------------------------------------------------------+
//|                                                 RiskManager.mqh  |
//|  PHASE 5 — Risk Management                                       |
//|                                                                    |
//|  Implements every input from spec Step 10:                       |
//|  RiskPerTrade, MaxDailyLoss, MaxWeeklyLoss, MaxConsecutiveLosses, |
//|  MaxTradesPerDay, DailyProfitTarget, and Fixed/Percent/Dynamic    |
//|  position sizing. This module makes the "can I trade right now?" |
//|  decision and the "how big?" decision; it does NOT place orders  |
//|  itself — that's TradeManager.mqh.                                |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

enum ENUM_POSITION_SIZING
  {
   SIZING_FIXED_LOT = 0,
   SIZING_PERCENT_RISK,
   SIZING_DYNAMIC_RISK   // percent risk that shrinks after consecutive losses — see spec assumption
  };

class CRiskManager
  {
private:
   string            m_symbol;
   double            m_riskPerTradePct;
   double            m_maxDailyLossPct;
   double            m_maxWeeklyLossPct;
   int               m_maxConsecutiveLosses;
   int               m_maxTradesPerDay;
   double            m_dailyProfitTargetPct;   // 0 = disabled
   ENUM_POSITION_SIZING m_sizingMode;
   double            m_fixedLot;
   double            m_dynamicRiskReductionPct; // per loss, how much to cut risk (dynamic mode)

   datetime          m_currentDayStart;
   datetime          m_currentWeekStart;
   double            m_dayStartEquity;
   double            m_weekStartEquity;
   int               m_tradesToday;
   int               m_consecutiveLosses;
   double            m_dailyPnL;
   double            m_weeklyPnL;

   datetime          DayStart(datetime t) const
     {
      MqlDateTime dt; TimeToStruct(t, dt);
      dt.hour = 0; dt.min = 0; dt.sec = 0;
      return StructToTime(dt);
     }

   datetime          WeekStart(datetime t) const
     {
      MqlDateTime dt; TimeToStruct(t, dt);
      int daysSinceMonday = (dt.day_of_week == 0) ? 6 : (dt.day_of_week - 1); // Sunday=0 in MQL5
      return DayStart(t) - daysSinceMonday * 86400;
     }

public:
                     CRiskManager(void)
     {
      m_currentDayStart = 0; m_currentWeekStart = 0;
      m_tradesToday = 0; m_consecutiveLosses = 0;
      m_dailyPnL = 0; m_weeklyPnL = 0;
     }

   void              Configure(string symbol,
                                double riskPerTradePct = 1.0,
                                double maxDailyLossPct = 3.0,
                                double maxWeeklyLossPct = 6.0,
                                int maxConsecutiveLosses = 3,
                                int maxTradesPerDay = 5,
                                double dailyProfitTargetPct = 0.0,
                                ENUM_POSITION_SIZING sizingMode = SIZING_PERCENT_RISK,
                                double fixedLot = 0.01,
                                double dynamicRiskReductionPct = 25.0)
     {
      m_symbol = symbol;
      m_riskPerTradePct = riskPerTradePct;
      m_maxDailyLossPct = maxDailyLossPct;
      m_maxWeeklyLossPct = maxWeeklyLossPct;
      m_maxConsecutiveLosses = maxConsecutiveLosses;
      m_maxTradesPerDay = maxTradesPerDay;
      m_dailyProfitTargetPct = dailyProfitTargetPct;
      m_sizingMode = sizingMode;
      m_fixedLot = fixedLot;
      m_dynamicRiskReductionPct = dynamicRiskReductionPct;
     }

   bool              Init(void)
     {
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      m_currentDayStart = DayStart(TimeCurrent());
      m_currentWeekStart = WeekStart(TimeCurrent());
      m_dayStartEquity = eq;
      m_weekStartEquity = eq;
      m_tradesToday = 0;
      m_consecutiveLosses = 0;
      m_dailyPnL = 0;
      m_weeklyPnL = 0;
      g_Logger.Info(StringFormat("CRiskManager initialised. Equity=%.2f, risk/trade=%.2f%%, sizing mode=%d",
                    eq, m_riskPerTradePct, (int)m_sizingMode));
      return true;
     }

   //--- call once per tick: rolls day/week counters over at the boundary
   void              Update(void)
     {
      datetime nowDay = DayStart(TimeCurrent());
      if(nowDay != m_currentDayStart)
        {
         g_Logger.Info(StringFormat("New trading day. Previous day PnL=%.2f, trades=%d", m_dailyPnL, m_tradesToday));
         m_currentDayStart = nowDay;
         m_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
         m_tradesToday = 0;
         m_dailyPnL = 0;
        }
      datetime nowWeek = WeekStart(TimeCurrent());
      if(nowWeek != m_currentWeekStart)
        {
         g_Logger.Info(StringFormat("New trading week. Previous week PnL=%.2f", m_weeklyPnL));
         m_currentWeekStart = nowWeek;
         m_weekStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
         m_weeklyPnL = 0;
        }
     }

   //--- the master permission check — all Step 10 limits, ANDed together
   bool              CanTrade(string &reasonOut)
     {
      if(m_maxTradesPerDay > 0 && m_tradesToday >= m_maxTradesPerDay)
        { reasonOut = StringFormat("max trades/day reached (%d/%d)", m_tradesToday, m_maxTradesPerDay); return false; }

      if(m_maxDailyLossPct > 0 && m_dayStartEquity > 0)
        {
         double dailyLossPct = -m_dailyPnL / m_dayStartEquity * 100.0;
         if(dailyLossPct >= m_maxDailyLossPct)
           { reasonOut = StringFormat("max daily loss hit (%.2f%% >= %.2f%%)", dailyLossPct, m_maxDailyLossPct); return false; }
        }

      if(m_maxWeeklyLossPct > 0 && m_weekStartEquity > 0)
        {
         double weeklyLossPct = -m_weeklyPnL / m_weekStartEquity * 100.0;
         if(weeklyLossPct >= m_maxWeeklyLossPct)
           { reasonOut = StringFormat("max weekly loss hit (%.2f%% >= %.2f%%)", weeklyLossPct, m_maxWeeklyLossPct); return false; }
        }

      if(m_maxConsecutiveLosses > 0 && m_consecutiveLosses >= m_maxConsecutiveLosses)
        { reasonOut = StringFormat("max consecutive losses hit (%d)", m_consecutiveLosses); return false; }

      if(m_dailyProfitTargetPct > 0 && m_dayStartEquity > 0)
        {
         double dailyGainPct = m_dailyPnL / m_dayStartEquity * 100.0;
         if(dailyGainPct >= m_dailyProfitTargetPct)
           { reasonOut = StringFormat("daily profit target reached (%.2f%% >= %.2f%%)", dailyGainPct, m_dailyProfitTargetPct); return false; }
        }

      reasonOut = "ok";
      return true;
     }

   //--- position sizing (spec Step 10: Fixed lot / Percentage risk / Dynamic lot size)
   double            CalculateLotSize(double entryPrice, double stopLossPrice)
     {
      if(m_sizingMode == SIZING_FIXED_LOT)
         return NormalizeLot(m_fixedLot);

      double riskPct = m_riskPerTradePct;
      if(m_sizingMode == SIZING_DYNAMIC_RISK)
        {
         // shrink risk proportionally to current consecutive-loss streak.
         // Documented assumption: the PDF does not define a formula for
         // "dynamic lot size," so this is a conservative, deterministic choice.
         double reductionFactor = 1.0 - (m_dynamicRiskReductionPct / 100.0) * m_consecutiveLosses;
         reductionFactor = MathMax(reductionFactor, 0.25); // never drop below 25% of base risk
         riskPct = m_riskPerTradePct * reductionFactor;
        }

      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      double riskAmount = equity * riskPct / 100.0;

      double slDistance = MathAbs(entryPrice - stopLossPrice);
      if(slDistance <= 0) { g_Logger.Warn("CRiskManager::CalculateLotSize — zero SL distance, defaulting to min lot."); return NormalizeLot(SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN)); }

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize <= 0) { g_Logger.Error("CRiskManager::CalculateLotSize — invalid tick size."); return NormalizeLot(SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN)); }

      double valuePerPriceUnit = tickValue / tickSize;
      double lots = riskAmount / (slDistance * valuePerPriceUnit);

      return NormalizeLot(lots);
     }

   double            NormalizeLot(double lots) const
     {
      double minLot  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double maxLot  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      double lotStep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      if(lotStep <= 0) lotStep = 0.01;

      lots = MathFloor(lots / lotStep) * lotStep;
      lots = MathMax(lots, minLot);
      lots = MathMin(lots, maxLot);
      return NormalizeDouble(lots, 2);
     }

   //--- bookkeeping — call from OnTradeTransaction when a position closes
   void              RegisterTradeOpened(void)
     {
      m_tradesToday++;
     }

   void              RegisterTradeClosed(double profit)
     {
      m_dailyPnL += profit;
      m_weeklyPnL += profit;
      if(profit < 0) m_consecutiveLosses++;
      else           m_consecutiveLosses = 0;
      g_Logger.Info(StringFormat("Trade closed, P/L=%.2f. Daily PnL=%.2f, consecutive losses=%d",
                    profit, m_dailyPnL, m_consecutiveLosses));
     }

   //--- accessors for panel/diagnostics
   int               TradesToday(void)        const { return m_tradesToday; }
   int               ConsecutiveLosses(void)  const { return m_consecutiveLosses; }
   double            DailyPnL(void)           const { return m_dailyPnL; }
   double            WeeklyPnL(void)          const { return m_weeklyPnL; }
   double            DayStartEquity(void)     const { return m_dayStartEquity; }
  };
