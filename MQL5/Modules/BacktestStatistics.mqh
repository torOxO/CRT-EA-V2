//+------------------------------------------------------------------+
//|                                           BacktestStatistics.mqh |
//|  PHASE 7 — Backtesting & Optimization Reporting                  |
//|                                                                    |
//|  Implements spec Step 17: win rate, profit factor, drawdown,     |
//|  expectancy, average RR, and trade distribution by session.      |
//|  Also feeds Step 18 (Optimization) via CustomOptimizationCriterion|
//|  for use as MT5's Strategy Tester "Custom max" criterion.        |
//|                                                                    |
//|  ASSUMPTION: drawdown here is computed from the CLOSED-TRADE      |
//|  equity curve (starting balance + cumulative realised P/L), not  |
//|  tick-by-tick floating equity. This understates true intra-trade  |
//|  drawdown but is the standard, deterministic approach available  |
//|  to an EA without hooking every tick's floating P/L into the      |
//|  report — flagged here rather than silently approximated.        |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

enum ENUM_OPTIMIZATION_CRITERION
  {
   OPT_NET_PROFIT = 0,
   OPT_PROFIT_FACTOR,
   OPT_EXPECTANCY,
   OPT_SHARPE_LIKE,
   OPT_WINRATE_X_TRADES
  };

struct BTTradeRecord
  {
   datetime          openTime;
   datetime          closeTime;
   bool              bullish;
   bool              isWin;
   double            profit;
   double            rMultiple;
   string            sessionTag;
  };

