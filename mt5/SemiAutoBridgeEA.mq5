//+------------------------------------------------------------------+
//| SemiAutoBridgeEA.mq5                                                 |
//| XAUUSD Live Scanner Auto Bridge                                           |
//| Polls Netlify/Supabase, reads dashboard ON/OFF + RR,              |
//| automatically places market trades from broker live price.        |
//+------------------------------------------------------------------+
#property strict
#property version   "9.00"
#property description "Live scanner auto bridge. Dashboard ON creates live ideas; EA executes from MT5 live broker price."

#include <Trade/Trade.mqh>
CTrade trade;

input string BridgeBaseUrl      = "https://xauusdsemiautomt5bridge.netlify.app";
input string BridgeApiToken     = "020921";
input string SymbolOverride     = "";       // leave blank to use chart symbol
input int    PollSeconds        = 3;
input bool   AutoExecute        = true;
input bool   UseRiskPercent     = false;    // safest default for demo testing: fixed 0.01
input double RiskPercent        = 3.0;
input double FixedLot           = 0.01;
input int    MaxSpreadPoints    = 500;
input int    SlippagePoints     = 50;
input long   MagicNumber        = 270527;
input bool   OneActivePosition  = true;
input bool   PlayAlertSound     = true;
input int    PanelX             = 18;
input int    PanelY             = 28;

string currentId="";
string currentSymbol="";
string currentSide="";
double currentRR=1.0;
double currentStopDistance=5.0;
double currentSL=0,currentTP=0,currentEntry=0;
bool hasIdea=false;
bool dashboardAuto=false;
string lastMessage="Starting...";
string activeBridgeId="";
ulong  activePositionId=0;
string activeSymbol="";

string P_BG="AB_PANEL_BG";
string P_TITLE="AB_TITLE";
string P_STATUS="AB_STATUS";
string P_LINE1="AB_LINE1";
string P_LINE2="AB_LINE2";
string P_LINE3="AB_LINE3";
string P_LINE4="AB_LINE4";
string P_LINE5="AB_LINE5";
string BTN_REJECT="AB_REJECT";
string BTN_CLEAR="AB_CLEAR";

//------------------------- basic helpers -------------------------
string ActiveSymbol(){ return (SymbolOverride=="" ? _Symbol : SymbolOverride); }

string BoolText(bool v){ return v ? "ON" : "OFF"; }

double ClampRR(double rr){
   if(rr<0.5) rr=0.5;
   if(rr>1.1) rr=1.1;
   return NormalizeDouble(rr,1);
}

double ClampStop(double d){
   if(d<0.5) d=0.5;
   if(d>50.0) d=50.0;
   return d;
}

string ExtractString(string src,string key){
   string pat="\""+key+"\":";
   int p=StringFind(src,pat); if(p<0) return "";
   p += StringLen(pat);
   while(p<StringLen(src)){
      ushort c=StringGetCharacter(src,p);
      if(c!=' ' && c!='\t' && c!='\n' && c!='\r') break;
      p++;
   }
   if(p>=StringLen(src)) return "";
   if(StringGetCharacter(src,p)=='\"'){
      p++; int e=StringFind(src,"\"",p); if(e<0) return "";
      return StringSubstr(src,p,e-p);
   }
   int e=p;
   while(e<StringLen(src)){
      ushort c=StringGetCharacter(src,e);
      if(c==',' || c=='}' || c=='\n' || c=='\r') break;
      e++;
   }
   string out=StringSubstr(src,p,e-p);
   StringTrimLeft(out); StringTrimRight(out);
   return out;
}

double ExtractDouble(string src,string key){
   string s=ExtractString(src,key);
   return StringToDouble(s);
}

bool ExtractBool(string src,string key){
   string s=ExtractString(src,key);
   StringToLower(s);
   return (s=="true" || s=="1");
}

