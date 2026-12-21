#!/usr/bin/env bash
# Writes the AURIX Android Studio project into the folder given as the first argument (default: android/project).
# Usage:  bash android/make-project.sh [folder]     then open that folder in Android Studio, or run:  gradle -p [folder] assembleDebug
set -euo pipefail
OUT="${1:-android/project}"
mkdir -p "$OUT"
w(){ mkdir -p "$(dirname "$OUT/$1")"; cat > "$OUT/$1"; }

w '.gitignore' <<'AURIX_EOF'
.gradle/
build/
app/build/
local.properties
.idea/
*.iml
AURIX_EOF

w 'app/build.gradle' <<'AURIX_EOF'
plugins {
    id 'com.android.application'
}

android {
    namespace 'io.github.cyberbizee.aurix'
    compileSdk 34

    defaultConfig {
        applicationId 'io.github.cyberbizee.aurix'
        minSdk 26
        targetSdk 34
        versionCode 2
        versionName '1.1'
    }
    // One fixed key for every build, so a newer APK installs over the older one without uninstalling.
    // It is a public development key: fine for your own phone, not for the Play Store.
    signingConfigs {
        aurix {
            storeFile rootProject.file('aurix.keystore')
            storePassword 'aurixdev'
            keyAlias 'aurix'
            keyPassword 'aurixdev'
        }
    }
    buildTypes {
        debug {
            signingConfig signingConfigs.aurix
        }
        release {
            minifyEnabled false
            signingConfig signingConfigs.aurix
        }
    }
    compileOptions {
        sourceCompatibility JavaVersion.VERSION_1_8
        targetCompatibility JavaVersion.VERSION_1_8
    }
    lint {
        abortOnError false
        checkReleaseBuilds false
    }
}
// No libraries: the app uses only the Android framework.
AURIX_EOF

w 'app/src/main/AndroidManifest.xml' <<'AURIX_EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.VIBRATE" />
    <uses-permission android:name="android.permission.WAKE_LOCK" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" />

    <!-- lets the app find the phone's text-to-speech engine for voice alerts -->
    <queries>
        <intent>
            <action android:name="android.intent.action.TTS_SERVICE" />
        </intent>
    </queries>

    <application
        android:allowBackup="true"
        android:hardwareAccelerated="true"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:theme="@style/AurixTheme"
        android:usesCleartextTraffic="false">

        <activity
            android:name=".MainActivity"
            android:configChanges="orientation|screenSize|smallestScreenSize|screenLayout|keyboardHidden|uiMode"
            android:exported="true"
            android:launchMode="singleTask"
            android:windowSoftInputMode="adjustResize">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <!-- Keeps the page's scanner alive in the background so signal alerts still arrive. -->
        <service
            android:name=".ScanService"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
    </application>
</manifest>
AURIX_EOF

w 'app/src/main/java/io/github/cyberbizee/aurix/MainActivity.java' <<'AURIX_EOF'
package io.github.cyberbizee.aurix;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.provider.Settings;
import android.speech.tts.TextToSpeech;
import android.webkit.CookieManager;
import java.util.Locale;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * AURIX for Android. Shows the live AURIX terminal full screen, keeps it scanning in the
 * background, and turns its signals into phone notifications with sound and vibration.
 * The terminal itself is the web app, so new features arrive without updating the APK.
 */
public class MainActivity extends Activity implements TextToSpeech.OnInitListener {

