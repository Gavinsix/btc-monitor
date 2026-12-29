package com.gavin.btcmonitor;

import android.app.*;
import android.content.*;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.*;
import org.json.*;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;

public class MonitorService extends Service {
    public static volatile double price = 0, change24 = 0, oi = 0, funding = 0;
    public static volatile boolean connected = false, running = false;
    static final String CH_STATUS = "status", CH_ALERT = "alert";
    private WsClient ws;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock wakeLock;
    private int alertId = 1000;
    private long lastStatusUpdate = 0;

    // history: [tsMillis, value]
    private final ArrayDeque<double[]> priceHist = new ArrayDeque<>();
    private final ArrayDeque<double[]> oiHist = new ArrayDeque<>();
    // trades 5m: [ts, signedBtc, absBtc]
    private final ArrayDeque<double[]> trades = new ArrayDeque<>();
    // liquidations 5m: [ts, usd, isLongLiq(1/0)]
    private final ArrayDeque<double[]> liqs = new ArrayDeque<>();
    private final Map<String, Long> cooldownUntil = new HashMap<>();
    private double markPrice = 0, indexPrice = 0, prevPriceForLevel = 0;
    private double bookRatio = 1;
    private volatile boolean destroyed = false;
    private double prevRsi = -1, prevMacdHist = 0; private boolean macdInit = false;
    private double bollUp = 0, bollLow = 0; private boolean wasAboveBoll = false, wasBelowBoll = false;

    @Override public IBinder onBind(Intent i) { return null; }