class CBacktestStatistics
  {
private:
   BTTradeRecord     m_trades[];
   double            m_startingBalance;
   double            m_equity;
   double            m_peakEquity;
   double            m_maxDrawdownAbs;
   double            m_maxDrawdownPct;
   double            m_sumProfit;
   double            m_sumProfitSquares;
   string            m_reportFileName;

public:
                     CBacktestStatistics(void)
     {
      m_equity = 0; m_peakEquity = 0; m_maxDrawdownAbs = 0; m_maxDrawdownPct = 0;
      m_sumProfit = 0; m_sumProfitSquares = 0;
     }

   void              Configure(double startingBalance, string reportFileName = "CRT_EA_Report.txt")
     {
      m_startingBalance = startingBalance;
      m_reportFileName = reportFileName;
     }

   bool              Init(void)
     {
      ArrayResize(m_trades, 0);
      m_equity = m_startingBalance;
      m_peakEquity = m_startingBalance;
      m_maxDrawdownAbs = 0; m_maxDrawdownPct = 0;
      m_sumProfit = 0; m_sumProfitSquares = 0;
      g_Logger.Info(StringFormat("CBacktestStatistics initialised. Starting balance=%.2f, report file=%s", m_startingBalance, m_reportFileName));
      return true;
     }

   void              RegisterTradeClosed(datetime openTime, datetime closeTime, bool bullish, double profit, double rMultiple, string sessionTag)
     {
      int n = ArraySize(m_trades);
      ArrayResize(m_trades, n + 1);
      m_trades[n].openTime = openTime;
      m_trades[n].closeTime = closeTime;
      m_trades[n].bullish = bullish;
      m_trades[n].isWin = (profit > 0);
      m_trades[n].profit = profit;
      m_trades[n].rMultiple = rMultiple;
      m_trades[n].sessionTag = (StringLen(sessionTag) == 0) ? "None" : sessionTag;

      m_equity += profit;
      m_sumProfit += profit;
      m_sumProfitSquares += profit * profit;
      if(m_equity > m_peakEquity) m_peakEquity = m_equity;
      double dd = m_peakEquity - m_equity;
      if(dd > m_maxDrawdownAbs) m_maxDrawdownAbs = dd;
      double ddPct = (m_peakEquity > 0) ? (dd / m_peakEquity * 100.0) : 0.0;
      if(ddPct > m_maxDrawdownPct) m_maxDrawdownPct = ddPct;
     }

   int               TotalTrades(void)  const { return ArraySize(m_trades); }

   int               WinCount(void) const
     {
      int c = 0;
      for(int i = 0; i < ArraySize(m_trades); i++) if(m_trades[i].isWin) c++;
      return c;
     }

   int               LossCount(void) const { return TotalTrades() - WinCount(); }

   double            WinRatePct(void) const
     {
      int total = TotalTrades();
      return (total == 0) ? 0.0 : (double)WinCount() / total * 100.0;
     }

   double            ProfitFactor(void) const
     {
      double grossWin = 0, grossLoss = 0;
      for(int i = 0; i < ArraySize(m_trades); i++)
        {
         if(m_trades[i].profit > 0) grossWin += m_trades[i].profit;
         else                        grossLoss += -m_trades[i].profit;
        }
      if(grossLoss <= 0) return (grossWin > 0) ? 999.0 : 0.0; // no losses yet — cap rather than return infinity
      return grossWin / grossLoss;
     }

   double            Expectancy(void) const
     {
      int total = TotalTrades();
      return (total == 0) ? 0.0 : m_sumProfit / total;
     }

   double            AverageRR(void) const
     {
      int total = TotalTrades();
      if(total == 0) return 0.0;
      double sumR = 0;
      for(int i = 0; i < ArraySize(m_trades); i++) sumR += m_trades[i].rMultiple;
      return sumR / total;
     }

   double            AverageRRWinners(void) const
     {
      int wins = 0; double sumR = 0;
      for(int i = 0; i < ArraySize(m_trades); i++)
         if(m_trades[i].isWin) { sumR += m_trades[i].rMultiple; wins++; }
      return (wins == 0) ? 0.0 : sumR / wins;
     }

   double            MaxDrawdownAbs(void) const { return m_maxDrawdownAbs; }
   double            MaxDrawdownPct(void) const { return m_maxDrawdownPct; }
   double            NetProfit(void)      const { return m_equity - m_startingBalance; }
   double            CurrentEquity(void)  const { return m_equity; }

   double            StdDevProfit(void) const
     {
      int total = TotalTrades();
      if(total < 2) return 0.0;
      double mean = m_sumProfit / total;
      double variance = (m_sumProfitSquares / total) - (mean * mean);
      return (variance > 0) ? MathSqrt(variance) : 0.0;
     }

   //--- trade distribution by session (spec Step 17)
   string            SessionDistributionText(void) const
     {
      string tags[]; int counts[]; int wins[]; double pnl[];
      for(int i = 0; i < ArraySize(m_trades); i++)
        {
         string tag = m_trades[i].sessionTag;
         int idx = -1;
         for(int j = 0; j < ArraySize(tags); j++) if(tags[j] == tag) { idx = j; break; }
         if(idx < 0)
           {
            idx = ArraySize(tags);
            ArrayResize(tags, idx + 1); ArrayResize(counts, idx + 1); ArrayResize(wins, idx + 1); ArrayResize(pnl, idx + 1);
            tags[idx] = tag; counts[idx] = 0; wins[idx] = 0; pnl[idx] = 0;
           }
         counts[idx]++;
         if(m_trades[i].isWin) wins[idx]++;
         pnl[idx] += m_trades[i].profit;
        }

      string result = "";
      for(int i = 0; i < ArraySize(tags); i++)
        {
         double wr = (counts[i] > 0) ? (double)wins[i] / counts[i] * 100.0 : 0.0;
         result += StringFormat("  %-20s trades=%-4d winrate=%6.2f%%  pnl=%.2f\n", tags[i], counts[i], wr, pnl[i]);
        }
      return (StringLen(result) == 0) ? "  (no closed trades yet)\n" : result;
     }

   //--- Strategy Tester "Custom max" optimization criterion (spec Step 18)
   double            CustomOptimizationCriterion(ENUM_OPTIMIZATION_CRITERION mode) const
     {
      if(TotalTrades() == 0) return -1e10; // discard zero-trade parameter sets during optimization

      switch(mode)
        {
         case OPT_NET_PROFIT:       return NetProfit();
         case OPT_PROFIT_FACTOR:    return ProfitFactor();
         case OPT_EXPECTANCY:       return Expectancy();
         case OPT_SHARPE_LIKE:
           {
            double sd = StdDevProfit();
            return (sd > 0) ? (Expectancy() / sd) * MathSqrt((double)TotalTrades()) : 0.0;
           }
         case OPT_WINRATE_X_TRADES: return WinRatePct() * TotalTrades();
         default:                   return NetProfit();
        }
     }

   string            GenerateSummary(void) const
     {
      return StringFormat(
                "=== CRT EA Backtest Report ===\n"
                "Starting Balance: %.2f\n"
                "Ending Equity:    %.2f\n"
                "Net Profit:       %.2f\n"
                "Total Trades:     %d (Wins=%d, Losses=%d)\n"
                "Win Rate:         %.2f%%\n"
                "Profit Factor:    %.2f\n"
                "Expectancy/Trade: %.2f\n"
                "Average RR (all): %.2f\n"
                "Average RR (wins):%.2f\n"
                "Max Drawdown:     %.2f (%.2f%%)\n"
                "\n"
                "Trade Distribution by Session:\n%s",
                m_startingBalance, m_equity, NetProfit(),
                TotalTrades(), WinCount(), LossCount(),
                WinRatePct(), ProfitFactor(), Expectancy(), AverageRR(), AverageRRWinners(),
                MaxDrawdownAbs(), MaxDrawdownPct(),
                SessionDistributionText()
             );
     }

   //--- writes the summary + a per-trade CSV to MQL5/Files/<m_reportFileName>
   bool              SaveReport(void) const
     {
      int handle = FileOpen(m_reportFileName, FILE_WRITE | FILE_TXT | FILE_ANSI);
      if(handle == INVALID_HANDLE)
        {
         g_Logger.Error("CBacktestStatistics::SaveReport — could not open " + m_reportFileName + " for writing.");
         return false;
        }
      FileWriteString(handle, GenerateSummary());
      FileWriteString(handle, "\n\n=== Trade Log ===\nOpenTime,CloseTime,Direction,Profit,RMultiple,Session,Result\n");
      for(int i = 0; i < ArraySize(m_trades); i++)
        {
         FileWriteString(handle, StringFormat("%s,%s,%s,%.2f,%.2f,%s,%s\n",
                          TimeToString(m_trades[i].openTime, TIME_DATE | TIME_MINUTES),
                          TimeToString(m_trades[i].closeTime, TIME_DATE | TIME_MINUTES),
                          m_trades[i].bullish ? "BUY" : "SELL",
                          m_trades[i].profit, m_trades[i].rMultiple, m_trades[i].sessionTag,
                          m_trades[i].isWin ? "WIN" : "LOSS"));
        }
      FileClose(handle);
      g_Logger.Info("Backtest report saved to MQL5/Files/" + m_reportFileName);
      return true;
     }
  };