string UrlEncode(string s){
   string r="";
   for(int i=0;i<StringLen(s);i++){
      ushort c=StringGetCharacter(s,i);
      if((c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='-'||c=='_'||c=='.') r+=ShortToString(c);
      else r += "%20";
   }
   return r;
}

bool HttpGet(string url,string &response){
   char data[]; ArrayResize(data,0);
   char result[];
   string headers="X-Bridge-Token: "+BridgeApiToken+"\r\n";
   string resultHeaders="";
   ResetLastError();
   int code=WebRequest("GET",url,headers,10000,data,result,resultHeaders);
   if(code<0){
      lastMessage="WebRequest blocked. Add Netlify URL in MT5 Options.";
      Print("WebRequest GET failed. Error ",GetLastError(),". Add URL in Tools > Options > Expert Advisors > Allow WebRequest.");
      return false;
   }
   response=CharArrayToString(result,0,-1,CP_UTF8);
   if(code<200 || code>=300){
      lastMessage="HTTP error "+IntegerToString(code);
      Print("GET HTTP ",code," response: ",response);
      return false;
   }
   return true;
}

bool HttpPost(string path,string body,string &response){
   string url=BridgeBaseUrl+path;
   char data[]; StringToCharArray(body,data,0,WHOLE_ARRAY,CP_UTF8);
   char result[];
   string headers="Content-Type: application/json\r\nX-Bridge-Token: "+BridgeApiToken+"\r\n";
   string resultHeaders="";
   ResetLastError();
   int code=WebRequest("POST",url,headers,10000,data,result,resultHeaders);
   if(code<0){
      lastMessage="POST blocked";
      Print("WebRequest POST failed. Error ",GetLastError());
      return false;
   }
   response=CharArrayToString(result,0,-1,CP_UTF8);
   if(code<200 || code>=300){
      lastMessage="POST HTTP "+IntegerToString(code);
      Print("POST HTTP ",code," response: ",response);
      return false;
   }
   return true;
}

//------------------------- MT5 display -------------------------
void Label(string name,string text,int x,int y,int fs,color col,bool bold=false){
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,fs);
   ObjectSetInteger(0,name,OBJPROP_COLOR,col);
   ObjectSetString(0,name,OBJPROP_FONT,bold ? "Arial Bold" : "Arial");
   ObjectSetString(0,name,OBJPROP_TEXT,text);
}

void Button(string name,string text,int x,int y,int w,int h,color bg){
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,11);
   ObjectSetString(0,name,OBJPROP_FONT,"Arial Bold");
   ObjectSetString(0,name,OBJPROP_TEXT,text);
}

void DrawPanel(){
   if(ObjectFind(0,P_BG)<0) ObjectCreate(0,P_BG,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,P_BG,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,P_BG,OBJPROP_XDISTANCE,PanelX);
   ObjectSetInteger(0,P_BG,OBJPROP_YDISTANCE,PanelY);
   ObjectSetInteger(0,P_BG,OBJPROP_XSIZE,430);
   ObjectSetInteger(0,P_BG,OBJPROP_YSIZE,260);
   ObjectSetInteger(0,P_BG,OBJPROP_BGCOLOR,clrBlack);
   ObjectSetInteger(0,P_BG,OBJPROP_BORDER_COLOR,clrDimGray);

   int x=PanelX+18, y=PanelY+14;
   Label(P_TITLE,"XAUUSD LIVE AUTO BRIDGE",x,y,14,clrWhite,true);
   string autoTxt = "Dashboard Auto: "+BoolText(dashboardAuto)+"  |  EA Auto: "+BoolText(AutoExecute);
   color autoCol = (dashboardAuto && AutoExecute) ? clrLimeGreen : clrTomato;
   Label(P_STATUS,autoTxt,x,y+30,11,autoCol,true);

   if(hasIdea){
      color sideCol = currentSide=="BUY" ? clrLimeGreen : clrTomato;
      Label(P_LINE1,"NEW LIVE TRADE IDEA",x,y+62,13,sideCol,true);
      Label(P_LINE2,"Symbol: "+currentSymbol+"   Side: "+currentSide,x,y+90,11,clrWhite,true);
      Label(P_LINE3,"RR: "+DoubleToString(currentRR,1)+"R   Stop: $"+DoubleToString(currentStopDistance,2),x,y+116,11,clrAqua,false);
      Label(P_LINE4,"Executes from MT5 live Bid/Ask. SL/TP recalculated at entry.",x,y+142,10,clrSilver,false);
      Label(P_LINE5,lastMessage,x,y+166,10,clrKhaki,false);
   } else {
      Label(P_LINE1,"NO ACTIVE IDEA",x,y+62,13,clrSilver,true);
      Label(P_LINE2,"Polling every "+IntegerToString(PollSeconds)+"s on "+ActiveSymbol(),x,y+90,11,clrWhite,false);
      Label(P_LINE3,"RR from dashboard: "+DoubleToString(currentRR,1)+"R",x,y+116,11,clrAqua,false);
      Label(P_LINE4,"When Auto is ON, valid ideas execute automatically.",x,y+142,10,clrSilver,false);
      Label(P_LINE5,lastMessage,x,y+166,10,clrKhaki,false);
   }

   Button(BTN_REJECT,"BLOCK IDEA",PanelX+18,PanelY+212,190,36,clrFireBrick);
   Button(BTN_CLEAR,"CLEAR PANEL",PanelX+222,PanelY+212,190,36,clrSlateGray);
   ChartRedraw();
}

