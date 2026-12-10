//+------------------------------------------------------------------+
//|                                             SpectarDailyLossPlanner.mq5 |
//|                                                                  |
//| Spectar Daily Loss Planner - information-only chart panel.               |
//|                                                                  |
//| You enter your daily loss limit (money or % of the day's         |
//| reference), how the day's reference is taken (start-of-day       |
//| balance, start-of-day equity, or the higher of the two), the     |
//| daily reset time (broker server time) and a personal warning     |
//| threshold. The panel shows the reference, the equity level at    |
//| which the limit is breached, current equity, the room left in    |
//| money and %, and the floating P/L, swap and commission of the    |
//| open positions. Green / yellow / red status; one pop-up alert    |
//| per day when the warning threshold is crossed.                   |
//|                                                                  |
//| This is an INDICATOR: it never sends, modifies or closes orders. |
//| The day's reference is stored in terminal global variables, so   |
//| it survives a terminal restart. If the terminal was off at the   |
//| reset time, the start-of-day balance is rebuilt exactly from the |
//| deal history; start-of-day equity is exact when no position was  |
//| open at the reset, otherwise it is marked as estimated.          |
//|                                                                  |
//| No DLLs, no web requests, no external links.                     |
//+------------------------------------------------------------------+
#property version     "1.00"
#property description "Spectar Daily Loss Planner: shows your daily loss limit, the equity level"
#property description "where it is breached and the room left, including open positions."
#property description "Information only - it never opens, modifies or closes trades."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

//--- how the daily limit is entered
enum ENUM_DLP_LIMIT_TYPE
  {
   DLP_LIMIT_MONEY   = 0, // Money (account currency)
   DLP_LIMIT_PERCENT = 1  // % of the day's reference
  };

//--- which value is the day's reference
enum ENUM_DLP_REFERENCE
  {
   DLP_REF_BALANCE = 0, // Balance at start of day
   DLP_REF_EQUITY  = 1, // Equity at start of day
   DLP_REF_HIGHER  = 2  // Higher of start-of-day balance / equity
  };

//==================================================================
// Inputs
//==================================================================
input group "Daily loss limit"
input ENUM_DLP_LIMIT_TYPE InpLimitType   = DLP_LIMIT_PERCENT; // Limit entered as
input double              InpLimitValue  = 5.0;               // Limit value (money or %)
input ENUM_DLP_REFERENCE  InpReference   = DLP_REF_BALANCE;   // Day's reference

input group "Day"
input int                 InpResetHour   = 0;                 // Daily reset hour, server time (0-23)
input int                 InpResetMinute = 0;                 // Daily reset minute (0-59)

input group "Warning"
input double              InpWarnPercent = 80.0;              // Warn when this % of the limit is used
input bool                InpAlert       = true;              // Pop-up alert (once per day)

//==================================================================
// State
//==================================================================
#define DLP_OBJ        "DLP_"
#define DLP_LINES      12
#define DLP_LIVE_SECS  60    // reset seen live within this many seconds -> equity captured live

string   g_gv          = "";     // global variable prefix (per account)
datetime g_dayStart    = 0;      // current day start (server time)
double   g_sodBalance  = 0.0;    // balance at start of day
double   g_sodEquity   = 0.0;    // equity at start of day
bool     g_eqExact     = false;  // false = start-of-day equity estimated
string   g_ccy         = "";

//+------------------------------------------------------------------+
//| Global variable helpers                                          |
//+------------------------------------------------------------------+
string GVName(const string key) { return g_gv + key; }

bool GVRead(const string key, double &value)
  {
   string n = GVName(key);
   if(!GlobalVariableCheck(n))
      return false;
   value = GlobalVariableGet(n);
   return true;
  }

void GVWrite(const string key, const double value)
  {
   GlobalVariableSet(GVName(key), value);
  }

//+------------------------------------------------------------------+
//| Start of the current trading day in server time                  |
//+------------------------------------------------------------------+
datetime CurrentDayStart(const datetime now)
  {
   MqlDateTime t;
   TimeToStruct(now, t);
   t.hour = InpResetHour;
   t.min  = InpResetMinute;
   t.sec  = 0;
   datetime ds = StructToTime(t);
   if(ds > now)
      ds -= 86400;
   return ds;
  }

//+------------------------------------------------------------------+
//| Rebuild start-of-day values from history.                        |
//| balance_start = balance_now - all deal results since day start   |
//| equity exact only if no position was open at the day start.      |
//+------------------------------------------------------------------+
bool RebuildFromHistory(const datetime ds, double &balStart, bool &flatAtStart)
  {
   flatAtStart = true;

   //--- open positions that existed before the day start
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((datetime)PositionGetInteger(POSITION_TIME) < ds)
         flatAtStart = false;
     }

   if(!HistorySelect(ds, TimeTradeServer() + 86400))
      return false;

   double sum   = 0.0;
   int    deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      sum += HistoryDealGetDouble(d, DEAL_PROFIT)
           + HistoryDealGetDouble(d, DEAL_SWAP)
           + HistoryDealGetDouble(d, DEAL_COMMISSION)
           + HistoryDealGetDouble(d, DEAL_FEE);

      //--- a position closed today that was opened before today -> not flat at start
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(flatAtStart && (entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT))
        {
         long posId   = HistoryDealGetInteger(d, DEAL_POSITION_ID);
         bool openedToday = false;
         for(int j = 0; j < deals; j++)
           {
            ulong e = HistoryDealGetTicket(j);
            if(e == 0)
               continue;
            if(HistoryDealGetInteger(e, DEAL_POSITION_ID) == posId &&
               HistoryDealGetInteger(e, DEAL_ENTRY) == DEAL_ENTRY_IN)
              {
               openedToday = true;
               break;
              }
           }
         if(!openedToday)
            flatAtStart = false;
        }
     }

   balStart = AccountInfoDouble(ACCOUNT_BALANCE) - sum;
   return true;
  }