    static final String HOME = "https://cyberbizee.github.io/aurix/";
    static final String HOST = "cyberbizee.github.io";
    static final String EXTRA_EXIT = "aurix_exit";
    static final String EXTRA_RELOAD = "aurix_reload";
    static final String VERSION = "1.1";
    // Run once a second while the app is in the background: Android slows a hidden page's own timers,
    // so the app itself tells the terminal to keep scanning, checking the feed and matching spot gold.
    static final String PULSE_JS = "try{if(typeof scan==='function'){if(S.mode==='live')scan();feedWatch();"
            + "if(Date.now()-spotAt>(spotSrc==='quote'?15000:3000))autoShift();}}catch(e){}";
    // Added to the terminal after it loads: passes target hits and trade closes to the phone as notifications and voice.
    static final String HOOK_JS = "(function(){try{if(window.__aurixHook||typeof sfx!=='function'||!window.AurixNative)return;"
            + "window.__aurixHook=1;var o=sfx;window.sfx=function(n,a){try{var s=S.sig,m=M().name;if(s){"
            + "if(n==='tp')AurixNative.event(m+' '+s.side+': target '+a+' hit','Part of the trade is closed. The rest keeps running with the trailing stop.');"
            + "else if(n==='win')AurixNative.event(m+' '+s.side+' closed in profit','Entry '+f2(s.entry)+'. See the trade book for the result.');"
            + "else if(n==='sl')AurixNative.event(m+' '+s.side+' stopped out','Stop loss hit. Entry '+f2(s.entry)+'.');"
            + "else if(n==='flat')AurixNative.event(m+' '+s.side+' closed','Entry '+f2(s.entry)+'. See the trade book for the result.');"
            + "}}catch(e){}return o.apply(this,arguments)}}catch(e){}})()";
    static final int BG = 0xFF07080C, PANEL = 0xFF11151F, GOLD = 0xFFF5C451, MUTE = 0xFF8B96B0, TEXT = 0xFFE2E8F5;

    private WebView web;
    private SplashView splash;
    private LinearLayout errorBox;
    private boolean failed;
    private TextToSpeech tts;
    private boolean ttsReady;
    private boolean voice = true;
    private SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Runnable pulseTick = new Runnable() {
        @Override public void run() {
            try { if (web != null) web.evaluateJavascript(PULSE_JS, null); } catch (Exception ignored) { }
            ui.postDelayed(this, 1000);
        }
    };
    private final Runnable retryTick = new Runnable() {
        @Override public void run() {
            if (web != null && errorBox != null && errorBox.getVisibility() == View.VISIBLE) { failed = false; web.loadUrl(HOME); }
        }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (getIntent() != null && getIntent().getBooleanExtra(EXTRA_EXIT, false)) { exitApp(); return; }

        prefs = getSharedPreferences("aurix", MODE_PRIVATE);
        voice = prefs.getBoolean("voice", true);
        tts = new TextToSpeech(this, this);

        Window w = getWindow();
        w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);   // a trading screen should not dim while it is open
        w.setStatusBarColor(BG);
        w.setNavigationBarColor(BG);

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(BG);

