package com.omeda.arc;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.webkit.CookieManager;
import android.webkit.PermissionRequest;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebStorage;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebViewDatabase;
import android.widget.FrameLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

/**
 * Opens a web shortcut in a bare WebView driven by the remote. Shortcuts with "keep sign-ins" run
 * here, in their own process and WebView profile; private shortcuts run in
 * {@link WebShortcutPrivateActivity}, whose profile is wiped on open and close without touching
 * the kept sign-ins.
 */
public class WebShortcutActivity extends Activity implements VpnGuard.Listener {
    public static final String EXTRA_URL = "url";
    public static final String EXTRA_NAME = "name";
    public static final String EXTRA_KEEP_DATA = "keepData";
    public static final String EXTRA_DESKTOP = "desktop";
    public static final String EXTRA_PACKAGE = "package";
    public static final String EXTRA_VPN_GUARDED = "vpnGuarded";

    private static final long LONG_PRESS_MS = 600;
    private static final long CURSOR_IDLE_MS = 4000;
    private static boolean dataDirSet = false;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private FrameLayout root;
    private WebView webView;
    private CursorView cursor;
    private ProgressBar progress;
    private TextView hint;
    private FrameLayout fullscreenHolder;
    private View customView;
    private WebChromeClient.CustomViewCallback customViewCallback;

    private boolean keepData;
    private boolean vpnGuarded;
    private String shortcutPackage;
    private boolean cursorMode = true;
    private float cursorX;
    private float cursorY;
    private float density;

    private long okDownAt = -1;
    private boolean okLongHandled;
    private long backDownAt = -1;
    private boolean backLongHandled;

