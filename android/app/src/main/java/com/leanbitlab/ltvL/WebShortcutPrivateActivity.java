package com.omeda.arc;

/** Web shortcut without "keep sign-ins": own process and WebView profile, wiped on open and close. */
public class WebShortcutPrivateActivity extends WebShortcutActivity {
    @Override
    protected String dataDirectorySuffix() {
        return "webprivate";
    }

    @Override
    protected boolean keepsData() {
        return false;
    }
}