        web = new WebView(this);
        web.setBackgroundColor(BG);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);                    // the practice account and settings are saved here
        s.setDatabaseEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);    // lets signal sounds play without a tap first
        s.setSupportMultipleWindows(false);
        s.setLoadWithOverviewMode(true);
        s.setUseWideViewPort(true);
        s.setSupportZoom(false);
        s.setTextZoom(100);                              // the phone's font-size setting must not break the layout
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true);   // the TradingView chart tab needs these
        s.setUserAgentString(s.getUserAgentString() + " AurixApp/" + VERSION);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.addJavascriptInterface(new Bridge(), "AurixNative");
        web.setWebChromeClient(new WebChromeClient());
        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                Uri u = r.getUrl();
                if (!r.isForMainFrame()) return false;
                if (HOST.equals(u.getHost())) return false;
                try { startActivity(new Intent(Intent.ACTION_VIEW, u)); } catch (Exception ignored) { }
                return true;                              // other sites open in the phone's browser
            }
            @Override
            public void onPageStarted(WebView v, String url, android.graphics.Bitmap icon) { failed = false; }
            @Override
            public void onPageFinished(WebView v, String url) {
                if (failed) return;
                errorBox.setVisibility(View.GONE);
                hideSplash();
                try { v.evaluateJavascript(HOOK_JS, null); } catch (Exception ignored) { }
                askBatteryOnce();
            }
            @Override
            public void onReceivedError(WebView v, WebResourceRequest r, WebResourceError e) {
                if (r.isForMainFrame()) { failed = true; showError(); }
            }
        });
        root.addView(web, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        errorBox = buildErrorBox();
        errorBox.setVisibility(View.GONE);
        root.addView(errorBox, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        splash = new SplashView(this);
        root.addView(splash, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        setContentView(root);

        Notifier.createChannels(this);
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1);
        }
        startScanService();

        if (state != null) web.restoreState(state); else web.loadUrl(HOME);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (intent != null && intent.getBooleanExtra(EXTRA_EXIT, false)) exitApp();
        else if (intent != null && intent.getBooleanExtra(EXTRA_RELOAD, false) && web != null) { failed = false; web.loadUrl(HOME); }
    }

    @Override
    protected void onStart() {
        super.onStart();
        ui.removeCallbacks(pulseTick);                    // visible: the page runs itself
    }

    @Override
    protected void onStop() {
        super.onStop();
        ui.removeCallbacks(pulseTick);
        ui.postDelayed(pulseTick, 1000);                  // hidden: keep the scanner going from here
    }

    @Override
    public void onInit(int status) {
        if (status == TextToSpeech.SUCCESS && tts != null) {
            try { tts.setLanguage(Locale.US); tts.setSpeechRate(1.05f); ttsReady = true; } catch (Exception ignored) { }
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        if (web != null) web.saveState(out);
    }

    @Override
    public void onBackPressed() {
        if (web != null && web.canGoBack()) web.goBack();
        else moveTaskToBack(true);                        // keep scanning in the background instead of closing
    }

    @Override
    protected void onDestroy() {
        ui.removeCallbacksAndMessages(null);
        stopService(new Intent(this, ScanService.class));
        try { if (tts != null) { tts.stop(); tts.shutdown(); } } catch (Exception ignored) { }
        if (web != null) { web.stopLoading(); web.destroy(); web = null; }
        super.onDestroy();
    }

    private void startScanService() {
        try { startForegroundService(new Intent(this, ScanService.class)); } catch (Exception ignored) { }
    }

    private void exitApp() {
        stopService(new Intent(this, ScanService.class));
        finishAndRemoveTask();
    }

    private void hideSplash() {
        if (splash == null) return;
        final SplashView sp = splash;
        splash = null;
        sp.animate().alpha(0f).setStartDelay(350).setDuration(450).withEndAction(new Runnable() {
            @Override public void run() {
                sp.stop();
                ViewGroup p = (ViewGroup) sp.getParent();
                if (p != null) p.removeView(sp);
            }
        }).start();
    }

    private void showError() {
        hideSplash();
        errorBox.setVisibility(View.VISIBLE);
        ui.removeCallbacks(retryTick);
        ui.postDelayed(retryTick, 8000);                  // keeps trying by itself every 8 seconds
    }

    /** Says a short line out loud (signal, target hit, trade closed) when voice is on. */
    private void say(String text) {
        if (!voice || !ttsReady || tts == null || text == null) return;
        String t = text.replace("XAUUSD", "gold").replace("BTCUSD", "bitcoin").replace("@", "at")
                .replace("TP1", "target one").replace("TP2", "target two").replace("TP3", "target three")
                .replace("SL", "stop loss").replace("\u2192", "to").replace("\u00B7", ",");
        if (t.length() > 220) t = t.substring(0, 220);
        try { tts.speak(t, TextToSpeech.QUEUE_ADD, null, "aurix"); } catch (Exception ignored) { }
    }

    /** Once, after the terminal first loads: offer to exempt AURIX from battery saving, which otherwise stops background alerts. */
    private void askBatteryOnce() {
        if (prefs == null || prefs.getBoolean("asked_battery", false)) return;
        final PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
        if (pm == null || pm.isIgnoringBatteryOptimizations(getPackageName())) return;
        prefs.edit().putBoolean("asked_battery", true).apply();
        try {
            new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
                    .setTitle("Keep alerts alive")
                    .setMessage("Android's battery saving can stop AURIX scanning when the screen is off, so signals arrive late or not at all.\n\nAllow AURIX to run in the background?")
                    .setPositiveButton("Allow", new DialogInterface.OnClickListener() {
                        @Override public void onClick(DialogInterface d, int which) {
                            try {
                                startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getPackageName())));
                            } catch (Exception e) {
                                try { startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)); } catch (Exception ignored) { }
                            }
                        }
                    })
                    .setNegativeButton("Not now", null)
                    .show();
        } catch (Exception ignored) { }
    }

    private int dp(float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics());
    }

    private LinearLayout buildErrorBox() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);
        box.setBackgroundColor(BG);
        box.setPadding(dp(32), dp(32), dp(32), dp(32));

        TextView title = new TextView(this);
        title.setText("AURIX");
        title.setTextColor(GOLD);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 30);
        title.setTypeface(Typeface.create("sans-serif-black", Typeface.BOLD));
        title.setLetterSpacing(0.3f);
        title.setGravity(Gravity.CENTER);
        box.addView(title);

        TextView head = new TextView(this);
        head.setText("Can't reach the terminal");
        head.setTextColor(TEXT);
        head.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18);
        head.setGravity(Gravity.CENTER);
        head.setPadding(0, dp(22), 0, dp(8));
        box.addView(head);

        TextView msg = new TextView(this);
        msg.setText("Check your internet connection, then try again. Nothing is traded or tracked while the terminal is offline.");
        msg.setTextColor(MUTE);
        msg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        msg.setGravity(Gravity.CENTER);
        msg.setLineSpacing(dp(3), 1f);
        box.addView(msg);

        Button retry = new Button(this);
        retry.setText("Try again");
        retry.setAllCaps(false);
        retry.setTextColor(BG);
        retry.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        retry.setTypeface(Typeface.DEFAULT_BOLD);
        GradientDrawable bg = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, new int[]{0xFFB8860B, GOLD, 0xFFFFE9A8});
        bg.setCornerRadius(dp(26));
        retry.setBackground(bg);
        retry.setPadding(dp(34), dp(12), dp(34), dp(12));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(26);
        retry.setLayoutParams(lp);
        retry.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                errorBox.setVisibility(View.GONE);
                failed = false;
                if (web != null) web.loadUrl(HOME);
            }
        });
        box.addView(retry);
        return box;
    }

    /** What the web page can ask the phone to do. Called from the page as window.AurixNative.* */
    class Bridge {
        /** A new BUY or SELL signal: loud notification, buzz and a spoken line. */
        @JavascriptInterface
        public void signal(String title, String text) {
            Notifier.signal(getApplicationContext(), title, text);
            say("Aurix. " + title);
        }

        /** A quieter update on a running trade: target hit, trailing stop, trade closed. */
        @JavascriptInterface
        public void event(String title, String text) {
            Notifier.event(getApplicationContext(), title, text);
            say(title);
        }

        @JavascriptInterface
        public void speak(String text) { say(text); }

        @JavascriptInterface
        public void setVoice(final boolean on) {
            voice = on;
            if (prefs != null) prefs.edit().putBoolean("voice", on).apply();
            if (!on) { try { if (tts != null) tts.stop(); } catch (Exception ignored) { } }
        }

        @JavascriptInterface
        public void vibrate(int ms) {
            try {
                Vibrator v = (Vibrator) getSystemService(VIBRATOR_SERVICE);
                if (v != null && v.hasVibrator()) v.vibrate(VibrationEffect.createOneShot(Math.max(20, Math.min(1500, ms)), VibrationEffect.DEFAULT_AMPLITUDE));
            } catch (Exception ignored) { }
        }

        @JavascriptInterface
        public void keepScreenOn(final boolean on) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    if (on) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                    else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                }
            });
        }

        @JavascriptInterface
        public void share(final String text) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    try {
                        Intent send = new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text);
                        startActivity(Intent.createChooser(send, "Share from AURIX"));
                    } catch (Exception ignored) { }
                }
            });
        }

        @JavascriptInterface
        public boolean isApp() { return true; }

        @JavascriptInterface
        public String version() { return VERSION; }
    }
}
AURIX_EOF