    private final Runnable hideHint = () -> hint.animate().alpha(0f).setDuration(300).start();
    private final Runnable dimCursor = () -> cursor.animate().alpha(0.15f).setDuration(400).start();

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (!dataDirSet && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                WebView.setDataDirectorySuffix(dataDirectorySuffix());
            } catch (IllegalStateException ignored) {
                // WebView already started in this process
            }
            dataDirSet = true;
        }
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        density = getResources().getDisplayMetrics().density;

        Intent intent = getIntent();
        keepData = keepsData();
        shortcutPackage = intent.getStringExtra(EXTRA_PACKAGE);
        setVpnGuarded(intent.getBooleanExtra(EXTRA_VPN_GUARDED, false));
        String name = intent.getStringExtra(EXTRA_NAME);
        if (name != null) setTitle(name);

        if (!keepData) clearSiteData();

        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);

        webView = new WebView(this);
        configure(webView, intent.getBooleanExtra(EXTRA_DESKTOP, false));
        root.addView(webView, match());

        progress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progress.setMax(100);
        progress.setVisibility(View.GONE);
        root.addView(progress, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(4), Gravity.TOP));

        cursor = new CursorView(this);
        root.addView(cursor, new FrameLayout.LayoutParams(dp(22), dp(22)));

        hint = new TextView(this);
        hint.setTextColor(Color.WHITE);
        hint.setTextSize(13);
        hint.setPadding(dp(14), dp(8), dp(14), dp(8));
        hint.setBackgroundColor(0xCC000000);
        FrameLayout.LayoutParams hintParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        hintParams.bottomMargin = dp(24);
        root.addView(hint, hintParams);

        fullscreenHolder = new FrameLayout(this);
        fullscreenHolder.setBackgroundColor(Color.BLACK);
        fullscreenHolder.setVisibility(View.GONE);
        root.addView(fullscreenHolder, match());

        setContentView(root);
        root.post(() -> {
            cursorX = root.getWidth() / 2f;
            cursorY = root.getHeight() / 2f;
            placeCursor();
        });
        showHint("Arrows move the pointer, OK clicks. Hold OK for key mode. Back goes back, hold Back to close.");

        String url = intent.getStringExtra(EXTRA_URL);
        if (url != null) webView.loadUrl(url);
    }

    /** WebView allows one data directory per process, so each profile has its own process. */
    protected String dataDirectorySuffix() {
        return "webshortcuts";
    }

    protected boolean keepsData() {
        return true;
    }

    private void setVpnGuarded(boolean guarded) {
        if (guarded == vpnGuarded) return;
        vpnGuarded = guarded;
        if (guarded) {
            VpnGuard.start(this);
            VpnGuard.addListener(this);
        } else {
            VpnGuard.removeListener(this);
        }
    }

    private void applyUserAgent(WebSettings s, boolean desktop) {
        if (!desktop) {
            s.setUserAgentString(null);
            return;
        }
        s.setUserAgentString(WebSettings.getDefaultUserAgent(this)
                .replaceAll("\\(Linux; Android [^)]*\\)", "(X11; Linux x86_64)")
                .replace(" Mobile", "")
                .replaceAll(" wv\\)", ")"));
    }

    private void configure(WebView view, boolean desktop) {
        WebSettings s = view.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setSupportMultipleWindows(false);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setGeolocationEnabled(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE);
        s.setBuiltInZoomControls(false);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(desktop);
        applyUserAgent(s, desktop);
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(view, keepData);

        view.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
                String scheme = request.getUrl().getScheme();
                if ("http".equals(scheme) || "https".equals(scheme)) return false;
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, request.getUrl()));
                } catch (Exception ignored) {
                    // no app for this link
                }
                return true;
            }
        });
        view.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView v, int newProgress) {
                progress.setProgress(newProgress);
                progress.setVisibility(newProgress >= 100 ? View.GONE : View.VISIBLE);
            }

            @Override
            public void onShowCustomView(View view, CustomViewCallback callback) {
                if (customView != null) {
                    callback.onCustomViewHidden();
                    return;
                }
                customView = view;
                customViewCallback = callback;
                fullscreenHolder.addView(view, match());
                fullscreenHolder.setVisibility(View.VISIBLE);
                cursor.setVisibility(View.GONE);
                hideSystemBars();
            }

            @Override
            public void onHideCustomView() {
                if (customView == null) return;
                fullscreenHolder.removeView(customView);
                fullscreenHolder.setVisibility(View.GONE);
                customView = null;
                customViewCallback = null;
                cursor.setVisibility(cursorMode ? View.VISIBLE : View.GONE);
            }

            @Override
            public void onPermissionRequest(PermissionRequest request) {
                request.deny();
            }
        });
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        int code = event.getKeyCode();
        boolean down = event.getAction() == KeyEvent.ACTION_DOWN;

        if (code == KeyEvent.KEYCODE_BACK || code == KeyEvent.KEYCODE_ESCAPE) {
            if (down) {
                if (event.getRepeatCount() == 0) {
                    backDownAt = event.getEventTime();
                    backLongHandled = false;
                } else if (!backLongHandled && event.getEventTime() - backDownAt >= LONG_PRESS_MS) {
                    backLongHandled = true;
                    finish();
                }
            } else if (!backLongHandled && backDownAt >= 0) {
                backDownAt = -1;
                goBack();
            }
            return true;
        }

        if (customView != null) return handleFullscreenKey(event);

        boolean ok = code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER
                || code == KeyEvent.KEYCODE_NUMPAD_ENTER;
        if (ok) {
            if (down) {
                if (event.getRepeatCount() == 0) {
                    okDownAt = event.getEventTime();
                    okLongHandled = false;
                } else if (!okLongHandled && event.getEventTime() - okDownAt >= LONG_PRESS_MS) {
                    okLongHandled = true;
                    setCursorMode(!cursorMode);
                }
            } else if (!okLongHandled && okDownAt >= 0) {
                okDownAt = -1;
                if (cursorMode) {
                    tapAtCursor();
                } else {
                    long now = SystemClock.uptimeMillis();
                    webView.dispatchKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER, 0));
                    webView.dispatchKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER, 0));
                }
            }
            return true;
        }

        if (cursorMode) {
            int dx = 0, dy = 0;
            switch (code) {
                case KeyEvent.KEYCODE_DPAD_LEFT -> dx = -1;
                case KeyEvent.KEYCODE_DPAD_RIGHT -> dx = 1;
                case KeyEvent.KEYCODE_DPAD_UP -> dy = -1;
                case KeyEvent.KEYCODE_DPAD_DOWN -> dy = 1;
                default -> {
                    return super.dispatchKeyEvent(event);
                }
            }
            if (down) moveCursor(dx, dy, event.getRepeatCount());
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    private boolean handleFullscreenKey(KeyEvent event) {
        if (event.getAction() != KeyEvent.ACTION_DOWN) return true;
        switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER ->
                    runOnVideo("v.paused ? v.play() : v.pause();");
            case KeyEvent.KEYCODE_DPAD_LEFT -> runOnVideo("v.currentTime = Math.max(0, v.currentTime - 10);");
            case KeyEvent.KEYCODE_DPAD_RIGHT -> runOnVideo("v.currentTime = v.currentTime + 10;");
            default -> {
                return super.dispatchKeyEvent(event);
            }
        }
        return true;
    }

    private void runOnVideo(String body) {
        webView.evaluateJavascript("(function(){var f=document.fullscreenElement||document.webkitFullscreenElement;"
                + "var v=f&&f.tagName==='VIDEO'?f:(f&&f.querySelector('video'))||document.querySelector('video');"
                + "if(v){" + body + "}})()", null);
    }

    private void goBack() {
        if (customView != null) {
            WebChromeClient.CustomViewCallback cb = customViewCallback;
            if (cb != null) cb.onCustomViewHidden();
            webView.evaluateJavascript("document.exitFullscreen&&document.fullscreenElement&&document.exitFullscreen()", null);
        } else if (webView.canGoBack()) {
            webView.goBack();
        } else {
            finish();
        }
    }

    private void setCursorMode(boolean on) {
        cursorMode = on;
        cursor.setVisibility(on ? View.VISIBLE : View.GONE);
        if (on) {
            placeCursor();
            showHint("Pointer mode. Hold OK for key mode.");
        } else {
            webView.requestFocus();
            showHint("Key mode: arrows move between links. Hold OK for the pointer.");
        }
    }

    private void moveCursor(int dx, int dy, int repeat) {
        float step = dp(10) * Math.min(1f + repeat * 0.4f, 5f);
        float nx = cursorX + dx * step;
        float ny = cursorY + dy * step;
        float maxX = root.getWidth() - 1;
        float maxY = root.getHeight() - 1;
        float edge = dp(12);
        int scrollX = 0, scrollY = 0;
        if (nx < edge) scrollX = -1; else if (nx > maxX - edge) scrollX = 1;
        if (ny < edge) scrollY = -1; else if (ny > maxY - edge) scrollY = 1;
        cursorX = Math.max(0, Math.min(maxX, nx));
        cursorY = Math.max(0, Math.min(maxY, ny));
        placeCursor();
        if (scrollX != 0 || scrollY != 0) scrollPage(scrollX * step * 2, scrollY * step * 2);
    }

    @SuppressWarnings("deprecation")
    private void scrollPage(float dxPx, float dyPx) {
        float scale = webView.getScale();
        if (scale <= 0) scale = density;
        String js = "(function(x,y,dx,dy){var e=document.elementFromPoint(x,y);"
                + "while(e&&e!==document.body&&e!==document.documentElement){var s=getComputedStyle(e);"
                + "var oy=/(auto|scroll)/.test(s.overflowY)&&e.scrollHeight>e.clientHeight;"
                + "var ox=/(auto|scroll)/.test(s.overflowX)&&e.scrollWidth>e.clientWidth;"
                + "if((dy&&oy)||(dx&&ox)){e.scrollBy(dx,dy);return;}e=e.parentElement;}"
                + "window.scrollBy(dx,dy);})("
                + (cursorX / scale) + "," + (cursorY / scale) + "," + (dxPx / scale) + "," + (dyPx / scale) + ")";
        webView.evaluateJavascript(js, null);
    }

    private void tapAtCursor() {
        long t = SystemClock.uptimeMillis();
        MotionEvent downEvent = MotionEvent.obtain(t, t, MotionEvent.ACTION_DOWN, cursorX, cursorY, 0);
        downEvent.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        MotionEvent upEvent = MotionEvent.obtain(t, t + 50, MotionEvent.ACTION_UP, cursorX, cursorY, 0);
        upEvent.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        webView.dispatchTouchEvent(downEvent);
        webView.dispatchTouchEvent(upEvent);
        downEvent.recycle();
        upEvent.recycle();
        cursor.animate().scaleX(0.7f).scaleY(0.7f).setDuration(80)
                .withEndAction(() -> cursor.animate().scaleX(1f).scaleY(1f).setDuration(80).start()).start();
    }

    private void placeCursor() {
        cursor.setTranslationX(cursorX - cursor.getWidth() / 2f);
        cursor.setTranslationY(cursorY - cursor.getHeight() / 2f);
        cursor.animate().cancel();
        cursor.setAlpha(1f);
        handler.removeCallbacks(dimCursor);
        handler.postDelayed(dimCursor, CURSOR_IDLE_MS);
    }

    private void showHint(String text) {
        hint.setText(text);
        hint.animate().cancel();
        hint.setAlpha(1f);
        handler.removeCallbacks(hideHint);
        handler.postDelayed(hideHint, 4500);
    }

    private void hideSystemBars() {
        fullscreenHolder.setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    private void clearSiteData() {
        CookieManager.getInstance().removeAllCookies(null);
        CookieManager.getInstance().flush();
        WebStorage.getInstance().deleteAllData();
        WebViewDatabase db = WebViewDatabase.getInstance(this);
        db.clearHttpAuthUsernamePassword();
        db.clearFormData();
    }

    @Override
    public void onVpnChanged(boolean up) {
        // Same as for apps: a guarded shortcut must not keep loading without the VPN.
        if (!up && !VpnGuard.MODE_WARN.equals(VpnGuard.mode(this))) runOnUiThread(() -> {
            if (webView != null) webView.stopLoading();
            android.widget.Toast.makeText(this, "VPN disconnected, closed " + getTitle(), android.widget.Toast.LENGTH_LONG).show();
            finish();
        });
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        // The activity is reused across shortcuts, so take over the new shortcut's settings too.
        String pkg = intent.getStringExtra(EXTRA_PACKAGE);
        boolean otherShortcut = pkg == null ? shortcutPackage != null : !pkg.equals(shortcutPackage);
        shortcutPackage = pkg;
        if (otherShortcut && !keepData) {
            webView.stopLoading();
            webView.clearCache(true);
            clearSiteData();
        }
        setVpnGuarded(intent.getBooleanExtra(EXTRA_VPN_GUARDED, false));
        String name = intent.getStringExtra(EXTRA_NAME);
        if (name != null) setTitle(name);
        boolean desktop = intent.getBooleanExtra(EXTRA_DESKTOP, false);
        webView.getSettings().setLoadWithOverviewMode(desktop);
        applyUserAgent(webView.getSettings(), desktop);
        String url = intent.getStringExtra(EXTRA_URL);
        if (url != null) {
            webView.loadUrl(url);
            webView.clearHistory();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        webView.onResume();
    }

    @Override
    protected void onPause() {
        webView.onPause();
        super.onPause();
    }

    @Override
    protected void onStop() {
        super.onStop();
        // Leaving (Home, another app) ends the session, so nothing lingers in the background.
        if (!isChangingConfigurations() && !isFinishing()) finish();
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        if (vpnGuarded) VpnGuard.removeListener(this);
        if (webView != null) {
            webView.stopLoading();
            webView.clearHistory();
            webView.clearFormData();
            if (keepData) {
                // The HTTP cache stays so the next start is quicker on the slow device.
                CookieManager.getInstance().flush();
            } else {
                webView.clearCache(true);
                clearSiteData();
            }
            root.removeView(webView);
            webView.destroy();
            webView = null;
        }
        super.onDestroy();
    }

    private int dp(float v) {
        return Math.round(v * density);
    }

    private static FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    /** Round pointer: white ring with a dark outline so it shows on any page. */
    private static class CursorView extends View {
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint ring = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint outline = new Paint(Paint.ANTI_ALIAS_FLAG);

        CursorView(Context context) {
            super(context);
            float d = context.getResources().getDisplayMetrics().density;
            fill.setColor(0x55FFB300);
            ring.setColor(Color.WHITE);
            ring.setStyle(Paint.Style.STROKE);
            ring.setStrokeWidth(2.5f * d);
            outline.setColor(0xAA000000);
            outline.setStyle(Paint.Style.STROKE);
            outline.setStrokeWidth(1.2f * d);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float cx = getWidth() / 2f;
            float cy = getHeight() / 2f;
            float r = Math.min(cx, cy) - outline.getStrokeWidth() - ring.getStrokeWidth() / 2f;
            canvas.drawCircle(cx, cy, r, fill);
            canvas.drawCircle(cx, cy, r, ring);
            canvas.drawCircle(cx, cy, r + ring.getStrokeWidth() / 2f + outline.getStrokeWidth() / 2f, outline);
        }
    }
}
