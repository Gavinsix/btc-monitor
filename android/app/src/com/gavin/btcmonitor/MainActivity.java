package com.gavin.btcmonitor;

import android.app.Activity;
import android.content.*;
import android.graphics.Color;
import android.os.*;
import android.view.Gravity;
import android.widget.*;

public class MainActivity extends Activity {
    private TextView priceTv, changeTv, statusTv;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean alive = true;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 1);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER_HORIZONTAL);
        root.setPadding(48, 80, 48, 48);
        root.setBackgroundColor(Color.parseColor("#0B1220"));

        TextView title = new TextView(this);
        title.setText("BTC异动监控");
        title.setTextColor(Color.parseColor("#F7931A"));
        title.setTextSize(26); title.setGravity(Gravity.CENTER);
        root.addView(title);

        priceTv = new TextView(this);
        priceTv.setText("—");
        priceTv.setTextColor(Color.WHITE);
        priceTv.setTextSize(44); priceTv.setGravity(Gravity.CENTER);
        priceTv.setPadding(0, 40, 0, 0);
        root.addView(priceTv);

        changeTv = new TextView(this);
        changeTv.setText("24h —");
        changeTv.setTextSize(20); changeTv.setGravity(Gravity.CENTER);
        root.addView(changeTv);

        statusTv = new TextView(this);
        statusTv.setTextColor(Color.parseColor("#8A94A6"));
        statusTv.setTextSize(16); statusTv.setGravity(Gravity.CENTER);
        statusTv.setPadding(0, 24, 0, 40);
        root.addView(statusTv);

        Button startBtn = new Button(this);
        startBtn.setText("启动监控");
        startBtn.setOnClickListener(v -> {
            getSharedPreferences("cfg", MODE_PRIVATE).edit().putBoolean("enabled", true).apply();
            startForegroundService(new Intent(this, MonitorService.class));
        });
        root.addView(startBtn);

        Button stopBtn = new Button(this);
        stopBtn.setText("停止监控");
        stopBtn.setOnClickListener(v -> {
            getSharedPreferences("cfg", MODE_PRIVATE).edit().putBoolean("enabled", false).apply();
            stopService(new Intent(this, MonitorService.class));
        });
        root.addView(stopBtn);

        SharedPreferences prefs = getSharedPreferences("cfg", MODE_PRIVATE);
        Switch soundSw = new Switch(this);
        soundSw.setText("异动声音+震动");
        soundSw.setTextColor(Color.WHITE);
        soundSw.setChecked(prefs.getBoolean("sound", true));
        soundSw.setOnCheckedChangeListener((v, checked) -> prefs.edit().putBoolean("sound", checked).apply());
        soundSw.setPadding(0, 40, 0, 0);
        root.addView(soundSw);

        TextView hint = new TextView(this);
        hint.setText("\n小米手机请开：自启动、电池策略无限制、后台锁定。\n监控在后台常驻，异动弹窗提醒。");
        hint.setTextColor(Color.parseColor("#8A94A6"));
        hint.setTextSize(14); hint.setGravity(Gravity.CENTER);
        root.addView(hint);

        setContentView(root);
        // auto start if enabled (default true)
        if (prefs.getBoolean("enabled", true) && !MonitorService.running) {
            startForegroundService(new Intent(this, MonitorService.class));
        }
        tick();
    }
    private void tick() {
        if (!alive) return;
        if (MonitorService.price > 0) {
            priceTv.setText(String.format(java.util.Locale.US, "%.0f 美元", MonitorService.price));
            double c = MonitorService.change24;
            changeTv.setText(String.format(java.util.Locale.US, "24h %+.2f%%", c));
            changeTv.setTextColor(c >= 0 ? Color.parseColor("#00C853") : Color.parseColor("#FF5252"));
        }
        statusTv.setText(MonitorService.running
            ? (MonitorService.connected ? "● 已连接欧易，监控中" : "● 重连中…")
            : "○ 监控已停止");
        handler.postDelayed(this::tick, 1000);
    }
    @Override protected void onDestroy() { alive = false; super.onDestroy(); }
}