void ClearIdea(){
   hasIdea=false; currentId=""; currentSymbol=""; currentSide="";
   currentSL=0; currentTP=0; currentEntry=0;
   DrawPanel();
}

//------------------------- trade helpers -------------------------
bool HasOpenPositionForSymbol(string sym){
   for(int i=PositionsTotal()-1;i>=0;i--){
      ulong ticket=PositionGetTicket(i);
      if(PositionSelectByTicket(ticket)){
         if(PositionGetString(POSITION_SYMBOL)==sym && PositionGetInteger(POSITION_MAGIC)==MagicNumber) return true;
      }
   }
   return false;
}

double CalcRiskLot(string sym,double sl,double entry){
   if(!UseRiskPercent) return FixedLot;
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney=balance*(RiskPercent/100.0);
   double tickValue=SymbolInfoDouble(sym,SYMBOL_TRADE_TICK_VALUE);
   double tickSize=SymbolInfoDouble(sym,SYMBOL_TRADE_TICK_SIZE);
   double lotStep=SymbolInfoDouble(sym,SYMBOL_VOLUME_STEP);
   double minLot=SymbolInfoDouble(sym,SYMBOL_VOLUME_MIN);
   double maxLot=SymbolInfoDouble(sym,SYMBOL_VOLUME_MAX);
   double dist=MathAbs(entry-sl);
   if(dist<=0 || tickValue<=0 || tickSize<=0) return FixedLot;
   double riskPerLot=(dist/tickSize)*tickValue;
   if(riskPerLot<=0) return FixedLot;
   double lots=riskMoney/riskPerLot;
   lots=MathFloor(lots/lotStep)*lotStep;
   lots=MathMax(minLot,MathMin(maxLot,lots));
   return NormalizeDouble(lots,2);
}

bool SpreadOk(string sym){
   long spread=SymbolInfoInteger(sym,SYMBOL_SPREAD);
   if(MaxSpreadPoints<=0) return true;
   if(spread>MaxSpreadPoints){
      lastMessage="Blocked: spread "+IntegerToString((int)spread)+" > "+IntegerToString(MaxSpreadPoints);
      Alert(lastMessage);
      DrawPanel();
      return false;
   }
   return true;
}

void SendAction(string action,string extra=""){
   if(currentId=="") return;
   string body="{\"id\":\""+currentId+"\",\"action\":\""+action+"\""+extra+"}";
   string response="";
   HttpPost("/.netlify/functions/mt5-action",body,response);
}

bool CalculateLiveStops(string sym,string side,double rr,double stopDist,double &entry,double &sl,double &tp){
   MqlTick tick;
   if(!SymbolInfoTick(sym,tick)) return false;
   int digits=(int)SymbolInfoInteger(sym,SYMBOL_DIGITS);
   if(side=="BUY"){
      entry=tick.ask;
      sl=entry-stopDist;
      tp=entry+(stopDist*rr);
   } else {
      entry=tick.bid;
      sl=entry+stopDist;
      tp=entry-(stopDist*rr);
   }
   entry=NormalizeDouble(entry,digits);
   sl=NormalizeDouble(sl,digits);
   tp=NormalizeDouble(tp,digits);
   return true;
}

