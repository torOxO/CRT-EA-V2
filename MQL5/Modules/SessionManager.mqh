//+------------------------------------------------------------------+
//|                                                SessionManager.mqh |
//|  PHASE 6 — Session Filters                                       |
//|                                                                    |
//|  Implements spec Step 11: allow trading only during configurable |
//|  London / New York / Asia sessions and the London/New York Kill  |
//|  Zones. Replaces the Phase 4 stub in CNarrative::IsSessionOk().  |
//|                                                                    |
//|  IMPORTANT ASSUMPTION: all times below are entered in the        |
//|  TRADE SERVER'S time (TimeCurrent()), not the trader's local      |
//|  time or broker-GMT-offset-adjusted time. Broker server time      |
//|  zones vary (many run GMT+2/+3), so the default windows are      |
//|  approximate and should be checked/adjusted against your          |
//|  specific broker's server time before relying on them.            |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

struct SessionWindow
  {
   bool              enabled;
   int               startHour;   // 0-23, server time
   int               startMin;    // 0-59
   int               endHour;     // 0-23
   int               endMin;      // 0-59
  };

class CSessionManager
  {
private:
   SessionWindow     m_asia;
   SessionWindow     m_london;
   SessionWindow     m_newYork;
   SessionWindow     m_londonKZ;
   SessionWindow     m_newYorkKZ;
   bool              m_anyRestrictionActive; // true if at least one window is enabled -> restriction applies

   int               MinutesOfDay(int hour, int minute) const { return hour * 60 + minute; }

   bool              InWindow(const SessionWindow &w, datetime t) const
     {
      if(!w.enabled) return false;
      MqlDateTime dt; TimeToStruct(t, dt);
      int nowMin = MinutesOfDay(dt.hour, dt.min);
      int startMin = MinutesOfDay(w.startHour, w.startMin);
      int endMin   = MinutesOfDay(w.endHour, w.endMin);

      if(startMin <= endMin)
         return (nowMin >= startMin && nowMin < endMin);
      else
         return (nowMin >= startMin || nowMin < endMin); // wraps past midnight (e.g. Asia session)
     }

public:
   void              Configure(bool asiaEnabled, int asiaStartH, int asiaStartM, int asiaEndH, int asiaEndM,
                                bool londonEnabled, int londonStartH, int londonStartM, int londonEndH, int londonEndM,
                                bool newYorkEnabled, int nyStartH, int nyStartM, int nyEndH, int nyEndM,
                                bool londonKZEnabled, int lkzStartH, int lkzStartM, int lkzEndH, int lkzEndM,
                                bool newYorkKZEnabled, int nykzStartH, int nykzStartM, int nykzEndH, int nykzEndM)
     {
      m_asia.enabled = asiaEnabled; m_asia.startHour = asiaStartH; m_asia.startMin = asiaStartM; m_asia.endHour = asiaEndH; m_asia.endMin = asiaEndM;
      m_london.enabled = londonEnabled; m_london.startHour = londonStartH; m_london.startMin = londonStartM; m_london.endHour = londonEndH; m_london.endMin = londonEndM;
      m_newYork.enabled = newYorkEnabled; m_newYork.startHour = nyStartH; m_newYork.startMin = nyStartM; m_newYork.endHour = nyEndH; m_newYork.endMin = nyEndM;
      m_londonKZ.enabled = londonKZEnabled; m_londonKZ.startHour = lkzStartH; m_londonKZ.startMin = lkzStartM; m_londonKZ.endHour = lkzEndH; m_londonKZ.endMin = lkzEndM;
      m_newYorkKZ.enabled = newYorkKZEnabled; m_newYorkKZ.startHour = nykzStartH; m_newYorkKZ.startMin = nykzStartM; m_newYorkKZ.endHour = nykzEndH; m_newYorkKZ.endMin = nykzEndM;

      m_anyRestrictionActive = asiaEnabled || londonEnabled || newYorkEnabled || londonKZEnabled || newYorkKZEnabled;
     }

   bool              Init(void)
     {
      g_Logger.Info(StringFormat("CSessionManager initialised. Restriction active: %s (Asia=%s London=%s NY=%s LondonKZ=%s NYKZ=%s)",
                    m_anyRestrictionActive ? "yes" : "no (all trading hours allowed)",
                    m_asia.enabled ? "on" : "off", m_london.enabled ? "on" : "off", m_newYork.enabled ? "on" : "off",
                    m_londonKZ.enabled ? "on" : "off", m_newYorkKZ.enabled ? "on" : "off"));
      g_Logger.Warn("Session windows are read in SERVER time (TimeCurrent()) — verify against your broker's GMT offset.");
      return true;
     }

   bool              IsAsiaSession(void)      const { return InWindow(m_asia, TimeCurrent()); }
   bool              IsLondonSession(void)    const { return InWindow(m_london, TimeCurrent()); }
   bool              IsNewYorkSession(void)   const { return InWindow(m_newYork, TimeCurrent()); }
   bool              IsLondonKillZone(void)   const { return InWindow(m_londonKZ, TimeCurrent()); }
   bool              IsNewYorkKillZone(void)  const { return InWindow(m_newYorkKZ, TimeCurrent()); }

   //--- the gate CNarrative calls: if no session windows are enabled, trading
   //--- is allowed at all hours (spec default); otherwise, at least one
   //--- enabled window must currently be active.
   bool              IsSessionOk(void) const
     {
      if(!m_anyRestrictionActive) return true;
      return IsAsiaSession() || IsLondonSession() || IsNewYorkSession() || IsLondonKillZone() || IsNewYorkKillZone();
     }

   string            ActiveSessionsText(void) const
     {
      string s = "";
      if(IsAsiaSession())     s += "Asia ";
      if(IsLondonSession())   s += "London ";
      if(IsNewYorkSession())  s += "NewYork ";
      if(IsLondonKillZone())  s += "LondonKZ ";
      if(IsNewYorkKillZone()) s += "NewYorkKZ ";
      return (StringLen(s) == 0) ? "none active" : s;
     }
  };
