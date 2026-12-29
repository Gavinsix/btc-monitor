package com.gavin.btcmonitor;

import android.content.*;

public class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context ctx, Intent intent) {
        boolean enabled = ctx.getSharedPreferences("cfg", Context.MODE_PRIVATE).getBoolean("enabled", true);
        if (enabled) ctx.startForegroundService(new Intent(ctx, MonitorService.class));
    }
}