//+------------------------------------------------------------------+
//| Make sure the day's reference is known (load, capture or rebuild)|
//+------------------------------------------------------------------+
bool EnsureDay()
  {
   datetime now = TimeTradeServer();
   datetime ds  = CurrentDayStart(now);
   if(ds == g_dayStart && g_dayStart > 0)
      return true;

   //--- stored values for this day (terminal restart / other chart)
   double storedDs = 0.0, b = 0.0, e = 0.0, x = 0.0;
   if(GVRead("day", storedDs) && (datetime)(long)storedDs == ds &&
      GVRead("bal", b) && GVRead("eq", e) && GVRead("eqx", x))
     {
      g_dayStart   = ds;
      g_sodBalance = b;
      g_sodEquity  = e;
      g_eqExact    = (x > 0.5);
      return true;
     }

   //--- new day: live capture if we are right at the reset
   if(now - ds <= DLP_LIVE_SECS)
     {
      double balStart;
      bool   flat;
      if(!RebuildFromHistory(ds, balStart, flat))
         return false;
      g_sodBalance = balStart;
      g_sodEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
      g_eqExact    = true;
     }
   else
     {
      //--- terminal was off at the reset: rebuild from history
      double balStart;
      bool   flat;
      if(!RebuildFromHistory(ds, balStart, flat))
         return false;
      g_sodBalance = balStart;
      g_sodEquity  = balStart;   // exact when flat, estimate otherwise
      g_eqExact    = flat;
     }

   g_dayStart = ds;
   GVWrite("day", (double)(long)ds);
   GVWrite("bal", g_sodBalance);
   GVWrite("eq",  g_sodEquity);
   GVWrite("eqx", g_eqExact ? 1.0 : 0.0);
   return true;
  }

//+------------------------------------------------------------------+
//| Day's reference according to the input                           |
//+------------------------------------------------------------------+
double Reference()
  {
   switch(InpReference)
     {
      case DLP_REF_EQUITY:
         return g_sodEquity;
      case DLP_REF_HIGHER:
         return MathMax(g_sodBalance, g_sodEquity);
      default:
         return g_sodBalance;
     }
  }

bool ReferenceEstimated()
  {
   return (InpReference != DLP_REF_BALANCE && !g_eqExact);
  }

string ReferenceName()
  {
   switch(InpReference)
     {
      case DLP_REF_EQUITY:
         return "start equity";
      case DLP_REF_HIGHER:
         return "higher of start bal/eq";
      default:
         return "start balance";
     }
  }

//+------------------------------------------------------------------+
//| Open positions: floating P/L, swap, commission paid on entry     |
//+------------------------------------------------------------------+
void OpenPositions(double &floating, double &swap, double &commission, int &count)
  {
   floating = 0.0;
   swap = 0.0;
   commission = 0.0;
   count = 0;

   ulong ids[];
   int total = PositionsTotal();
   ArrayResize(ids, total);
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      floating += PositionGetDouble(POSITION_PROFIT);
      swap     += PositionGetDouble(POSITION_SWAP);
      ids[count] = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      count++;
     }

   for(int i = 0; i < count; i++)
     {
      if(!HistorySelectByPosition(ids[i]))
         continue;
      int deals = HistoryDealsTotal();
      for(int j = 0; j < deals; j++)
        {
         ulong d = HistoryDealGetTicket(j);
         if(d == 0)
            continue;
         commission += HistoryDealGetDouble(d, DEAL_COMMISSION)
                     + HistoryDealGetDouble(d, DEAL_FEE);
        }
     }
  }

//+------------------------------------------------------------------+
//| Panel                                                            |
//+------------------------------------------------------------------+
void PanelCreate()
  {
   string bg = DLP_OBJ + "bg";
   if(ObjectFind(0, bg) < 0)
     {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 8);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 20);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 380);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 16 * DLP_LINES + 12);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'24,28,36');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDimGray);
      ObjectSetInteger(0, bg, OBJPROP_BACK, false);
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
     }
   for(int i = 0; i < DLP_LINES; i++)
     {
      string n = DLP_OBJ + IntegerToString(i);
      if(ObjectFind(0, n) >= 0)
         continue;
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 16);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 26 + 16 * i);
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_COLOR, clrGainsboro);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TEXT, " ");
     }
  }