void ExecuteTrade(){
   if(!hasIdea) return;

   if(!AutoExecute || !dashboardAuto){
      lastMessage="Idea waiting. Auto is OFF.";
      DrawPanel();
      return;
   }

   string sym=currentSymbol;
   if(sym=="") sym=ActiveSymbol();
   if(!SymbolSelect(sym,true)){ lastMessage="Cannot select symbol "+sym; DrawPanel(); return; }
   if(OneActivePosition && HasOpenPositionForSymbol(sym)){
      lastMessage="Blocked: active bridge position already open.";
      Alert(lastMessage);
      DrawPanel();
      return;
   }
   if(!SpreadOk(sym)) return;

   double entry, sl, tp;
   if(!CalculateLiveStops(sym,currentSide,currentRR,currentStopDistance,entry,sl,tp)){
      lastMessage="No live tick for "+sym;
      DrawPanel();
      return;
   }

   double lots=CalcRiskLot(sym,sl,entry);
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   currentEntry=entry; currentSL=sl; currentTP=tp;
   lastMessage="Executing at live price...";
   DrawPanel();

   SendAction("ACCEPTED");
   SendAction("EXECUTING");

   bool ok=false;
   if(currentSide=="BUY") ok=trade.Buy(lots,sym,0,sl,tp,"AutoBridge "+currentId);
   if(currentSide=="SELL") ok=trade.Sell(lots,sym,0,sl,tp,"AutoBridge "+currentId);

   if(ok){
      ulong ticket=trade.ResultOrder();
      ulong deal=trade.ResultDeal();
      ulong positionId=0;
      if(deal>0 && HistoryDealSelect(deal)){
         positionId=(ulong)HistoryDealGetInteger(deal,DEAL_POSITION_ID);
      }
      if(positionId==0) positionId=ticket;
      double price=trade.ResultPrice();
      activeBridgeId=currentId;
      activePositionId=positionId;
      activeSymbol=sym;
      string extra=",\"ticket\":\""+(string)ticket+"\",\"position_id\":\""+(string)positionId+"\",\"executed_price\":"+DoubleToString(price,(int)SymbolInfoInteger(sym,SYMBOL_DIGITS))+",\"executed_lot\":"+DoubleToString(lots,2);
      SendAction("EXECUTED",extra);
      lastMessage="EXECUTED ticket "+(string)ticket+" lots "+DoubleToString(lots,2);
      if(PlayAlertSound){ Alert("AutoBridge EXECUTED: ",sym," ",currentSide," lots ",lots); PlaySound("ok.wav"); }
      ClearIdea();
   } else {
      string err=trade.ResultRetcodeDescription();
      string extra=",\"error_message\":\""+err+"\"";
      SendAction("ERROR",extra);
      lastMessage="FAILED: "+err;
      Alert("AutoBridge failed: ",err);
      DrawPanel();
   }
}

void RejectTrade(){
   if(!hasIdea){ lastMessage="No active idea to reject."; DrawPanel(); return; }
   SendAction("REJECTED");
   lastMessage="Idea rejected.";
   Alert("Bridge idea rejected.");
   ClearIdea();
}


//------------------------- closed-trade tracking -------------------------
bool PositionStillOpenById(ulong positionId){
   if(positionId==0) return false;
   for(int i=PositionsTotal()-1;i>=0;i--){
      ulong ticket=PositionGetTicket(i);
      if(PositionSelectByTicket(ticket)){
         ulong ident=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
         if(ident==positionId) return true;
      }
   }
   return false;
}

