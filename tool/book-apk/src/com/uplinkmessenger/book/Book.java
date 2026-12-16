package com.uplinkmessenger.book;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.view.Window;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/**
 * Uplink: Under the Hood as an Android app (Matt, 2026-12-15: "can you just make an APK i can download"): the book's
 * page from uplinkmessenger.com in a window of its own, the phone's bars in the page's colour (the page says which, as
 * its theme changes), full screen hiding them, and links out of the book opened in the browser. The page's own worker
 * keeps it, and every chapter played, for reading offline.
 */
public class Book extends Activity {
  static final String HOME = "https://uplinkmessenger.com/docs/under_the_hood/";
  WebView web;

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    web = new WebView(this);
    web.setBackgroundColor(Color.parseColor("#040406"));
    WebSettings s = web.getSettings();
    s.setJavaScriptEnabled(true);
    s.setDomStorageEnabled(true);
    s.setMediaPlaybackRequiresUserGesture(true);
    s.setUserAgentString(s.getUserAgentString() + " UplinkBook/1");
    web.addJavascriptInterface(new Bridge(), "UplinkBook");
    web.setWebViewClient(new WebViewClient() {
      @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
        Uri u = r.getUrl();
        if ("uplinkmessenger.com".equals(u.getHost()) && u.getPath() != null && u.getPath().startsWith("/docs/under_the_hood")) return false;
        try { startActivity(new Intent(Intent.ACTION_VIEW, u)); } catch (Exception e) { }
        return true;
      }
    });
    setContentView(web);
    if (saved != null) web.restoreState(saved); else web.loadUrl(HOME);
  }

  @Override protected void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); web.saveState(out); }

  @Override public void onBackPressed() { if (web.canGoBack()) web.goBack(); else super.onBackPressed(); }

  class Bridge {
    @JavascriptInterface public void bar(final String colour) {
      runOnUiThread(() -> {
        try {
          int c = Color.parseColor(colour.trim());
          Window w = getWindow();
          w.setStatusBarColor(c); w.setNavigationBarColor(c);
          boolean light = (Color.red(c) * 299 + Color.green(c) * 587 + Color.blue(c) * 114) / 1000 > 150;
          int f = w.getDecorView().getSystemUiVisibility();
          f = light ? (f | View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR)
                    : (f & ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR & ~View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
          w.getDecorView().setSystemUiVisibility(f);
        } catch (Exception e) { }
      });
    }
    @JavascriptInterface public void full(final boolean on) {
      runOnUiThread(() -> {
        View d = getWindow().getDecorView();
        int keep = d.getSystemUiVisibility() & (View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        d.setSystemUiVisibility(on ? keep | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_LAYOUT_STABLE : keep);
      });
    }
  }
}