w 'app/src/main/java/io/github/cyberbizee/aurix/Notifier.java' <<'AURIX_EOF'
package io.github.cyberbizee.aurix;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.os.VibrationEffect;
import android.os.Vibrator;

/** Phone notifications: one loud channel for signals, one silent channel for the "scanning" status. */
final class Notifier {

    static final String CH_SIGNAL = "aurix_signals";
    static final String CH_SCAN = "aurix_scanning";
    static final String CH_UPDATE = "aurix_updates";
    static final long[] BUZZ = {0, 180, 90, 180, 90, 420};
    private static int nextId = 100;

    private Notifier() { }

    static void createChannels(Context c) {
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        NotificationChannel sig = new NotificationChannel(CH_SIGNAL, "Trade signals", NotificationManager.IMPORTANCE_HIGH);
        sig.setDescription("BUY and SELL signals from the AURIX terminal");
        sig.enableLights(true);
        sig.setLightColor(MainActivity.GOLD);
        sig.enableVibration(true);
        sig.setVibrationPattern(BUZZ);
        sig.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        sig.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
        nm.createNotificationChannel(sig);

        NotificationChannel upd = new NotificationChannel(CH_UPDATE, "Trade updates", NotificationManager.IMPORTANCE_DEFAULT);
        upd.setDescription("Target hit, trailing stop and trade closed");
        nm.createNotificationChannel(upd);

        NotificationChannel scan = new NotificationChannel(CH_SCAN, "Scanner running", NotificationManager.IMPORTANCE_LOW);
        scan.setDescription("Shown while AURIX keeps scanning in the background");
        scan.setShowBadge(false);
        nm.createNotificationChannel(scan);
    }