void TrackClosedBridgePosition(){
   if(activeBridgeId=="" || activePositionId==0) return;
   if(PositionStillOpenById(activePositionId)) return;

   datetime to=TimeCurrent();
   datetime from=to-(14*24*60*60);
   if(!HistorySelect(from,to)) return;

   double profit=0.0;
   bool found=false;
   for(int i=HistoryDealsTotal()-1;i>=0;i--){
      ulong dealTicket=HistoryDealGetTicket(i);
      if(dealTicket==0) continue;
      ulong pid=(ulong)HistoryDealGetInteger(dealTicket,DEAL_POSITION_ID);
      if(pid!=activePositionId) continue;
      long entry=HistoryDealGetInteger(dealTicket,DEAL_ENTRY);
      if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY){
         profit += HistoryDealGetDouble(dealTicket,DEAL_PROFIT);
         profit += HistoryDealGetDouble(dealTicket,DEAL_SWAP);
         profit += HistoryDealGetDouble(dealTicket,DEAL_COMMISSION);
         found=true;
      }
   }

   if(found){
      string oldId=currentId;
      currentId=activeBridgeId;
      string action = profit>=0.0 ? "WIN" : "LOSS";
      string extra=",\"position_id\":\""+(string)activePositionId+"\",\"profit\":"+DoubleToString(profit,2);
      SendAction(action,extra);
      lastMessage="Closed trade logged: "+action+" profit "+DoubleToString(profit,2);
      if(PlayAlertSound) Alert("AutoBridge ",action," logged. Profit: ",DoubleToString(profit,2));
      currentId=oldId;
      activeBridgeId=""; activePositionId=0; activeSymbol="";
      DrawPanel();
   }
}

//------------------------- bridge polling -------------------------
void PollBridge(){
   string url=BridgeBaseUrl+"/.netlify/functions/mt5-poll?symbol="+UrlEncode(ActiveSymbol());
   string res="";
   if(!HttpGet(url,res)){ DrawPanel(); return; }

   dashboardAuto = ExtractBool(res,"auto_enabled");
   double rr = ExtractDouble(res,"rr");
   double sd = ExtractDouble(res,"stop_distance");
   if(rr>0) currentRR=ClampRR(rr);
   if(sd>0) currentStopDistance=ClampStop(sd);

   if(StringFind(res,"\"trade\":null")>=0){
      if(!hasIdea) lastMessage="No idea. Auto "+BoolText(dashboardAuto)+".";
      if(!hasIdea) DrawPanel();
      return;
   }

   string id=ExtractString(res,"id");
   if(id=="") { DrawPanel(); return; }

   if(id==currentId && hasIdea){
      DrawPanel();
      return;
   }

   currentId=id;
   currentSymbol=ExtractString(res,"symbol");
   currentSide=ExtractString(res,"side");
   double ideaRR=ExtractDouble(res,"rr");
   if(ideaRR>0) currentRR=ClampRR(ideaRR);
   currentStopDistance=ClampStop(currentStopDistance);
   hasIdea=true;

   lastMessage="Idea received. Auto "+BoolText(dashboardAuto)+".";
   if(PlayAlertSound){ Alert("AutoBridge idea: ",currentSymbol," ",currentSide," RR ",DoubleToString(currentRR,1)); PlaySound("alert.wav"); }
   DrawPanel();

   ExecuteTrade();
}

//------------------------- MT5 events -------------------------
int OnInit(){
   EventSetTimer(MathMax(1,PollSeconds));
   trade.SetExpertMagicNumber(MagicNumber);
   dashboardAuto=false;
   currentRR=1.0;
   currentStopDistance=5.0;
   DrawPanel();
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason){
   EventKillTimer();
   ObjectDelete(0,P_BG); ObjectDelete(0,P_TITLE); ObjectDelete(0,P_STATUS);
   ObjectDelete(0,P_LINE1); ObjectDelete(0,P_LINE2); ObjectDelete(0,P_LINE3); ObjectDelete(0,P_LINE4); ObjectDelete(0,P_LINE5);
   ObjectDelete(0,BTN_REJECT); ObjectDelete(0,BTN_CLEAR);
   Comment("");
}

void OnTimer(){ TrackClosedBridgePosition(); PollBridge(); }

void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam){
   if(id==CHARTEVENT_OBJECT_CLICK){
      if(sparam==BTN_REJECT) RejectTrade();
      if(sparam==BTN_CLEAR) ClearIdea();
   }
}
