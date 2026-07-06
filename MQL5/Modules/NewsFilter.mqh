//+------------------------------------------------------------------+
//|                                                    NewsFilter.mqh |
//|  PHASE 6 — News Filter                                           |
//|                                                                    |
//|  Implements spec Step 13: optionally disable trading before      |
//|  high-impact news and resume after a configurable number of      |
//|  minutes. Uses MT5's native Economic Calendar API                |
//|  (CalendarValueHistory / CalendarEventById / CalendarCountryById).|
//|                                                                    |
//|  IMPORTANT ASSUMPTION: not every broker feeds the MT5 economic    |
//|  calendar (it depends on the broker's server configuration).     |
//|  If the calendar returns no data at all, this filter fails open   |
//|  (does NOT block trading) rather than silently freezing the EA — |
//|  logged once as a warning so it's visible, not silent.            |
//+------------------------------------------------------------------+
#property strict
#include "Logger.mqh"

class CNewsFilter
  {
private:
   bool              m_enabled;
   int               m_minutesBefore;
   int               m_minutesAfter;
   ENUM_CALENDAR_EVENT_IMPORTANCE m_minImportance;
   bool              m_calendarAvailabilityWarned;

public:
                     CNewsFilter(void) { m_calendarAvailabilityWarned = false; }

   void              Configure(bool enabled, int minutesBefore = 30, int minutesAfter = 30,
                                ENUM_CALENDAR_EVENT_IMPORTANCE minImportance = CALENDAR_IMPORTANCE_HIGH)
     {
      m_enabled = enabled;
      m_minutesBefore = minutesBefore;
      m_minutesAfter = minutesAfter;
      m_minImportance = minImportance;
     }

   bool              Init(void)
     {
      g_Logger.Info(StringFormat("CNewsFilter initialised. Enabled=%s, window=-%dm/+%dm, min importance=%d",
                    m_enabled ? "yes" : "no", m_minutesBefore, m_minutesAfter, (int)m_minImportance));
      return true;
     }

   //--- returns true if trading should currently be BLOCKED due to nearby high-impact news
   bool              IsNewsBlackout(string symbol, string &reasonOut)
     {
      reasonOut = "";
      if(!m_enabled) return false;

      string baseCcy  = SymbolInfoString(symbol, SYMBOL_CURRENCY_BASE);
      string quoteCcy = SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT);

      datetime now = TimeCurrent();
      datetime from = now - m_minutesAfter * 60;
      datetime to   = now + m_minutesBefore * 60;

      MqlCalendarValue values[];
      int total = CalendarValueHistory(values, from, to, NULL, NULL);

      if(total <= 0)
        {
         if(!m_calendarAvailabilityWarned)
           {
            g_Logger.Warn("CNewsFilter: economic calendar returned no data (broker may not provide it). News filter will NOT block trades until data is available.");
            m_calendarAvailabilityWarned = true;
           }
         return false; // fail open — don't freeze trading because of a missing data feed
        }

      for(int i = 0; i < total; i++)
        {
         MqlCalendarEvent ev;
         if(!CalendarEventById(values[i].event_id, ev)) continue;
         if(ev.importance < m_minImportance) continue;

         MqlCalendarCountry country;
         if(!CalendarCountryById(ev.country_id, country)) continue;

         if(country.currency == baseCcy || country.currency == quoteCcy)
           {
            reasonOut = StringFormat("%s (%s) @ %s", ev.name, country.currency, TimeToString(values[i].time, TIME_DATE | TIME_MINUTES));
            return true;
           }
        }
      return false;
     }
  };