    static PendingIntent openApp(Context c, boolean exit, int requestCode) { return openApp(c, exit, false, requestCode); }

    static PendingIntent openApp(Context c, boolean exit, boolean reload, int requestCode) {
        Intent i = new Intent(c, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        if (exit) i.putExtra(MainActivity.EXTRA_EXIT, true);
        if (reload) i.putExtra(MainActivity.EXTRA_RELOAD, true);
        return PendingIntent.getActivity(c, requestCode, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    /** A BUY or SELL signal: heads-up notification, sound and a buzz. */
    static void signal(Context c, String title, String text) {
        if (title == null || title.length() == 0) title = "AURIX signal";
        if (text == null) text = "";
        boolean buy = title.toUpperCase().contains("BUY");
        boolean sell = title.toUpperCase().contains("SELL");
        Notification n = new Notification.Builder(c, CH_SIGNAL)
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(new Notification.BigTextStyle().bigText(text))
                .setColor(buy ? 0xFF19E3A1 : sell ? 0xFFFF4D6D : MainActivity.GOLD)
                .setCategory(Notification.CATEGORY_RECOMMENDATION)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setShowWhen(true)
                .setContentIntent(openApp(c, false, 1))
                .build();
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null) {
            try { nm.notify(nextId++, n); } catch (Exception ignored) { }
        }
        try {
            Vibrator v = (Vibrator) c.getSystemService(Context.VIBRATOR_SERVICE);
            if (v != null && v.hasVibrator()) v.vibrate(VibrationEffect.createWaveform(BUZZ, -1));
        } catch (Exception ignored) { }
    }

    /** An update on a running trade: normal notification, no buzz of its own. */
    static void event(Context c, String title, String text) {
        if (title == null || title.length() == 0) return;
        if (text == null) text = "";
        Notification n = new Notification.Builder(c, CH_UPDATE)
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(new Notification.BigTextStyle().bigText(text))
                .setColor(MainActivity.GOLD)
                .setAutoCancel(true)
                .setShowWhen(true)
                .setContentIntent(openApp(c, false, 1))
                .build();
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null) {
            try { nm.notify(nextId++, n); } catch (Exception ignored) { }
        }
    }

    /** The quiet, permanent notification that keeps the scanner alive. */
    static Notification scanning(Context c) {
        return new Notification.Builder(c, CH_SCAN)
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle("AURIX is scanning")
                .setContentText("Gold and Bitcoin signals will alert you here")
                .setColor(MainActivity.GOLD)
                .setOngoing(true)
                .setShowWhen(false)
                .setContentIntent(openApp(c, false, 2))
                .addAction(new Notification.Action.Builder((android.graphics.drawable.Icon) null, "Reload", openApp(c, false, true, 4)).build())
                .addAction(new Notification.Action.Builder((android.graphics.drawable.Icon) null, "Stop and close", openApp(c, true, 3)).build())
                .build();
    }
}
AURIX_EOF

w 'app/src/main/java/io/github/cyberbizee/aurix/ScanService.java' <<'AURIX_EOF'
package io.github.cyberbizee.aurix;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

/**
 * Keeps the app's process (and with it the terminal's scanner) alive while AURIX is in the background,
 * so signals still raise a notification. It shows a permanent "AURIX is scanning" notification with a
 * "Stop and close" button. Android may still pause it under heavy battery saving.
 */
public class ScanService extends Service {