    @Override public void onCreate() {
        super.onCreate();
        running = true; destroyed = false;
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel st = new NotificationChannel(CH_STATUS, "监控状态", NotificationManager.IMPORTANCE_LOW);
        st.setShowBadge(false);
        nm.createNotificationChannel(st);
        NotificationChannel al = new NotificationChannel(CH_ALERT, "异动提醒", NotificationManager.IMPORTANCE_HIGH);
        al.enableVibration(true);
        al.setVibrationPattern(new long[]{0, 300, 150, 300});
        Uri sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
        al.setSound(sound, new android.media.AudioAttributes.Builder()
            .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION).build());
        nm.createNotificationChannel(al);
        PowerManager pm = getSystemService(PowerManager.class);
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "btcmonitor:lock");
        wakeLock.acquire();
        startForeground(1, statusNotification("连接欧易中…"));
        connectWs();
        handler.postDelayed(this::checkLoop, 2000);
        handler.postDelayed(this::indicatorLoop, 5000);
        handler.postDelayed(this::pingLoop, 20000);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) { return START_STICKY; }

    @Override public void onDestroy() {
        destroyed = true; running = false; connected = false;
        if (ws != null) ws.close();
        handler.removeCallbacksAndMessages(null);
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
        super.onDestroy();
    }

    private Notification statusNotification(String text) {
        Intent open = new Intent(this, MainActivity.class);
        PendingIntent pi = PendingIntent.getActivity(this, 0, open,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this, CH_STATUS)
            .setContentTitle("BTC异动监控")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(pi).setOngoing(true).build();
    }
    private void updateStatus() {
        long now = System.currentTimeMillis();
        if (now - lastStatusUpdate < 3000) return;
        lastStatusUpdate = now;
        String t = price > 0
            ? String.format(Locale.US, "BTC %.0f美元  24h %+.2f%%  %s", price, change24, connected ? "已连接" : "重连中")
            : "连接欧易中…";
        getSystemService(NotificationManager.class).notify(1, statusNotification(t));
    }

    private void connectWs() {
        if (destroyed) return;
        ws = new WsClient("ws.okx.com", "/ws/v5/public", new WsClient.Listener() {
            public void onOpen() {
                connected = true;
                String[] chans = {"tickers","open-interest","funding-rate","liquidation-orders","trades","books5","mark-price","index-tickers"};
                StringBuilder sb = new StringBuilder("{\"op\":\"subscribe\",\"args\":[");
                for (int i = 0; i < chans.length; i++) {
                    if (i > 0) sb.append(",");
                    sb.append("{\"channel\":\"").append(chans[i]).append("\",\"instId\":\"BTC-USDT-SWAP\"}");
                }
                sb.append("]}");
                ws.send(sb.toString());
            }
            public void onMessage(String msg) { handleMessage(msg); }
            public void onClosed(String reason) {
                connected = false;
                if (!destroyed) handler.postDelayed(() -> connectWs(), 5000);
            }
        });
        ws.connect();
    }
    private void pingLoop() {
        if (destroyed) return;
        if (ws != null && connected) ws.send("ping");
        handler.postDelayed(this::pingLoop, 20000);
    }

    private void handleMessage(String msg) {
        if (msg.equals("pong") || msg.contains("\"event\"")) return;
        try {
            JSONObject root = new JSONObject(msg);
            JSONObject arg = root.optJSONObject("arg");
            JSONArray data = root.optJSONArray("data");
            if (arg == null || data == null) return;
            String ch = arg.optString("channel");
            long now = System.currentTimeMillis();
            for (int i = 0; i < data.length(); i++) {
                JSONObject d = data.getJSONObject(i);
                switch (ch) {
                    case "tickers": {
                        double last = d.optDouble("last", 0), open24 = d.optDouble("open24h", 0);
                        if (last > 0) {
                            prevPriceForLevel = price; price = last;
                            if (open24 > 0) change24 = (last - open24) / open24 * 100;
                            synchronized (priceHist) {
                                priceHist.addLast(new double[]{now, last});
                                while (!priceHist.isEmpty() && now - priceHist.peekFirst()[0] > 16 * 60000) priceHist.pollFirst();
                            }
                            checkLevels(prevPriceForLevel, last);
                            updateStatus();
                        }
                        break; }
                    case "open-interest": {
                        double v = d.optDouble("oiCcy", 0);
                        if (v > 0) { oi = v;
                            synchronized (oiHist) {
                                oiHist.addLast(new double[]{now, v});
                                while (!oiHist.isEmpty() && now - oiHist.peekFirst()[0] > 16 * 60000) oiHist.pollFirst();
                            } }
                        break; }
                    case "funding-rate": {
                        funding = d.optDouble("fundingRate", 0);
                        checkFunding();
                        break; }
                    case "mark-price": markPrice = d.optDouble("markPx", 0); break;
                    case "index-tickers": indexPrice = d.optDouble("idxPx", 0); break;
                    case "books5": {
                        JSONArray bids = d.optJSONArray("bids"), asks = d.optJSONArray("asks");
                        if (bids != null && asks != null) {
                            double b = 0, a = 0;
                            for (int j = 0; j < bids.length(); j++) b += bids.getJSONArray(j).optDouble(1, 0);
                            for (int j = 0; j < asks.length(); j++) a += asks.getJSONArray(j).optDouble(1, 0);
                            if (a > 0) bookRatio = b / a;
                        }
                        break; }
                    case "trades": {
                        double px = d.optDouble("px", 0), sz = d.optDouble("sz", 0); // sz in contracts, 1=0.01BTC
                        String side = d.optString("side");
                        double btc = sz * 0.01, usd = btc * px;
                        synchronized (trades) {
                            trades.addLast(new double[]{now, "buy".equals(side) ? btc : -btc, btc});
                            while (!trades.isEmpty() && now - trades.peekFirst()[0] > 5 * 60000) trades.pollFirst();
                        }
                        if (usd >= 300000) {
                            boolean buy = "buy".equals(side);
                            alert("big_trade", 180, buy, "大单成交",
                                String.format(Locale.US, "%s大单 %.0f万美元 @%.0f美元", buy ? "买入" : "卖出", usd / 10000, px),
                                buy ? "主动买盘大单砸入" : "主动卖盘大单砸出");
                        }
                        break; }
                    case "liquidation-orders": {
                        JSONArray details = d.optJSONArray("details");
                        if (details != null) for (int j = 0; j < details.length(); j++) {
                            JSONObject it = details.getJSONObject(j);
                            double px = it.optDouble("bkPx", 0), sz = it.optDouble("sz", 0);
                            String side = it.optString("side"); // buy=short liq, sell=long liq
                            double usd = sz * 0.01 * px;
                            boolean longLiq = "sell".equals(side);
                            synchronized (liqs) {
                                liqs.addLast(new double[]{now, usd, longLiq ? 1 : 0});
                                while (!liqs.isEmpty() && now - liqs.peekFirst()[0] > 5 * 60000) liqs.pollFirst();
                            }
                            if (usd >= 200000) {
                                alert("liquidation", 300, !longLiq, "大额爆仓",
                                    String.format(Locale.US, "%s爆仓 %.0f万美元 @%.0f美元", longLiq ? "多头" : "空头", usd / 10000, px),
                                    longLiq ? "多头被强平，被迫卖出" : "空头被强平，被迫买回");
                            }
                        }
                        break; }
                }
            }
        } catch (Exception ignored) {}
    }

    private double pctChange(ArrayDeque<double[]> hist, long windowMs) {
        synchronized (hist) {
            if (hist.size() < 2) return Double.NaN;
            long now = System.currentTimeMillis();
            double cur = hist.peekLast()[1];
            double[] base = null;
            for (double[] e : hist) { if (now - e[0] <= windowMs) { base = e; break; } }
            if (base == null || base[1] == 0) return Double.NaN;
            // need history covering most of window
            if (now - hist.peekFirst()[0] < windowMs * 0.8) return Double.NaN;
            return (cur - base[1]) / base[1] * 100;
        }
    }
    private double baseValue(ArrayDeque<double[]> hist, long windowMs) {
        synchronized (hist) {
            long now = System.currentTimeMillis();
            for (double[] e : hist) if (now - e[0] <= windowMs) return e[1];
            return Double.NaN;
        }
    }
    private String oiRelation(double pricePct, long windowMs, String label) {
        double oiPct = pctChange(oiHist, windowMs);
        if (Double.isNaN(oiPct)) return "OI数据待确认";
        String head = String.format(Locale.US, "OI %s%+.2f%%，", label, oiPct);
        if (Math.abs(oiPct) < 0.1) return head + "基本没变，存量资金博弈";
        if (pricePct > 0 && oiPct > 0) return head + "价涨量增，新多进场";
        if (pricePct > 0) return head + "价涨量减，空头回补";
        if (oiPct > 0) return head + "价跌量增，新空进场";
        return head + "价跌量减，多头平仓";
    }

    private void checkLoop() {
        if (destroyed) return;
        try { checks(); } catch (Exception ignored) {}
        updateStatus();
        handler.postDelayed(this::checkLoop, 2000);
    }
    private void checks() {
        if (price <= 0) return;
        long[] wins = {60000, 5 * 60000, 15 * 60000};
        double[] ths = {0.25, 0.6, 1.0};
        String[] labels = {"1分钟", "5分钟", "15分钟"};
        for (int i = 0; i < 3; i++) {
            double pct = pctChange(priceHist, wins[i]);
            if (!Double.isNaN(pct) && Math.abs(pct) >= ths[i]) {
                double base = baseValue(priceHist, wins[i]);
                alert("price" + i, 300, pct > 0, "价格异动",
                    String.format(Locale.US, "BTC %s%s%.2f%%，%.0f→%.0f美元", labels[i], pct > 0 ? "涨" : "跌", Math.abs(pct), base, price),
                    oiRelation(pct, wins[i], labels[i]));
            }
        }
        double oi5 = pctChange(oiHist, 5 * 60000), oi15 = pctChange(oiHist, 15 * 60000);
        double p5 = pctChange(priceHist, 5 * 60000);
        if (!Double.isNaN(oi5) && Math.abs(oi5) >= 0.6 && !Double.isNaN(p5)) {
            alert("oi", 600, (oi5 > 0) == (p5 > 0) ? p5 > 0 : p5 > 0, "持仓量异动",
                String.format(Locale.US, "持仓量5分钟%+.2f%%至%.0f枚，同期价格%+.2f%%", oi5, oi, p5),
                oiRelation(p5, 5 * 60000, "5分钟"));
        } else if (!Double.isNaN(oi15) && Math.abs(oi15) >= 1.2) {
            double p15 = pctChange(priceHist, 15 * 60000);
            if (!Double.isNaN(p15)) alert("oi", 600, p15 > 0, "持仓量异动",
                String.format(Locale.US, "持仓量15分钟%+.2f%%至%.0f枚，同期价格%+.2f%%", oi15, oi, p15),
                oiRelation(p15, 15 * 60000, "15分钟"));
        }
        // CVD + buy ratio 5m
        double cvd = 0, buyVol = 0, sellVol = 0;
        synchronized (trades) {
            long now = System.currentTimeMillis();
            while (!trades.isEmpty() && now - trades.peekFirst()[0] > 5 * 60000) trades.pollFirst();
            for (double[] t : trades) { cvd += t[1]; if (t[1] > 0) buyVol += t[2]; else sellVol += t[2]; }
        }
        if (Math.abs(cvd) >= 40) {
            alert("cvd", 600, cvd > 0, "CVD异动",
                String.format(Locale.US, "CVD 5分钟净%s%.0f枚", cvd > 0 ? "买" : "卖", Math.abs(cvd)),
                cvd > 0 ? "主动买盘持续占优" : "主动卖盘持续占优");
        }
        double tot = buyVol + sellVol;
        if (tot >= 30) {
            double ratio = buyVol / tot * 100;
            if (ratio >= 65 || ratio <= 35) {
                alert("buyratio", 600, ratio >= 65, "主动买卖比异动",
                    String.format(Locale.US, "5分钟主动买盘占比%.0f%%（成交%.0f枚）", ratio, tot),
                    ratio >= 65 ? "买盘明显占优" : "卖盘明显占优");
            }
        }
        if (bookRatio >= 2.5 || bookRatio <= 0.4) {
            alert("book", 600, bookRatio >= 2.5, "盘口异动",
                String.format(Locale.US, "五档买卖比%.2f", bookRatio),
                bookRatio >= 2.5 ? "买盘挂单明显厚于卖盘" : "卖盘挂单明显厚于买盘");
        }
        if (markPrice > 0 && indexPrice > 0) {
            double prem = (markPrice - indexPrice) / indexPrice * 100;
            if (Math.abs(prem) >= 0.05) {
                alert("premium", 1800, prem > 0, "标记价溢价异动",
                    String.format(Locale.US, "永续溢价%+.3f%%", prem),
                    prem > 0 ? "多头情绪偏热，溢价拉高" : "空头情绪偏重，折价加深");
            }
        }
        // liquidation 5m total
        double liqTot = 0, liqLong = 0;
        synchronized (liqs) {
            long now = System.currentTimeMillis();
            while (!liqs.isEmpty() && now - liqs.peekFirst()[0] > 5 * 60000) liqs.pollFirst();
            for (double[] l : liqs) { liqTot += l[1]; if (l[2] == 1) liqLong += l[1]; }
        }
        if (liqTot >= 2000000) {
            boolean longMain = liqLong > liqTot / 2;
            alert("liqtotal", 300, !longMain, "爆仓潮",
                String.format(Locale.US, "5分钟爆仓合计%.0f万美元，%s占大头", liqTot / 10000, longMain ? "多头" : "空头"),
                longMain ? "多头连锁强平，被迫卖出" : "空头连锁强平，被迫买回");
        }
    }
    private void checkFunding() {
        double pct = funding * 100;
        if (Math.abs(pct) >= 0.07) {
            alertNeutral("funding", 3600, "资金费率极端",
                String.format(Locale.US, "资金费率%+.4f%%/8小时", pct),
                pct > 0 ? "多头极度拥挤，小心反向挤压" : "空头极度拥挤，小心反向挤压");
        } else if (Math.abs(pct) >= 0.03) {
            alertNeutral("funding", 3600, "资金费率提醒",
                String.format(Locale.US, "资金费率%+.4f%%/8小时", pct),
                pct > 0 ? "多头偏拥挤" : "空头偏拥挤");
        }
    }
    private void checkLevels(double prev, double cur) {
        if (prev <= 0) return;
        double[] levels = {45000, 48000, 50000};
        for (double lv : levels) {
            if (prev < lv && cur >= lv) alert("level", 1800, true, "关键位突破",
                String.format(Locale.US, "BTC突破%.0f美元，现价%.0f美元", lv, cur),
                oiRelation(0.1, 5 * 60000, "5分钟"));
            if (prev > lv && cur <= lv) alert("level", 1800, false, "关键位跌破",
                String.format(Locale.US, "BTC跌破%.0f美元，现价%.0f美元", lv, cur),
                oiRelation(-0.1, 5 * 60000, "5分钟"));
        }
    }

    // indicators from Binance spot klines 15m
    private void indicatorLoop() {
        if (destroyed) return;
        new Thread(() -> {
            try {
                URL url = new URL("https://data-api.binance.vision/api/v3/klines?symbol=BTCUSDT&interval=15m&limit=120");
                HttpURLConnection c = (HttpURLConnection) url.openConnection();
                c.setConnectTimeout(8000); c.setReadTimeout(8000);
                BufferedReader br = new BufferedReader(new InputStreamReader(c.getInputStream()));
                StringBuilder sb = new StringBuilder(); String line;
                while ((line = br.readLine()) != null) sb.append(line);
                JSONArray arr = new JSONArray(sb.toString());
                int n = arr.length();
                double[] close = new double[n];
                for (int i = 0; i < n; i++) close[i] = arr.getJSONArray(i).optDouble(4, 0);
                // RSI14
                double gain = 0, loss = 0;
                for (int i = n - 14; i < n; i++) { double d = close[i] - close[i - 1]; if (d > 0) gain += d; else loss -= d; }
                double rsi = loss == 0 ? 100 : 100 - 100 / (1 + (gain / 14) / (loss / 14));
                if (prevRsi >= 0) {
                    if (prevRsi < 70 && rsi >= 70) alertNeutral("rsi", 1800, "RSI超买",
                        String.format(Locale.US, "RSI(15m)升至%.0f", rsi), "短线过热，小心回调");
                    if (prevRsi > 30 && rsi <= 30) alertNeutral("rsi", 1800, "RSI超卖",
                        String.format(Locale.US, "RSI(15m)降至%.0f", rsi), "短线超卖，小心反弹");
                }
                prevRsi = rsi;
                // MACD hist
                double ema12 = close[0], ema26 = close[0], dea = 0, hist = 0;
                for (int i = 1; i < n; i++) {
                    ema12 += (close[i] - ema12) * 2.0 / 13;
                    ema26 += (close[i] - ema26) * 2.0 / 27;
                    double dif = ema12 - ema26;
                    dea += (dif - dea) * 2.0 / 10;
                    hist = (dif - dea) * 2;
                }
                if (macdInit) {
                    if (prevMacdHist <= 0 && hist > 0) alert("macd", 1800, true, "MACD金叉",
                        "MACD(15m)柱由负转正", "短线动能转多");
                    if (prevMacdHist >= 0 && hist < 0) alert("macd", 1800, false, "MACD死叉",
                        "MACD(15m)柱由正转负", "短线动能转空");
                }
                prevMacdHist = hist; macdInit = true;
                // Bollinger 20,2
                double sum = 0; for (int i = n - 20; i < n; i++) sum += close[i];
                double mid = sum / 20, var = 0;
                for (int i = n - 20; i < n; i++) var += (close[i] - mid) * (close[i] - mid);
                double sd = Math.sqrt(var / 20);
                bollUp = mid + 2 * sd; bollLow = mid - 2 * sd;
                double last = close[n - 1];
                boolean above = last > bollUp, below = last < bollLow;
                if (above && !wasAboveBoll) alert("boll", 1800, true, "布林上轨突破",
                    String.format(Locale.US, "价格%.0f突破布林上轨%.0f美元", last, bollUp), "短线强势，注意过热");
                if (below && !wasBelowBoll) alert("boll", 1800, false, "布林下轨跌破",
                    String.format(Locale.US, "价格%.0f跌破布林下轨%.0f美元", last, bollLow), "短线弱势，注意超卖");
                wasAboveBoll = above; wasBelowBoll = below;
            } catch (Exception ignored) {}
        }).start();
        handler.postDelayed(this::indicatorLoop, 60000);
    }

    private boolean cooldownOk(String key, int sec) {
        long now = System.currentTimeMillis();
        Long until = cooldownUntil.get(key);
        if (until != null && now < until) return false;
        cooldownUntil.put(key, now + sec * 1000L);
        return true;
    }
    private void alert(String key, int cdSec, boolean bullish, String type, String line2, String reason) {
        if (!cooldownOk(key, cdSec)) return;
        notifyAlert((bullish ? "🟢⬆️ " : "🔴⬇️ ") + type, line2, reason);
    }
    private void alertNeutral(String key, int cdSec, String type, String line2, String reason) {
        if (!cooldownOk(key, cdSec)) return;
        notifyAlert("🟡⚠️ " + type, line2, reason);
    }
    private void notifyAlert(String title, String line2, String reason) {
        boolean soundOn = getSharedPreferences("cfg", MODE_PRIVATE).getBoolean("sound", true);
        Intent open = new Intent(this, MainActivity.class);
        PendingIntent pi = PendingIntent.getActivity(this, 1, open,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = new Notification.Builder(this, CH_ALERT)
            .setContentTitle(title)
            .setContentText(line2)
            .setStyle(new Notification.BigTextStyle().bigText(line2 + "\n原因：" + reason))
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .setContentIntent(pi).setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM);
        if (!soundOn) { b.setSound(null); b.setVibrate(null); }
        getSystemService(NotificationManager.class).notify(alertId++, b.build());
        if (soundOn) {
            Vibrator v = getSystemService(Vibrator.class);
            if (v != null) v.vibrate(VibrationEffect.createWaveform(new long[]{0, 300, 150, 300}, -1));
        }
    }
}
