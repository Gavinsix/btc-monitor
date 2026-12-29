#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
欧易 BTC-USDT 永续合约异动监控 -> Telegram 推送
在能直连欧易的电脑上运行（你的电脑有 Clash，最稳）。
只用公开行情接口，不需要欧易 API 密钥，不碰账户。

监控项（阈值在 config.json 里改）：
1. 价格异动：1分钟 / 5分钟涨跌幅达标
2. 持仓量异动：5分钟 / 15分钟变化达标，并判断价格+持仓量组合
3. 资金费率极端：绝对值达标
4. 大额爆仓：单笔达标，或5分钟累计爆仓达标（分多空）
5. 关键价位突破/跌破：config 里填价位
每类有冷却时间，避免刷屏。Telegram 里发 /status 看当前状态，/price 看价格。
"""
import asyncio, json, time, os, sys
from collections import deque
import urllib.request

try:
    import websockets
except ImportError:
    print("缺少 websockets 库，请先运行: pip install websockets")
    sys.exit(1)

BASE = os.path.dirname(os.path.abspath(__file__))
CFG_PATH = os.path.join(BASE, "config-vm.json")

DEFAULTS = {
    "telegram_bot_token": "在这里填BotFather给你的token",
    "telegram_chat_id": "在这里填你的chat_id",
    "inst_id": "BTC-USDT-SWAP",
    "price_move_1m_pct": 0.4,
    "price_move_5m_pct": 1.0,
    "oi_change_5m_pct": 1.0,
    "oi_change_15m_pct": 2.0,
    "funding_warn_pct": 0.05,
    "funding_extreme_pct": 0.10,
    "liquidation_single_usd": 500000,
    "liquidation_5m_total_usd": 5000000,
    "key_levels": [45000, 48000, 50000],
    "cooldown_sec": {"price": 300, "oi": 600, "funding": 3600, "liquidation": 300, "level": 1800},
    "quiet_hours": None,
}

def load_cfg():
    cfg = dict(DEFAULTS)
    if os.path.exists(CFG_PATH):
        with open(CFG_PATH, encoding="utf-8") as f:
            cfg.update(json.load(f))
    else:
        with open(CFG_PATH, "w", encoding="utf-8") as f:
            json.dump(cfg, f, ensure_ascii=False, indent=2)
        print(f"已生成配置文件 {CFG_PATH}，请填好 token 和 chat_id 后重新运行。")
        sys.exit(0)
    if "在这里填" in str(cfg["telegram_chat_id"]):
        print("请先在 config.json 里填好 telegram_bot_token 和 telegram_chat_id。")
        sys.exit(0)
    return cfg

CFG = load_cfg()
TOKEN = CFG["telegram_bot_token"]
CHAT_ID = str(CFG["telegram_chat_id"])
INST = CFG["inst_id"]

sys.path.insert(0, "/home/hatch/workspace/custom-connectors/custom.telegram/bin")
from tg_send import send as _tg_send_impl
def tg_send(text):
    try:
        r=_tg_send_impl(CHAT_ID, text)
        return bool(r.get("ok"))
    except Exception as e:
        print("TG发送失败:", e, flush=True)
        return False

def tg_get_updates(offset):
    url = f"https://api.telegram.org/bot{TOKEN}/getUpdates?timeout=5&offset={offset}"
    try:
        with urllib.request.urlopen(url, timeout=10) as r:
            return json.loads(r.read()).get("result", [])
    except Exception:
        return []

class State:
    def __init__(self):
        self.price = None
        self.prices = deque()   # (ts, price)
        self.oi = None          # 以币计持仓量
        self.ois = deque()      # (ts, oi)
        self.funding = None
        self.liquidations = deque()  # (ts, side, usd)
        self.last_alert = {}
        self.level_side = {}    # level -> 'above'/'below'

    def cooldown_ok(self, kind):
        cd = CFG["cooldown_sec"].get(kind, 300)
        now = time.time()
        if now - self.last_alert.get(kind, 0) >= cd:
            self.last_alert[kind] = now
            return True
        return False

    def price_ago(self, sec):
        now = time.time()
        target = now - sec
        best = None
        for ts, p in self.prices:
            if ts <= target:
                best = p
            else:
                break
        return best

    def oi_ago(self, sec):
        now = time.time()
        target = now - sec
        best = None
        for ts, v in self.ois:
            if ts <= target:
                best = v
            else:
                break
        return best

S = State()

def combo_text(price_chg, oi_chg):
    if price_chg > 0 and oi_chg > 0: return "价涨+持仓涨：新多进场"
    if price_chg > 0 and oi_chg < 0: return "价涨+持仓跌：空头回补"
    if price_chg < 0 and oi_chg > 0: return "价跌+持仓涨：新空进场"
    if price_chg < 0 and oi_chg < 0: return "价跌+持仓跌：多头平仓"
    return ""

def check_price():
    if S.price is None: return
    for sec, thr, label in [(60, CFG["price_move_1m_pct"], "1分钟"),
                            (300, CFG["price_move_5m_pct"], "5分钟")]:
        old = S.price_ago(sec)
        if old:
            chg = (S.price - old) / old * 100
            if abs(chg) >= thr and S.cooldown_ok("price"):
                arrow = "📈" if chg > 0 else "📉"
                tg_send(f"{arrow} BTC {label}异动 {chg:+.2f}%\n"
                        f"{old:,.0f} → {S.price:,.0f} 美元\n"
                        f"持仓量 {S.oi:,.0f} 枚" if S.oi else
                        f"{arrow} BTC {label}异动 {chg:+.2f}%\n{old:,.0f} → {S.price:,.0f} 美元")

def check_oi():
    if S.oi is None or S.price is None: return
    for sec, thr, label in [(300, CFG["oi_change_5m_pct"], "5分钟"),
                            (900, CFG["oi_change_15m_pct"], "15分钟")]:
        old = S.oi_ago(sec)
        old_p = S.price_ago(sec)
        if old and old_p:
            chg = (S.oi - old) / old * 100
            p_chg = (S.price - old_p) / old_p * 100
            if abs(chg) >= thr and S.cooldown_ok("oi"):
                tg_send(f"⚡ 持仓量{label}异动 {chg:+.2f}%\n"
                        f"{old:,.0f} → {S.oi:,.0f} 枚\n"
                        f"同期价格 {p_chg:+.2f}%，现价 {S.price:,.0f} 美元\n"
                        f"{combo_text(p_chg, chg)}")

def check_funding():
    if S.funding is None: return
    pct = S.funding * 100
    if abs(pct) >= CFG["funding_warn_pct"] and S.cooldown_ok("funding"):
        level = "极端" if abs(pct) >= CFG["funding_extreme_pct"] else "偏高"
        side = "多头拥挤，多头付费" if pct > 0 else "空头拥挤，空头付费"
        tg_send(f"🌡 资金费率{level}：{pct:+.4f}%/8小时\n{side}\n现价 {S.price:,.0f} 美元" if S.price else
                f"🌡 资金费率{level}：{pct:+.4f}%/8小时\n{side}")

def check_levels():
    if S.price is None: return
    for lv in CFG["key_levels"]:
        side = "above" if S.price >= lv else "below"
        prev = S.level_side.get(lv)
        S.level_side[lv] = side
        if prev and prev != side and S.cooldown_ok("level"):
            word = "突破" if side == "above" else "跌破"
            tg_send(f"🎯 BTC {word}关键位 {lv:,} 美元\n现价 {S.price:,.0f} 美元")

def on_liquidation(inst, side, sz, price):
    # 欧易爆仓推送：side=buy 表示空头被爆（买入平仓），sell 表示多头被爆
    # sz 单位为张，BTC 永续 1张=0.01 BTC
    usd = sz * 0.01 * price
    who = "空头爆仓" if side == "buy" else "多头爆仓"
    now = time.time()
    S.liquidations.append((now, who, usd))
    while S.liquidations and S.liquidations[0][0] < now - 300:
        S.liquidations.popleft()
    if usd >= CFG["liquidation_single_usd"]:
        tg_send(f"💥 大额{who} 约 {usd/10000:,.0f} 万美元\n成交价 {price:,.0f} 美元")
        return
    total_long = sum(u for _, w, u in S.liquidations if w == "多头爆仓")
    total_short = sum(u for _, w, u in S.liquidations if w == "空头爆仓")
    if max(total_long, total_short) >= CFG["liquidation_5m_total_usd"] and S.cooldown_ok("liquidation"):
        tg_send(f"💥 5分钟爆仓集中\n多头爆 {total_long/10000:,.0f} 万美元，空头爆 {total_short/10000:,.0f} 万美元\n现价 {S.price:,.0f} 美元" if S.price else
                f"💥 5分钟爆仓集中\n多头爆 {total_long/10000:,.0f} 万美元，空头爆 {total_short/10000:,.0f} 万美元")

async def ws_loop():
    uri = "wss://ws.okx.com/ws/v5/public"
    args = [
        {"channel": "tickers", "instId": INST},
        {"channel": "open-interest", "instId": INST},
        {"channel": "funding-rate", "instId": INST},
        {"channel": "liquidation-orders", "instType": "SWAP"},
    ]
    while True:
        try:
            async with websockets.connect(uri, ping_interval=20) as ws:
                await ws.send(json.dumps({"op": "subscribe", "args": args}))
                print("已连接欧易行情推送")
                tg_send("✅ 欧易BTC永续监控已在Claude电脑上启动，24小时运行")
                async for raw in ws:
                    msg = json.loads(raw)
                    data = msg.get("data") or []
                    ch = (msg.get("arg") or {}).get("channel")
                    now = time.time()
                    for d in data:
                        if ch == "tickers":
                            if int(now) % 30 == 0:
                                try:
                                    with open(os.path.join(BASE,"status.json"),"w") as f:
                                        json.dump({"ts":now,"price":S.price,"oi":S.oi,"funding":S.funding},f)
                                except Exception: pass
                            S.price = float(d["last"])
                            S.prices.append((now, S.price))
                            while S.prices and S.prices[0][0] < now - 1200:
                                S.prices.popleft()
                            check_price(); check_levels()
                        elif ch == "open-interest":
                            S.oi = float(d["oiCcy"])  # 以币计
                            S.ois.append((now, S.oi))
                            while S.ois and S.ois[0][0] < now - 1800:
                                S.ois.popleft()
                            check_oi()
                        elif ch == "funding-rate":
                            S.funding = float(d["fundingRate"])
                            check_funding()
                        elif ch == "liquidation-orders":
                            for det in d.get("details", []):
                                if d.get("instId") == INST:
                                    on_liquidation(d["instId"], det["side"],
                                                   float(det["sz"]), float(det["bkPx"]))
        except Exception as e:
            print("连接断开，5秒后重连:", e)
            await asyncio.sleep(5)

async def cmd_loop():
    offset = 0
    while True:
        updates = await asyncio.to_thread(tg_get_updates, offset)
        for u in updates:
            offset = u["update_id"] + 1
            text = ((u.get("message") or {}).get("text") or "").strip()
            if text == "/status":
                tg_send(f"BTC现价 {S.price:,.0f} 美元\n持仓量 {S.oi:,.0f} 枚\n资金费率 {S.funding*100:+.4f}%/8小时"
                        if S.price and S.oi and S.funding is not None else "数据还没进来，稍等几秒")
            elif text == "/price" and S.price:
                tg_send(f"BTC {S.price:,.0f} 美元")
        await asyncio.sleep(2)

async def main():
    await ws_loop()

if __name__ == "__main__":
    asyncio.run(main())