void PanelLine(const int i, const string text, const color clr)
  {
   string n = DLP_OBJ + IntegerToString(i);
   ObjectSetString(0, n, OBJPROP_TEXT, (text == "") ? " " : text);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
  }

string Money(const double v) { return DoubleToString(v, 2) + " " + g_ccy; }

//+------------------------------------------------------------------+
//| Main update                                                      |
//+------------------------------------------------------------------+
void Update()
  {
   PanelCreate();
   if(!EnsureDay())
     {
      PanelLine(0, "Spectar Daily Loss Planner", clrWhite);
      PanelLine(1, "Waiting for account history...", clrGold);
      for(int i = 2; i < DLP_LINES; i++)
         PanelLine(i, "", clrGainsboro);
      ChartRedraw();
      return;
     }

   double ref      = Reference();
   double limit    = (InpLimitType == DLP_LIMIT_MONEY) ? InpLimitValue : ref * InpLimitValue / 100.0;
   double breachAt = ref - limit;
   double equity   = AccountInfoDouble(ACCOUNT_EQUITY);
   double room     = equity - breachAt;
   double roomPct  = (limit > 0.0) ? room / limit * 100.0 : 0.0;
   double usedPct  = (limit > 0.0) ? (ref - equity) / limit * 100.0 : 0.0;

   double fl, sw, cm;
   int    cnt;
   OpenPositions(fl, sw, cm, cnt);

   //--- status
   color  stClr;
   string stTxt;
   if(usedPct >= 100.0)
     {
      stClr = clrRed;
      stTxt = "LIMIT REACHED";
     }
   else if(usedPct >= InpWarnPercent)
     {
      stClr = clrGold;
      stTxt = "WARNING - " + DoubleToString(InpWarnPercent, 0) + "% threshold crossed";
     }
   else
     {
      stClr = clrLimeGreen;
      stTxt = "OK";
     }

   //--- one alert per day (shared by all charts of this account)
   if(InpAlert && usedPct >= InpWarnPercent)
     {
      double alerted = 0.0;
      if(!GVRead("alert", alerted) || (datetime)(long)alerted != g_dayStart)
        {
         GVWrite("alert", (double)(long)g_dayStart);
         Alert("Spectar Daily Loss Planner: ", DoubleToString(usedPct, 1), "% of the daily loss limit used. Equity ",
               DoubleToString(equity, 2), ", breach level ", DoubleToString(breachAt, 2), " ", g_ccy);
        }
     }

   string limTxt = (InpLimitType == DLP_LIMIT_MONEY)
                   ? Money(limit)
                   : DoubleToString(InpLimitValue, 2) + "% = " + Money(limit);

   PanelLine(0,  "Spectar Daily Loss Planner", clrWhite);
   PanelLine(1,  "Day start (server): " + TimeToString(g_dayStart, TIME_DATE | TIME_MINUTES), clrGainsboro);
   PanelLine(2,  "Reference (" + ReferenceName() + "): " + Money(ref), clrGainsboro);
   PanelLine(3,  "Daily limit: " + limTxt, clrGainsboro);
   PanelLine(4,  "Breach level (equity): " + Money(breachAt), clrGainsboro);
   PanelLine(5,  "Equity now: " + Money(equity), clrGainsboro);
   PanelLine(6,  "Room left: " + Money(room) + " (" + DoubleToString(roomPct, 1) + "% of limit)", stClr);
   PanelLine(7,  "Limit used: " + DoubleToString(MathMax(usedPct, 0.0), 1) + "% (warn at "
                 + DoubleToString(InpWarnPercent, 0) + "%)", stClr);
   PanelLine(8,  "Open positions: " + IntegerToString(cnt) + "  floating P/L: " + DoubleToString(fl, 2), clrGainsboro);
   PanelLine(9,  "  swap: " + DoubleToString(sw, 2) + "  commission paid: " + DoubleToString(cm, 2), clrGainsboro);
   PanelLine(10, "Status: " + stTxt, stClr);
   PanelLine(11, ReferenceEstimated() ? "Start equity estimated (terminal off at reset)" : "", clrGold);
   ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Indicator events                                                 |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpLimitValue <= 0.0 || InpResetHour < 0 || InpResetHour > 23 ||
      InpResetMinute < 0 || InpResetMinute > 59 ||
      InpWarnPercent <= 0.0 || InpWarnPercent > 100.0 ||
      (InpLimitType == DLP_LIMIT_PERCENT && InpLimitValue >= 100.0))
     {
      Print("Spectar Daily Loss Planner: invalid input (limit > 0, % limit < 100, reset 00:00-23:59, warning 1-100%).");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_gv  = "DLP_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_"
           + IntegerToString(InpResetHour) + "_" + IntegerToString(InpResetMinute) + "_";
   g_ccy = AccountInfoString(ACCOUNT_CURRENCY);
   g_dayStart = 0;

   IndicatorSetString(INDICATOR_SHORTNAME, "Spectar Daily Loss Planner");
   EventSetTimer(1);
   Update();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, DLP_OBJ);
   ChartRedraw();
  }

void OnTimer()
  {
   Update();
  }

int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   return rates_total;
  }
//+------------------------------------------------------------------+