    private PowerManager.WakeLock wake;

    @Override
    public void onCreate() {
        super.onCreate();
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(1, Notifier.scanning(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
            } else {
                startForeground(1, Notifier.scanning(this));
            }
        } catch (Exception e) {
            stopSelf();
            return;
        }
        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            if (pm != null) {
                wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "aurix:scanner");
                wake.setReferenceCounted(false);
                wake.acquire(12 * 60 * 60 * 1000L);   // safety cap: 12 hours
            }
        } catch (Exception ignored) { }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_NOT_STICKY;   // without the open terminal there is nothing to keep alive
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        stopSelf();
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public void onDestroy() {
        try { if (wake != null && wake.isHeld()) wake.release(); } catch (Exception ignored) { }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }
}
AURIX_EOF

w 'app/src/main/java/io/github/cyberbizee/aurix/SplashView.java' <<'AURIX_EOF'
package io.github.cyberbizee.aurix;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PathMeasure;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.SweepGradient;
import android.graphics.Typeface;
import android.view.View;
import android.view.animation.LinearInterpolator;

/** Animated opening screen: a glowing gold hexagon, a price pulse that draws itself, and the AURIX wordmark. */
public class SplashView extends View {

    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path hex = new Path(), pulse = new Path(), part = new Path();
    private final PathMeasure pm = new PathMeasure();
    private final ValueAnimator anim;
    private float t;            // 0..1, loops every 2.4 seconds
    private long start;
    private float cx, cy, r;

    public SplashView(Context c) {
        super(c);
        setBackgroundColor(MainActivity.BG);
        setClickable(true);     // swallow touches while loading
        start = System.currentTimeMillis();
        anim = ValueAnimator.ofFloat(0f, 1f);
        anim.setDuration(2400);
        anim.setRepeatCount(ValueAnimator.INFINITE);
        anim.setInterpolator(new LinearInterpolator());
        anim.addUpdateListener(new ValueAnimator.AnimatorUpdateListener() {
            @Override public void onAnimationUpdate(ValueAnimator a) { t = (Float) a.getAnimatedValue(); invalidate(); }
        });
        anim.start();
    }

    void stop() { anim.cancel(); }

    @Override
    protected void onSizeChanged(int w, int h, int ow, int oh) {
        cx = w / 2f;
        cy = h * 0.42f;
        r = Math.min(w, h) * 0.17f;
        hex.reset();
        for (int i = 0; i < 6; i++) {
            double a = Math.toRadians(-90 + 60 * i);
            float x = cx + (float) (r * Math.cos(a)), y = cy + (float) (r * Math.sin(a));
            if (i == 0) hex.moveTo(x, y); else hex.lineTo(x, y);
        }
        hex.close();
        float u = r / 26f;      // the pulse was designed on a 26-unit hexagon
        pulse.reset();
        pulse.moveTo(cx - 18 * u, cy + 2 * u);
        pulse.lineTo(cx - 9 * u, cy + 2 * u);
        pulse.lineTo(cx - 4.5f * u, cy - 10 * u);
        pulse.lineTo(cx + 1 * u, cy + 12 * u);
        pulse.lineTo(cx + 6 * u, cy - 3 * u);
        pulse.lineTo(cx + 9.5f * u, cy + 2 * u);
        pulse.lineTo(cx + 18 * u, cy + 2 * u);
    }

