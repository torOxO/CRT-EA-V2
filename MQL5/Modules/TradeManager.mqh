//+------------------------------------------------------------------+
//|                                                 TradeManager.mqh |
//|  PHASE 5 — Trade Execution Engine                                 |
//|                                                                    |
//|  Places orders for CRT signals that clear the Narrative gate,    |
//|  and manages open positions: partial take-profit at TP1,          |
//|  break-even stop move, and an optional trailing stop.             |
//|  Uses MT5's standard CTrade library rather than reinventing        |
//|  order-send plumbing.                                              |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
#include "Logger.mqh"

struct ManagedPositionState
  {
   ulong             ticket;
   bool              breakEvenApplied;
   bool              partialTaken;
   double            originalVolume;
   double            entryPrice;
   double            stopLoss;
   double            takeProfit1;
   double            takeProfit2;
   bool              bullish;
   string            sessionTagAtOpen;   // Phase 7: captured for backtest session-distribution reporting
  };

class CTradeManager
  {
private:
   CTrade            m_trade;
   string            m_symbol;
   ulong             m_magicNumber;

   bool              m_usePartialTP;
   double            m_partialTPPct;       // % of volume to close at TP1
   bool              m_useBreakEven;
   double            m_breakEvenTriggerRR;  // move to BE once this multiple of R is reached
   double            m_breakEvenBufferPips; // small buffer beyond entry, so BE isn't a scratch-exact stop
   bool              m_useTrailingStop;
   double            m_trailingStartRR;
   double            m_trailingStepPips;
   bool              m_liveTradingEnabled;  // master safety switch

   ManagedPositionState m_managed[];

   double            Pip(void) { return SymbolInfoDouble(m_symbol, SYMBOL_POINT) * ((SymbolInfoInteger(m_symbol, SYMBOL_DIGITS) % 2 == 1) ? 10 : 1); }

   int               FindManaged(ulong ticket) const
     {
      for(int i = 0; i < ArraySize(m_managed); i++) if(m_managed[i].ticket == ticket) return i;
      return -1;
     }

   void              RemoveManaged(int index)
     {
      int n = ArraySize(m_managed);
      for(int i = index; i < n - 1; i++) m_managed[i] = m_managed[i + 1];
      ArrayResize(m_managed, n - 1);
     }

public:
   void              Configure(string symbol, ulong magicNumber,
                                bool usePartialTP = true, double partialTPPct = 50.0,
                                bool useBreakEven = true, double breakEvenTriggerRR = 1.0, double breakEvenBufferPips = 1.0,
                                bool useTrailingStop = false, double trailingStartRR = 1.5, double trailingStepPips = 10.0,
                                bool liveTradingEnabled = false)
     {
      m_symbol = symbol; m_magicNumber = magicNumber;
      m_usePartialTP = usePartialTP; m_partialTPPct = partialTPPct;
      m_useBreakEven = useBreakEven; m_breakEvenTriggerRR = breakEvenTriggerRR; m_breakEvenBufferPips = breakEvenBufferPips;
      m_useTrailingStop = useTrailingStop; m_trailingStartRR = trailingStartRR; m_trailingStepPips = trailingStepPips;
      m_liveTradingEnabled = liveTradingEnabled;
     }

   bool              Init(void)
     {
      m_trade.SetExpertMagicNumber((int)m_magicNumber);
      m_trade.SetMarginMode();
      m_trade.SetTypeFillingBySymbol(m_symbol);
      ArrayResize(m_managed, 0);
      g_Logger.Info(StringFormat("CTradeManager initialised. Live trading = %s", m_liveTradingEnabled ? "ENABLED" : "DISABLED (signal-only mode)"));
      if(!m_liveTradingEnabled)
         g_Logger.Warn("Live trading is DISABLED. CRT signals will be logged/displayed only. Set InpEnableLiveTrading=true to place real orders.");
      return true;
     }

   bool              IsLiveTradingEnabled(void) const { return m_liveTradingEnabled; }

   //--- returns true if an order was actually sent (or would have been, in signal-only mode)
   bool              OpenTrade(bool bullish, double entryPrice, double stopLoss, double takeProfit1, double takeProfit2,
                                double lots, string comment, string sessionTagAtOpen = "")
     {
      if(lots <= 0)
        {
         g_Logger.Error("CTradeManager::OpenTrade — computed lot size <= 0, aborting.");
         return false;
        }

      if(!m_liveTradingEnabled)
        {
         g_Logger.Info(StringFormat("[SIGNAL-ONLY] Would open %s %s %.2f lots @ %.5f SL=%.5f TP1=%.5f TP2=%.5f | %s",
                       bullish ? "BUY" : "SELL", m_symbol, lots, entryPrice, stopLoss, takeProfit1, takeProfit2, comment));
         return true;
        }

      bool ok;
      // Use the first take-profit as the order's TP; TP2 is managed manually
      // once TP1 partial-closes (see ManageOpenPositions), consistent with
      // the PartialTakeProfit input from spec Step 10.
      if(bullish)
         ok = m_trade.Buy(lots, m_symbol, 0.0 /* market */, stopLoss, takeProfit1, comment);
      else
         ok = m_trade.Sell(lots, m_symbol, 0.0 /* market */, stopLoss, takeProfit1, comment);

      if(!ok)
        {
         g_Logger.Error(StringFormat("CTradeManager::OpenTrade failed. Retcode=%d (%s)", m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription()));
         return false;
        }

      ulong ticket = m_trade.ResultOrder();
      // ResultOrder() gives the order ticket; the resulting position ticket
      // equals the deal's position id, which for a simple market fill is
      // the same ticket in netting/hedging accounts under MT5's model —
      // resolved properly below via PositionSelect scan just after send.
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong posTicket = PositionGetTicket(i);
         if(PositionSelectByTicket(posTicket) && PositionGetInteger(POSITION_MAGIC) == (long)m_magicNumber &&
            PositionGetString(POSITION_SYMBOL) == m_symbol)
           {
            int n = ArraySize(m_managed);
            ArrayResize(m_managed, n + 1);
            m_managed[n].ticket = posTicket;
            m_managed[n].breakEvenApplied = false;
            m_managed[n].partialTaken = false;
            m_managed[n].originalVolume = PositionGetDouble(POSITION_VOLUME);
            m_managed[n].entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
            m_managed[n].stopLoss = stopLoss;
            m_managed[n].takeProfit1 = takeProfit1;
            m_managed[n].takeProfit2 = takeProfit2;
            m_managed[n].bullish = bullish;
            m_managed[n].sessionTagAtOpen = sessionTagAtOpen;
            break;
           }
        }

      g_Logger.Info(StringFormat("Order placed: %s %s %.2f lots @ market, SL=%.5f TP1=%.5f | %s",
                    bullish ? "BUY" : "SELL", m_symbol, lots, stopLoss, takeProfit1, comment));
      return true;
     }

   //--- call once per tick: handles partial TP / break-even / trailing for all managed positions
   void              ManageOpenPositions(void)
     {
      if(!m_liveTradingEnabled) return; // nothing to manage in signal-only mode

      for(int i = ArraySize(m_managed) - 1; i >= 0; i--)
        {
         if(!PositionSelectByTicket(m_managed[i].ticket))
           {
            RemoveManaged(i); // position closed elsewhere (SL/TP hit, manual close, etc.)
            continue;
           }

         double currentPrice = m_managed[i].bullish ? SymbolInfoDouble(m_symbol, SYMBOL_BID) : SymbolInfoDouble(m_symbol, SYMBOL_ASK);
         double entry = m_managed[i].entryPrice;
         double sl = m_managed[i].stopLoss;
         double riskDistance = MathAbs(entry - sl);
         if(riskDistance <= 0) continue;

         double currentRR = m_managed[i].bullish ? (currentPrice - entry) / riskDistance : (entry - currentPrice) / riskDistance;

         // --- Partial take-profit at TP1 ---
         if(m_usePartialTP && !m_managed[i].partialTaken)
           {
            bool hitTP1 = m_managed[i].bullish ? (currentPrice >= m_managed[i].takeProfit1) : (currentPrice <= m_managed[i].takeProfit1);
            if(hitTP1)
              {
               double closeVolume = NormalizeDouble(m_managed[i].originalVolume * (m_partialTPPct / 100.0), 2);
               double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
               if(closeVolume >= minLot && closeVolume < PositionGetDouble(POSITION_VOLUME))
                 {
                  if(m_trade.PositionClosePartial(m_managed[i].ticket, closeVolume))
                    {
                     m_managed[i].partialTaken = true;
                     g_Logger.Info(StringFormat("Partial TP hit on #%I64u — closed %.2f lots at TP1=%.5f", m_managed[i].ticket, closeVolume, m_managed[i].takeProfit1));
                     // extend the remaining runner's TP to TP2
                     m_trade.PositionModify(m_managed[i].ticket, PositionGetDouble(POSITION_SL), m_managed[i].takeProfit2);
                    }
                 }
               else
                 {
                  // position too small to partial-close cleanly — just extend to TP2 and treat as fully "partialled"
                  m_managed[i].partialTaken = true;
                  m_trade.PositionModify(m_managed[i].ticket, PositionGetDouble(POSITION_SL), m_managed[i].takeProfit2);
                 }
              }
           }

         // --- Break-even ---
         if(m_useBreakEven && !m_managed[i].breakEvenApplied && currentRR >= m_breakEvenTriggerRR)
           {
            double buffer = m_breakEvenBufferPips * Pip();
            double newSL = m_managed[i].bullish ? entry + buffer : entry - buffer;
            if(m_trade.PositionModify(m_managed[i].ticket, newSL, PositionGetDouble(POSITION_TP)))
              {
               m_managed[i].breakEvenApplied = true;
               m_managed[i].stopLoss = newSL; // keep local copy in sync for RR calc going forward
               g_Logger.Info(StringFormat("Break-even applied on #%I64u — SL moved to %.5f", m_managed[i].ticket, newSL));
              }
           }

         // --- Trailing stop ---
         if(m_useTrailingStop && currentRR >= m_trailingStartRR)
           {
            double step = m_trailingStepPips * Pip();
            double candidateSL = m_managed[i].bullish ? currentPrice - step : currentPrice + step;
            bool improves = m_managed[i].bullish ? (candidateSL > PositionGetDouble(POSITION_SL)) : (candidateSL < PositionGetDouble(POSITION_SL));
            if(improves)
              {
               if(m_trade.PositionModify(m_managed[i].ticket, candidateSL, PositionGetDouble(POSITION_TP)))
                  m_managed[i].stopLoss = candidateSL;
              }
           }
        }
     }

   int               CountOpenPositions(void) const { return ArraySize(m_managed); }

   //--- Phase 7: lets MainEA pull entry/SL/session info for a just-closed
   //--- position (called from OnTradeTransaction, before the next
   //--- ManageOpenPositions() tick naturally prunes it from the array).
   bool              GetManagedByTicket(ulong ticket, ManagedPositionState &out) const
     {
      for(int i = 0; i < ArraySize(m_managed); i++)
         if(m_managed[i].ticket == ticket) { out = m_managed[i]; return true; }
      return false;
     }

   void              CloseAll(void)
     {
      for(int i = ArraySize(m_managed) - 1; i >= 0; i--)
        {
         if(PositionSelectByTicket(m_managed[i].ticket))
            m_trade.PositionClose(m_managed[i].ticket);
        }
      ArrayResize(m_managed, 0);
     }
  };
