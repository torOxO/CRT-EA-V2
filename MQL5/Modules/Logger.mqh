//+------------------------------------------------------------------+
//|                                                      Logger.mqh  |
//|  Lightweight logging utility shared across all CRT EA modules.   |
//+------------------------------------------------------------------+
#property strict

enum ENUM_LOG_LEVEL
  {
   LOG_NONE  = 0,
   LOG_ERROR = 1,
   LOG_WARN  = 2,
   LOG_INFO  = 3,
   LOG_DEBUG = 4
  };

class CLogger
  {
private:
   ENUM_LOG_LEVEL m_level;
   string         m_prefix;

public:
                     CLogger(void) : m_level(LOG_INFO), m_prefix("CRT-EA") {}

   void              SetLevel(ENUM_LOG_LEVEL level) { m_level = level; }
   void              SetPrefix(string prefix)        { m_prefix = prefix; }

   void              Error(string msg) { if(m_level >= LOG_ERROR) Print(m_prefix, " [ERROR] ", msg); }
   void              Warn(string msg)  { if(m_level >= LOG_WARN)  Print(m_prefix, " [WARN]  ", msg); }
   void              Info(string msg)  { if(m_level >= LOG_INFO)  Print(m_prefix, " [INFO]  ", msg); }
   void              Debug(string msg) { if(m_level >= LOG_DEBUG) Print(m_prefix, " [DEBUG] ", msg); }
  };

// Global logger instance, shared by all modules
CLogger g_Logger;