    @Override
    protected void onDraw(Canvas c) {
        if (r <= 0) return;
        float breathe = 0.5f + 0.5f * (float) Math.sin(t * 2 * Math.PI);

        // soft gold glow behind the logo
        p.setStyle(Paint.Style.FILL);
        p.setShader(new RadialGradient(cx, cy, r * 2.6f, new int[]{0x55F5C451, 0x11F5C451, 0x00000000}, new float[]{0f, 0.55f, 1f}, Shader.TileMode.CLAMP));
        p.setAlpha((int) (150 + 105 * breathe));
        c.drawCircle(cx, cy, r * 2.6f, p);
        p.setAlpha(255);

        // hexagon body
        p.setShader(null);
        p.setColor(0xFF141925);
        c.drawPath(hex, p);

        // hexagon outline with a light that travels round it
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeJoin(Paint.Join.ROUND);
        p.setStrokeWidth(r * 0.13f);
        SweepGradient sweep = new SweepGradient(cx, cy, new int[]{0xFFB8860B, 0xFFF5C451, 0xFFFFF3C4, 0xFFF5C451, 0xFFB8860B}, null);
        android.graphics.Matrix m = new android.graphics.Matrix();
        m.setRotate(t * 360f, cx, cy);
        sweep.setLocalMatrix(m);
        p.setShader(sweep);
        c.drawPath(hex, p);

        // the price pulse draws itself, holds, then starts again
        float prog = Math.min(1f, t / 0.6f);
        pm.setPath(pulse, false);
        part.reset();
        pm.getSegment(0, pm.getLength() * prog, part, true);
        p.setShader(null);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeWidth(r * 0.115f);
        p.setColor(0xFFFFE9A8);
        c.drawPath(part, p);
        p.setStrokeCap(Paint.Cap.BUTT);

        // wordmark
        p.setStyle(Paint.Style.FILL);
        p.setTypeface(Typeface.create("sans-serif-black", Typeface.BOLD));
        p.setTextAlign(Paint.Align.CENTER);
        p.setLetterSpacing(0.42f);
        p.setTextSize(r * 0.62f);
        float ty = cy + r * 2.05f;
        p.setShader(new LinearGradient(cx - r * 1.6f, 0, cx + r * 1.6f, 0, new int[]{0xFFB8860B, 0xFFF5C451, 0xFFFFE9A8, 0xFFF5C451}, null, Shader.TileMode.CLAMP));
        c.drawText("AURIX", cx + r * 0.12f, ty, p);
        p.setShader(null);

        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        p.setLetterSpacing(0.3f);
        p.setTextSize(r * 0.15f);
        p.setColor(MainActivity.MUTE);
        c.drawText("GOLD  \u00B7  BITCOIN  SCALPING  TERMINAL", cx, ty + r * 0.42f, p);

        // three loading dots
        p.setLetterSpacing(0f);
        float dy = ty + r * 1.05f, gap = r * 0.3f;
        for (int i = 0; i < 3; i++) {
            float ph = (t * 3f - i * 0.5f) % 3f;
            if (ph < 0) ph += 3f;
            float a = ph < 1f ? ph : ph < 2f ? 2f - ph : 0f;
            p.setColor(MainActivity.GOLD);
            p.setAlpha((int) (60 + 195 * Math.max(0f, a)));
            c.drawCircle(cx + (i - 1) * gap, dy, r * 0.045f, p);
        }
        p.setAlpha(255);

        if (System.currentTimeMillis() - start > 9000) {
            p.setTextSize(r * 0.16f);
            p.setColor(MainActivity.MUTE);
            c.drawText("Still connecting\u2026", cx, dy + r * 0.5f, p);
        }
    }
}
AURIX_EOF

