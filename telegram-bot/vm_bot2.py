#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
欧易 BTC-USDT 永续全异动监控 v2 -> Telegram
云电脑运行，欧易 ws 443 端口；技术指标历史K线用币安现货公开数据接口（data-api.binance.vision）。
只用公开数据，不碰账户。阈值在 config-vm.json。
"""
import asyncio, json, time, os, sys, math, urllib.request
from collections import deque
import websockets

BASE = os.path.dirname(os.path.abspath(__file__))
CFG_PATH = os.path.join(BASE, "config-vm.json")
sys.path.insert(0, "/home/hatch/workspace/custom-connectors/custom.telegram/bin")
from tg_send import send as _tg_send

DEFAULTS = {
    "telegram_chat_id": "你的Telegram聊天ID",
    "inst_id": "BTC-USDT-SWAP",
    "price_move_1m_pct": 0.25, "price_move_5m_pct": 0.6, "price_move_15m_pct": 1.0,
    "oi_change_5m_pct": 0.6, "oi_change_15m_pct": 1.2,
    "funding_warn_pct": 0.03, "funding_extreme_pct": 0.07,
    "liquidation_single_usd": 200000, "liquidation_5m_total_usd": 2000000,
    "key_levels": [45000, 48000, 50000],
    "big_trade_usd": 300000,
    "cvd_5m_btc": 40, "cvd_15m_btc": 80,
    "buy_ratio_high": 65, "buy_ratio_low": 35, "buy_ratio_min_vol_btc": 30,
    "book_ratio_high": 2.5, "book_ratio_low": 0.4,
    "premium_pct": 0.05,
    "volume_spike_mult": 2.5,
    "cooldown_sec": {"price":300,"oi":600,"funding":3600,"liquidation":300,"level":1800,
                     "big_trade":180,"cvd":600,"book":600,"premium":1800,"indicator":1800,
                     "squeeze":7200},
}
CFG = dict(DEFAULTS)
if os.path.exists(CFG_PATH):
    with open(CFG_PATH, encoding="utf-8") as f:
        CFG.update(json.load(f))
CHAT_ID = str(CFG["telegram_chat_id"])
INST = CFG["inst_id"]
CD = CFG["cooldown_sec"]

def tg(text):
    try:
        r = _tg_send(CHAT_ID, text)
        ok = bool(r.get("ok"))
        print("TG发送", "ok" if ok else r, flush=True)
        return ok
    except Exception as e:
        print("TG发送失败:", e, flush=True)
        return False

# ---------- 指标计算 ----------
def ema_series(vals, n):
    if len(vals) < n: return []
    k = 2/(n+1); out = [sum(vals[:n])/n]
    for v in vals[n:]:
        out.append(v*k + out[-1]*(1-k))
    return out

def rsi(vals, n=14):
    if len(vals) < n+1: return None
    gains = losses = 0.0
    for i in range(1, n+1):
        d = vals[i]-vals[i-1]
        gains += max(d,0); losses += max(-d,0)
    ag, al = gains/n, losses/n
    for i in range(n+1, len(vals)):
        d = vals[i]-vals[i-1]
        ag = (ag*(n-1)+max(d,0))/n; al = (al*(n-1)+max(-d,0))/n
    if al == 0: return 100.0
    return 100 - 100/(1+ag/al)

def macd(vals):
    if len(vals) < 35: return None
    e12, e26 = ema_series(vals,12), ema_series(vals,26)
    dif = [a-b for a,b in zip(e12[-len(e26):], e26)]
    dea = ema_series(dif, 9)
    if not dea: return None
    return dif[-1], dea[-1], (dif[-1]-dea[-1])*2, dif[-2] if len(dif)>1 else dif[-1], dea[-2] if len(dea)>1 else dea[-1]

def boll(vals, n=20, mult=2):
    if len(vals) < n: return None
    w = vals[-n:]; m = sum(w)/n
    sd = math.sqrt(sum((x-m)**2 for x in w)/n)
    return m+mult*sd, m, m-mult*sd, (4*sd/m*100 if m else 0)

def atr(candles, n=14):
    if len(candles) < n+1: return None
    trs = []
    for i in range(1, len(candles)):
        h,l,pc = candles[i][2], candles[i][3], candles[i-1][4]
        trs.append(max(h-l, abs(h-pc), abs(l-pc)))
    a = sum(trs[:n])/n
    for t in trs[n:]:
        a = (a*(n-1)+t)/n
    return a

# ---------- 状态 ----------
class S:
    price=None; open24=None; high24=None; low24=None
    oi=None; funding=None; mark=None; index=None
    prices=deque(); ois=deque()
    trades=deque()        # (ts, side, btc)
    liqs=deque()          # (ts, who, usd)
    book_ratio=None; bid_usd=None; ask_usd=None
    ind={}                # 指标快照
    last_alert={}
    level_side={}
    prev={}               # 指标穿越检测

    @classmethod
    def cd(cls, kind):
        now=time.time()
        if now-cls.last_alert.get(kind,0) >= CD.get(kind,300):
            cls.last_alert[kind]=now; return True
        return False

def ago(dq, sec):
    target=time.time()-sec; best=None
    for ts,v in dq:
        if ts<=target: best=v
        else: break
    return best

def chg_pct(dq, sec, cur):
    old=ago(dq,sec)
    return (cur-old)/old*100 if old and cur else None

def cvd(sec):
    now=time.time(); buy=sell=0.0
    for ts,side,btc in S.trades:
        if ts>=now-sec:
            if side=="buy": buy+=btc
            else: sell+=btc
    return buy-sell, buy, sell

def fmt(v, nd=2, suffix=""):
    return f"{v:,.{nd}f}{suffix}" if v is not None else "—"


def liq_5m():
    now=time.time()
    tl=sum(u for ts,w,u in S.liqs if ts>=now-300 and w=="多头爆仓")
    ts_=sum(u for ts,w,u in S.liqs if ts>=now-300 and w=="空头爆仓")
    return tl,ts_

def oi_relation(sec,label,pchg):
    """同窗口量价关系：OI变化% + 四种组合定性。"""
    oi=chg_pct(S.ois,sec,S.oi)
    if oi is None or pchg is None: return "OI数据不足，量价关系待确认"
    if abs(oi)<0.1: return f"OI {label}{oi:+.2f}%，基本没变，存量资金博弈"
    combo=("价涨量增，新多进场" if pchg>0 and oi>0 else "价涨量减，空头回补" if pchg>0 else
           "价跌量增，新空进场" if oi>0 else "价跌量减，多头平仓")
    return f"OI {label}{oi:+.2f}%，{combo}"

def flow_cause(sec=300,label="5分钟",pchg=None):
    """量价关系打头，再结合订单流/爆仓，给一句话原因。"""
    if pchg is None: pchg=chg_pct(S.prices,sec,S.price)
    c5,buy,sell=cvd(300); tl,ts_=liq_5m()
    parts=[oi_relation(sec,label,pchg)]
    if c5>=15: parts.append(f"主动买盘涌入，CVD 5分钟净买+{c5:.0f}枚")
    elif c5<=-15: parts.append(f"主动卖盘涌入，CVD 5分钟净卖{c5:.0f}枚")
    if ts_>=100000: parts.append(f"空头爆仓{ts_/10000:.0f}万美元助推")
    if tl>=100000: parts.append(f"多头爆仓{tl/10000:.0f}万美元助推")
    return "；".join(parts[:3])

def alert(bias, kind, core, reason):
    icon={"偏多":"🟢⬆️","偏空":"🔴⬇️"}.get(bias,"🟡⚠️")
    tg(f"{icon} {kind}\n{core}\n原因：{reason}")

# ---------- 异动检查 ----------
def check_price():
    if not S.price: return
    for sec,thr,label in [(60,CFG["price_move_1m_pct"],"1分钟"),
                          (300,CFG["price_move_5m_pct"],"5分钟"),
                          (900,CFG["price_move_15m_pct"],"15分钟")]:
        c=chg_pct(S.prices,sec,S.price); old=ago(S.prices,sec)
        if c is not None and abs(c)>=thr and S.cd("price"):
            alert("偏多" if c>0 else "偏空","价格异动",
                  f"BTC {label}{'涨' if c>0 else '跌'}{abs(c):.2f}%，{old:,.0f}→{S.price:,.0f}美元",
                  flow_cause(sec,label,c))
            return

def check_oi():
    if not S.oi or not S.price: return
    for sec,thr,label in [(300,CFG["oi_change_5m_pct"],"5分钟"),
                          (900,CFG["oi_change_15m_pct"],"15分钟")]:
        c=chg_pct(S.ois,sec,S.oi); p=chg_pct(S.prices,sec,S.price)
        if c is not None and abs(c)>=thr and S.cd("oi"):
            if p is not None and p>0 and c>0: bias,combo="偏多","价涨+持仓涨，新多进场"
            elif p is not None and p>0: bias,combo="偏多","价涨+持仓跌，空头回补（涨势燃料有限）"
            elif c>0: bias,combo="偏空","价跌+持仓涨，新空进场"
            else: bias,combo="偏空","价跌+持仓跌，多头平仓离场"
            alert(bias,"持仓量异动",
                  f"持仓量{label}{'增' if c>0 else '减'}{abs(c):.2f}%至{S.oi:,.0f}枚，同期价格{fmt(p,2,'%')}",
                  combo)
            return

def check_funding():
    if S.funding is None: return
    pct=S.funding*100
    if abs(pct)>=CFG["funding_warn_pct"] and S.cd("funding"):
        level="极端" if abs(pct)>=CFG["funding_extreme_pct"] else "偏高"
        if pct>0:
            alert("提示","资金费率"+level,
                  f"费率{pct:+.4f}%/8小时，现价{fmt(S.price,0)}美元",
                  "多头拥挤在付费，防多头踩踏回落，偏空风险")
        else:
            alert("提示","资金费率"+level,
                  f"费率{pct:+.4f}%/8小时，现价{fmt(S.price,0)}美元",
                  "空头拥挤在付费，防轧空反弹，偏多风险")

def check_levels():
    if not S.price: return
    for lv in CFG["key_levels"]:
        side="above" if S.price>=lv else "below"
        prev=S.level_side.get(lv); S.level_side[lv]=side
        if prev and prev!=side and S.cd("level"):
            up=side=="above"
            alert("偏多" if up else "偏空","关键位"+("突破" if up else "跌破"),
                  f"BTC {'站上' if up else '跌破'}{lv:,}美元，现价{S.price:,.0f}美元",
                  flow_cause()+("，站稳才算有效" if up else "，收不回则弱势延续"))

def on_trade(side, sz_contracts, price):
    btc=sz_contracts*0.01; usd=btc*price; now=time.time()
    S.trades.append((now,side,btc))
    while S.trades and S.trades[0][0]<now-1800: S.trades.popleft()
    if usd>=CFG["big_trade_usd"] and S.cd("big_trade"):
        buy=side=="buy"
        alert("偏多" if buy else "偏空","大单"+("买入" if buy else "卖出"),
              f"{'主动买入' if buy else '主动卖出'}{btc:.1f}枚，约{usd/10000:.0f}万美元，价{price:,.0f}美元",
              "大资金市价扫单，"+("买盘强势" if buy else "卖盘强势")+"，看后续有无跟单")

def check_cvd():
    c5,buy,sell=cvd(300); c15,_,_=cvd(900)
    if (abs(c5)>=CFG["cvd_5m_btc"] or abs(c15)>=CFG["cvd_15m_btc"]) and S.cd("cvd"):
        alert("偏多" if c5>0 else "偏空","CVD异动",
              f"CVD 5分钟{c5:+.0f}枚，15分钟{c15:+.0f}枚，现价{fmt(S.price,0)}美元",
              "主动买盘持续占优，买方在市价吃单" if c5>0 else "主动卖盘持续占优，卖方在市价砸单")
        return
    tot=buy+sell
    if tot>=CFG["buy_ratio_min_vol_btc"]:
        br=buy/tot*100
        if (br>=CFG["buy_ratio_high"] or br<=CFG["buy_ratio_low"]) and S.cd("cvd"):
            alert("偏多" if br>=50 else "偏空","主动买卖比异动",
                  f"5分钟主动买占{br:.0f}%（成交{tot:.0f}枚），现价{fmt(S.price,0)}美元",
                  "市价单以买入为主，短线买方主导" if br>=50 else "市价单以卖出为主，短线卖方主导")

def check_book():
    if S.book_ratio and (S.book_ratio>=CFG["book_ratio_high"] or S.book_ratio<=CFG["book_ratio_low"]) and S.cd("book"):
        if S.book_ratio>=CFG["book_ratio_high"]:
            alert("偏多","订单簿失衡",
                  f"买卖盘比{S.book_ratio:.2f}，买盘约{S.bid_usd/10000:.0f}万/卖盘约{S.ask_usd/10000:.0f}万美元（前5档）",
                  "下方买盘墙厚，支撑强，但也可能是挂单诱多")
        else:
            alert("偏空","订单簿失衡",
                  f"买卖盘比{S.book_ratio:.2f}，买盘约{S.bid_usd/10000:.0f}万/卖盘约{S.ask_usd/10000:.0f}万美元（前5档）",
                  "上方卖盘墙厚，阻力强，但也可能是挂单诱空")

def check_premium():
    if S.mark and S.index:
        prem=(S.mark-S.index)/S.index*100
        if abs(prem)>=CFG["premium_pct"] and S.cd("premium"):
            alert("偏多" if prem>0 else "偏空","标记价溢价异动",
                  f"溢价{prem:+.3f}%，标记价{S.mark:,.0f}/指数{S.index:,.0f}美元",
                  "合约比现货贵，多头激进追价" if prem>0 else "合约比现货便宜，空头激进砸价")

def on_liq(side, sz, price):
    usd=sz*0.01*price; who="空头爆仓" if side=="buy" else "多头爆仓"; now=time.time()
    S.liqs.append((now,who,usd))
    while S.liqs and S.liqs[0][0]<now-1800: S.liqs.popleft()
    if usd>=CFG["liquidation_single_usd"]:
        short=who=="空头爆仓"
        alert("偏多" if short else "偏空","大额"+who,
              f"单笔约{usd/10000:.0f}万美元，价{price:,.0f}美元",
              "空头被迫买回平仓，助涨，防连锁轧空" if short else "多头被迫卖出平仓，助跌，防连锁踩踏")
        return
    tl,ts_=liq_5m()
    if max(tl,ts_)>=CFG["liquidation_5m_total_usd"] and S.cd("liquidation"):
        short=ts_>tl
        alert("偏多" if short else "偏空","爆仓集中",
              f"5分钟多头爆{tl/10000:.0f}万/空头爆{ts_/10000:.0f}万美元，现价{fmt(S.price,0)}美元",
              "空头连锁爆仓买回，短线逼空" if short else "多头连锁爆仓卖出，短线踩踏")

def check_indicators():
    ind=S.ind; p=S.prev
    def cross(key, val, thr, up, dn):
        # up/dn: (bias,kind,core,reason)
        if val is None: return
        old=p.get(key)
        if old is not None:
            if old<thr<=val and S.cd("indicator"): alert(*up)
            elif old>thr>=val and S.cd("indicator"): alert(*dn)
        p[key]=val
    for tf in ("5m","15m"):
        cross(f"rsi{tf}", ind.get(f"rsi{tf}"), 70,
              ("提示",f"RSI({tf})过热",f"RSI上穿70，现价{fmt(S.price,0)}美元","短线涨过头，防回落，偏空风险"),
              ("中性",f"RSI({tf})降温",f"RSI回落至70下方，现价{fmt(S.price,0)}美元","过热解除，动能转弱"))
        cross(f"rsi{tf}30", ind.get(f"rsi{tf}"), 30,
              ("中性",f"RSI({tf})回暖",f"RSI回升至30上方，现价{fmt(S.price,0)}美元","超卖解除，有反弹修复迹象"),
              ("提示",f"RSI({tf})超卖",f"RSI下穿30，现价{fmt(S.price,0)}美元","短线跌过头，防反弹，偏多风险"))
    if ind.get("macd_dif") is not None:
        diff=ind["macd_dif"]-ind["macd_dea"]; old=p.get("macd_diff")
        if old is not None and old<=0<diff and S.cd("indicator"):
            alert("偏多","MACD金叉(15m)",f"现价{fmt(S.price,0)}美元","短线动能由空转多")
        elif old is not None and old>=0>diff and S.cd("indicator"):
            alert("偏空","MACD死叉(15m)",f"现价{fmt(S.price,0)}美元","短线动能由多转空")
        p["macd_diff"]=diff
    if ind.get("ema20_15m") and ind.get("ema50_15m"):
        diff=ind["ema20_15m"]-ind["ema50_15m"]; old=p.get("ema_diff")
        if old is not None and old<=0<diff and S.cd("indicator"):
            alert("偏多","EMA金叉(15m)",f"EMA20上穿EMA50，现价{fmt(S.price,0)}美元","短线趋势转多")
        elif old is not None and old>=0>diff and S.cd("indicator"):
            alert("偏空","EMA死叉(15m)",f"EMA20下穿EMA50，现价{fmt(S.price,0)}美元","短线趋势转空")
        p["ema_diff"]=diff
    if S.price and ind.get("boll_up"):
        state="above" if S.price>ind["boll_up"] else "below" if S.price<ind["boll_low"] else "in"
        old=p.get("boll_state")
        if old and old!=state and state!="in" and S.cd("indicator"):
            if state=="above":
                alert("偏多","布林突破(5m)",f"价格冲出上轨{ind['boll_up']:,.0f}美元，现价{S.price:,.0f}美元",
                      "短线强势，但冲出轨道也容易回抽，"+flow_cause())
            else:
                alert("偏空","布林下破(5m)",f"价格跌破下轨{ind['boll_low']:,.0f}美元，现价{S.price:,.0f}美元",
                      "短线弱势，但跌出轨道也容易反抽，"+flow_cause())
        p["boll_state"]=state
    bw=ind.get("boll_bw_pctile")
    if bw is not None and bw<=10 and S.cd("squeeze"):
        alert("中性","布林收窄蓄势",
              f"带宽收窄至近100根最低{bw:.0f}%分位，现价{fmt(S.price,0)}美元",
              "波动压到极低，防突然变盘，方向等突破确认")
    if ind.get("vol_ratio") and ind["vol_ratio"]>=CFG["volume_spike_mult"] and S.cd("indicator"):
        p5=chg_pct(S.prices,300,S.price) or 0
        alert("偏多" if p5>=0 else "偏空","成交量异动",
              f"5分钟成交量放大至均量{ind['vol_ratio']:.1f}倍，同期价格{p5:+.2f}%",
              flow_cause())

# ---------- 币安现货K线指标刷新 ----------
def fetch_json(url):
    # 服务进程内 urllib 经代理会被断开，改用 curl 子进程（实测可通）
    import subprocess
    last=None
    for i in range(3):
        try:
            out=subprocess.run(["curl","-s","-m","15","-A","Mozilla/5.0",url],
                               capture_output=True, timeout=20)
            if out.returncode==0 and out.stdout:
                return json.loads(out.stdout)
            last=RuntimeError(f"curl rc={out.returncode} {out.stderr[:100]}")
        except Exception as e:
            last=e
        time.sleep(2*(i+1))
    raise last

def fetch_candles(interval, limit=200):
    # 币安现货公开数据接口（合约接口fapi有地区限制）；现货与永续价差几美元，指标够用
    url=(f"https://data-api.binance.vision/api/v3/klines?symbol=BTCUSDT"
         f"&interval={interval}&limit={limit}")
    data=fetch_json(url) or []
    return [[float(x) for x in row[:7]] for row in data]  # ts,o,h,l,c,volBtc,closeTs

def refresh_indicators():
    c5=fetch_candles("5m"); c15=fetch_candles("15m"); c1h=fetch_candles("1h")
    ind={}
    if c5:
        closes=[c[4] for c in c5]
        ind["rsi5m"]=rsi(closes)
        b=boll(closes)
        if b: ind["boll_up"],ind["boll_mid"],ind["boll_low"],ind["boll_bw"]=b
        # 带宽分位
        bws=[]
        for i in range(20,len(closes)+1):
            bb=boll(closes[:i])
            if bb: bws.append(bb[3])
        if len(bws)>=50:
            cur=bws[-1]; ind["boll_bw_pctile"]=sum(1 for x in bws[-100:] if x<=cur)/len(bws[-100:])*100
        vols=[c[5] for c in c5]
        if len(vols)>=22:
            # 用上一根已收完的K线量比均量（当前根未收完量偏小会失真）
            ind["vol_ratio"]=vols[-2]/(sum(vols[-22:-2])/20)
        # 当日VWAP（UTC日）
        today=time.gmtime().tm_yday
        num=den=0.0
        for c in c5:
            if time.gmtime(c[0]/1000).tm_yday==today:
                tp=(c[2]+c[3]+c[4])/3; num+=tp*c[5]; den+=c[5]
        if den: ind["vwap"]=num/den
    if c15:
        closes=[c[4] for c in c15]
        ind["rsi15m"]=rsi(closes)
        e20,e50=ema_series(closes,20),ema_series(closes,50)
        if e20: ind["ema20_15m"]=e20[-1]
        if e50: ind["ema50_15m"]=e50[-1]
        m=macd(closes)
        if m: ind["macd_dif"],ind["macd_dea"],ind["macd_hist"]=m[0],m[1],m[2]
        ind["atr15m"]=atr(c15)
    if c1h:
        e200=ema_series([c[4] for c in c1h],200)
        if e200: ind["ema200_1h"]=e200[-1]
    S.ind=ind

async def indicator_loop():
    n=0
    while True:
        try:
            await asyncio.to_thread(refresh_indicators)
            check_indicators()
            print("指标刷新", {k:(round(v,2) if isinstance(v,(int,float)) else v) for k,v in S.ind.items()}, flush=True)
        except Exception as e:
            print("指标刷新失败:", e, flush=True)
        n+=1
        await asyncio.sleep(60)

# ---------- 欧易 ws ----------
async def ws_public():
    uri="wss://ws.okx.com/ws/v5/public"
    args=[{"channel":"tickers","instId":INST},
          {"channel":"open-interest","instId":INST},
          {"channel":"funding-rate","instId":INST},
          {"channel":"liquidation-orders","instType":"SWAP"},
          {"channel":"trades","instId":INST},
          {"channel":"books5","instId":INST},
          {"channel":"mark-price","instId":INST},
          {"channel":"index-tickers","instId":"BTC-USD"}]
    while True:
        try:
            async with websockets.connect(uri, ping_interval=20) as ws:
                await ws.send(json.dumps({"op":"subscribe","args":args}))
                print("已连接欧易public推送", flush=True)
                async for raw in ws:
                    msg=json.loads(raw); data=msg.get("data") or []
                    ch=(msg.get("arg") or {}).get("channel"); now=time.time()
                    for d in data:
                        if ch=="tickers":
                            S.price=float(d["last"]); S.open24=float(d["open24h"])
                            S.high24=float(d["high24h"]); S.low24=float(d["low24h"])
                            S.prices.append((now,S.price))
                            while S.prices and S.prices[0][0]<now-1800: S.prices.popleft()
                            if now-globals().get("_last_status",0)>=15:
                                globals()["_last_status"]=now
                                try:
                                    with open(os.path.join(BASE,"status.json"),"w") as f:
                                        json.dump({"ts":now,"price":S.price,"oi":S.oi,"funding":S.funding},f)
                                except Exception: pass
                            check_price(); check_levels()
                        elif ch=="open-interest":
                            S.oi=float(d["oiCcy"]); S.ois.append((now,S.oi))
                            while S.ois and S.ois[0][0]<now-1800: S.ois.popleft()
                            check_oi()
                        elif ch=="funding-rate":
                            S.funding=float(d["fundingRate"]); check_funding()
                        elif ch=="liquidation-orders":
                            if d.get("instId")==INST:
                                for det in d.get("details",[]):
                                    on_liq(det["side"], float(det["sz"]), float(det["bkPx"]))
                        elif ch=="trades":
                            on_trade(d["side"], float(d["sz"]), float(d["px"]))
                            check_cvd()
                        elif ch=="books5":
                            bids=d.get("bids") or []; asks=d.get("asks") or []
                            if bids and asks and S.price:
                                S.bid_usd=sum(float(b[1]) for b in bids)*0.01*S.price
                                S.ask_usd=sum(float(a[1]) for a in asks)*0.01*S.price
                                if S.ask_usd>0:
                                    S.book_ratio=S.bid_usd/S.ask_usd; check_book()
                        elif ch=="mark-price":
                            S.mark=float(d["markPx"]); check_premium()
                        elif ch=="index-tickers":
                            S.index=float(d["idxPx"]); check_premium()
        except Exception as e:
            print("public连接断开，5秒重连:", e, flush=True)
            await asyncio.sleep(5)

async def ws_business():
    uri="wss://ws.okx.com/ws/v5/business"
    args=[{"channel":"candle5m","instId":INST},{"channel":"candle15m","instId":INST}]
    while True:
        try:
            async with websockets.connect(uri, ping_interval=20) as ws:
                await ws.send(json.dumps({"op":"subscribe","args":args}))
                print("已连接欧易business K线推送", flush=True)
                async for raw in ws:
                    pass  # K线收盘触发指标刷新由60秒循环覆盖，这里保持连接验通
        except Exception as e:
            print("business连接断开，5秒重连:", e, flush=True)
            await asyncio.sleep(5)

async def main():
    try:
        await asyncio.to_thread(refresh_indicators)
    except Exception as e:
        print("启动指标刷新失败:", e, flush=True)
    # 启动通知限频：云电脑环境变动会频繁重启服务，每次都发会刷屏。
    # 距上次启动通知不足1小时只记日志，不发Telegram。
    _notify_path = os.path.join(BASE, "last_startup_notify.json")
    _last_notify = 0
    try:
        with open(_notify_path, encoding="utf-8") as _f:
            _last_notify = float(json.load(_f).get("ts", 0))
    except Exception:
        pass
    if time.time() - _last_notify >= 3600:
        tg("✅ 欧易BTC异动监控已启动（24小时）\n"
           "监控：价格、持仓量、资金费率、爆仓、大单、CVD、盘口、溢价、关键位、RSI/MACD/EMA/布林/量能\n"
           "推送格式：🟢⬆️/🔴⬇️/🟡⚠️ + 异动 + 原因，一看就明白")
        try:
            with open(_notify_path, "w", encoding="utf-8") as _f:
                json.dump({"ts": time.time()}, _f)
        except Exception:
            pass
    else:
        print("服务重启，距上次启动通知不足1小时，跳过Telegram启动通知", flush=True)
    await asyncio.gather(ws_public(), ws_business(), indicator_loop())

if __name__=="__main__":
    asyncio.run(main())