w 'app/src/main/res/drawable/ic_fg.xml' <<'AURIX_EOF'
<?xml version="1.0" encoding="utf-8"?>
<!-- Launcher foreground: gold hexagon with a price pulse. Drawn inside the 66dp safe zone of the 108dp canvas. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#141925"
        android:pathData="M54,28 L76.5,41 L76.5,67 L54,80 L31.5,67 L31.5,41 Z" />
    <path
        android:fillColor="#00000000"
        android:pathData="M54,28 L76.5,41 L76.5,67 L54,80 L31.5,67 L31.5,41 Z"
        android:strokeColor="#F5C451"
        android:strokeLineJoin="round"
        android:strokeWidth="3.4" />
    <path
        android:fillColor="#00000000"
        android:pathData="M36,56 L45,56 L49.5,44 L55,66 L60,51 L63.5,56 L72,56"
        android:strokeColor="#FFE9A8"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="3" />
</vector>
AURIX_EOF

w 'app/src/main/res/drawable/ic_stat.xml' <<'AURIX_EOF'
<?xml version="1.0" encoding="utf-8"?>
<!-- Status bar icon (single colour, as Android requires). -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#00000000"
        android:pathData="M12,2.5 L20.2,7.25 L20.2,16.75 L12,21.5 L3.8,16.75 L3.8,7.25 Z"
        android:strokeColor="#FFFFFFFF"
        android:strokeLineJoin="round"
        android:strokeWidth="1.6" />
    <path
        android:fillColor="#00000000"
        android:pathData="M6,12.6 L9,12.6 L10.6,8.6 L12.6,16 L14.3,11 L15.5,12.6 L18,12.6"
        android:strokeColor="#FFFFFFFF"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:strokeWidth="1.4" />
</vector>
AURIX_EOF

w 'app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml' <<'AURIX_EOF'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/aurix_bg" />
    <foreground android:drawable="@drawable/ic_fg" />
</adaptive-icon>
AURIX_EOF

w 'app/src/main/res/values/values.xml' <<'AURIX_EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">AURIX</string>

    <color name="aurix_bg">#07080C</color>
    <color name="aurix_panel">#11151F</color>
    <color name="aurix_gold">#F5C451</color>
    <color name="aurix_gold_light">#FFE9A8</color>
    <color name="aurix_up">#19E3A1</color>
    <color name="aurix_mute">#8B96B0</color>

    <style name="AurixTheme" parent="@android:style/Theme.Material.NoActionBar">
        <item name="android:windowBackground">@color/aurix_bg</item>
        <item name="android:statusBarColor">@color/aurix_bg</item>
        <item name="android:navigationBarColor">@color/aurix_bg</item>
        <item name="android:colorAccent">@color/aurix_gold</item>
        <item name="android:windowLightStatusBar">false</item>
    </style>
</resources>
AURIX_EOF

# Fixed development signing key (public on purpose): every build is signed the same, so updates install over the old app.
base64 -d > "$OUT/aurix.keystore" <<'AURIX_EOF'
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
AURIX_EOF

w 'build.gradle' <<'AURIX_EOF'
// AURIX Android app. Open this folder in Android Studio, or run: gradle assembleDebug
plugins {
    id 'com.android.application' version '8.5.2' apply false
}
AURIX_EOF

w 'gradle.properties' <<'AURIX_EOF'
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
android.useAndroidX=true
android.nonTransitiveRClass=true
AURIX_EOF

w 'gradle/wrapper/gradle-wrapper.properties' <<'AURIX_EOF'
distributionBase=GRADLE_USER_HOME
distributionPath=wrapper/dists
distributionUrl=https\://services.gradle.org/distributions/gradle-8.7-bin.zip
zipStoreBase=GRADLE_USER_HOME
zipStorePath=wrapper/dists
AURIX_EOF

w 'settings.gradle' <<'AURIX_EOF'
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "Aurix"
include ':app'
AURIX_EOF

echo "AURIX Android project written to $OUT"
