import AVFoundation
import SwiftUI
import WebKit
import UIKit

final class WebViewModel: NSObject, ObservableObject {
    let homeURL = URL(string: "https://www.kuaishou.com/new-reco")!
    static let mobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) " +
        "Version/18.0 Mobile/15E148 Safari/604.1"
    static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) " +
        "Version/18.0 Safari/605.1.15"

    @Published var showMenu = false
    @Published var showSplash = true
    @Published var progress: Double = 0
    @Published var isLoading = false
    @Published var backdropColor: Color = .black
    @Published var backdropIsDark = true
    // Default desktop UA: mobile UA gets redirected to the app-download
    // landing page with no feed. Stored choice wins after first toggle.
    @Published var desktopMode: Bool =
        UserDefaults.standard.object(forKey: "desktopMode") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "desktopMode") {
        didSet { UserDefaults.standard.set(desktopMode, forKey: "desktopMode") }
    }

    @Published var playbackRate: Double =
        UserDefaults.standard.object(forKey: "playbackRate") == nil
        ? 1
        : UserDefaults.standard.double(forKey: "playbackRate")
    @Published var diagText: String = "诊断：等待页面回报…"
    @Published var soundOn: Bool =
        UserDefaults.standard.object(forKey: "soundOn") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "soundOn")
    // Mirror of the page localStorage value (ksSwipeSensitivity);
    // default sensitive per user feedback that v1.0.6 needed too
    // large a swipe. Diag syncs it back if localStorage differs.
    @Published var swipeSensitivity: String =
        UserDefaults.standard.string(forKey: "swipeSensitivity")
        ?? "sensitive"

    func setRate(_ r: Double) {
        playbackRate = r
        UserDefaults.standard.set(r, forKey: "playbackRate")
        webView?.evaluateJavaScript("window.ksSetRate && ksSetRate(\(r))")
        refreshDiag()
    }
    func setSound(_ on: Bool) {
        soundOn = on
        UserDefaults.standard.set(on, forKey: "soundOn")
        webView?.evaluateJavaScript(
            "window.ksSetSound && ksSetSound(\(on ? "true" : "false"))")
        refreshDiag()
    }

    func setSwipeSensitivity(_ level: String) {
        swipeSensitivity = level
        UserDefaults.standard.set(level, forKey: "swipeSensitivity")
        webView?.evaluateJavaScript(
            "window.ksSetSwipeSensitivity && " +
            "ksSetSwipeSensitivity('\(level)')")
        refreshDiag()
    }
    func refreshDiag() {
        webView?.evaluateJavaScript("window.ksDiag && ksDiag()")
    }
    func applyDiag(_ d: [String: Any]) {
        let rate = (d["rate"] as? NSNumber)?.doubleValue ?? 0
        let muted = (d["muted"] as? NSNumber)?.boolValue ?? true
        let paused = (d["paused"] as? NSNumber)?.boolValue ?? true
        let desired = (d["desiredRate"] as? NSNumber)?.doubleValue
            ?? playbackRate
        let sound = (d["soundOn"] as? NSNumber)?.boolValue ?? soundOn
        // Page speed menu may have adopted a new rate: sync menu state
        // (state only, no JS call back, to avoid loops).
        if abs(desired - playbackRate) > 0.001 {
            playbackRate = desired
            UserDefaults.standard.set(desired, forKey: "playbackRate")
        }
        if sound != soundOn {
            soundOn = sound
            UserDefaults.standard.set(sound, forKey: "soundOn")
        }
        if let sens = d["swipeSensitivity"] as? String,
           ["sensitive", "standard", "dull"].contains(sens),
           sens != swipeSensitivity {
            swipeSensitivity = sens
            UserDefaults.standard.set(sens, forKey: "swipeSensitivity")
        }
        let swipe = d["swipe"] as? String ?? "none"
        let swipes = (d["swipes"] as? NSNumber)?.intValue ?? 0
        let comments = d["comments"] as? String ?? "closed"
        let commentsSource = d["commentsSource"] as? String ?? "none"
        diagText = String(
            format: "实际倍速 %gx（设定 %gx）· %@ · %@ · 滑动切换 %@×%d"
                + " · 评论%@（%@）",
            rate, desired, muted ? "静音中" : "有声",
            paused ? "暂停" : "播放中", swipe, swipes,
            comments == "open" ? "开" : "关", commentsSource)
    }

    weak var webView: WKWebView?
    var redirectGuardCount = 0
    private var splashTimeout: DispatchWorkItem?

    func loadHome() {
        showSplashScreen()
        webView?.load(URLRequest(url: homeURL))
    }
    func navigate(to urlString: String) {
        guard let url = URL(string: urlString) else { return }
        showSplashScreen()
        webView?.load(URLRequest(url: url))
    }
    // Login entry lives in the (now hidden) left sidebar; click it in-page
    // so the official login modal opens. Fall back to home + retry once.
    func openLogin() {
        let js = "window.ksLogin ? ksLogin() : false"
        webView?.evaluateJavaScript(js) { [weak self] result, _ in
            if (result as? Bool) != true {
                self?.loadHome()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    self?.webView?.evaluateJavaScript(js)
                }
            }
        }
    }
    func reload() {
        showSplashScreen()
        webView?.reload()
    }
    func toggleUA() {
        desktopMode.toggle()
        webView?.customUserAgent = desktopMode ? Self.desktopUA : Self.mobileUA
        reload()
    }
    func openInSafari() {
        UIApplication.shared.open(webView?.url ?? homeURL)
    }
    func clearCache() {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeServiceWorkerRegistrations
        ]
        WKWebsiteDataStore.default().removeData(
            ofTypes: types, modifiedSince: .distantPast
        ) { [weak self] in DispatchQueue.main.async { self?.reload() } }
    }
    func goBackOrHome() {
        guard let webView else { return }
        if webView.canGoBack { webView.goBack() } else { loadHome() }
    }
    func showSplashScreen() {
        showSplash = true
        splashTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showSplash = false }
        splashTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }
    func hideSplash() {
        splashTimeout?.cancel()
        showSplash = false
    }
    func applyBackdrop(rgb: [Double]) {
        guard rgb.count >= 3 else { return }
        let r = rgb[0] / 255, g = rgb[1] / 255, b = rgb[2] / 255
        backdropColor = Color(red: r, green: g, blue: b)
        backdropIsDark = (0.299 * r + 0.587 * g + 0.114 * b) < 0.55
    }
}

struct WebView: UIViewRepresentable {
    let model: WebViewModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true

        let scripts: [(String, WKUserScriptInjectionTime)] = [
            (Self.layoutScript, .atDocumentStart),
            (Self.playerScript, .atDocumentEnd),
            (Self.optimizeScript, .atDocumentEnd),
            (Self.bgScript, .atDocumentEnd),
            (Self.readyScript, .atDocumentEnd)
        ]
        for (src, time) in scripts {
            config.userContentController.addUserScript(WKUserScript(
                source: src, injectionTime: time, forMainFrameOnly: true))
        }
        config.userContentController.add(context.coordinator, name: "bgcolor")
        config.userContentController.add(context.coordinator, name: "ready")
        config.userContentController.add(context.coordinator, name: "diag")

        // Background audio + sound even with silent switch on
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = model.desktopMode
            ? WebViewModel.desktopUA : WebViewModel.mobileUA
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        model.webView = webView
        context.coordinator.observe(webView)
        context.coordinator.installEdgeGestures(on: webView)
        model.showSplashScreen()
        webView.load(URLRequest(url: model.homeURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    // Fullscreen layout restructure for feed pages (new-reco / myFollow),
    // injected at document start so first layout is already fullscreen.
    // Scoped with :has(.swiper-feed) so search/profile/live pages keep
    // their own layout. Each rule is independent: hiding the top navbar
    // and left sidebar only; the video, right action rail, author/title
    // and bottom controls are kept and re-anchored, never hidden.
    // Login modal is body-level and untouched; the hidden sidebar's
    // login button stays in the DOM for ksLogin() to click.
    static let layoutScript = """
    (function() {
      var css = [
        'body.ks-feed .navbar{display:none!important}',
        'body.ks-feed .wb-left{display:none!important}',
        'body.ks-feed .light-bg{display:none!important}',
        'body.ks-feed{background:#000!important;overflow:hidden!important}',
        'body.ks-feed .workbench{height:100dvh!important;overflow:hidden!important;background:#000!important}',
        'body.ks-feed main{min-width:0!important;min-height:0!important;height:100dvh!important;display:block!important}',
        'body.ks-feed .wb-right{width:100vw!important;height:100dvh!important}',
        // Height chain MUST stay 100dvh (v1.0.2 proven). v1.0.3 changed
        // these to 100% for the comment sheet, but .video-sidebar-layout
        // has no definite height, so the percentage collapsed to 0 and
        // the feed went black. Do not reintroduce percentage heights here.
        'body.ks-feed .wb-container{padding:0!important;height:100dvh!important}',
        'body.ks-feed .wb-content{border-radius:0!important;height:100dvh!important;overflow:hidden!important}',
        'body.ks-feed .swiper-feed{width:100vw!important;height:100dvh!important}',
        'body.ks-feed .swiper-slide{width:100vw!important;height:100dvh!important}',
        // Swipe switching (v1.0.6): the desktop swiper is built for
        // mouse wheel / keyboard / arrows; touch drags either fall
        // under its threshold or get eaten as page scroll, so several
        // swipes were needed per video. touch-action:none hands every
        // touchmove to JS (our own swipe handler in playerScript)
        // instead of the browser's scroll/zoom handling, and
        // overscroll-behavior stops bounce chaining. Controls, rail,
        // caption and comment sheet keep their own touch handling --
        // they are separate elements above the video surface.
        'body.ks-feed .swiper-feed,body.ks-feed .swiper-wrapper,body.ks-feed .swiper-slide,body.ks-feed .video-container,body.ks-feed .VideoPlayer,body.ks-feed .VideoPlayer video{touch-action:none!important;overscroll-behavior:none!important}',
        'body.ks-feed .video-container,body.ks-feed .VideoPlayer{width:100vw!important;height:100dvh!important;min-width:0!important;background:#000!important}',
        'body.ks-feed .VideoPlayer video{width:100%!important;height:100%!important;object-fit:cover!important}',
        // Right action rail: avatar/like/comment/collect/share, bottom-right
        'body.ks-feed .video-interact-panel{position:absolute!important;right:6px!important;bottom:104px!important;left:auto!important;top:auto!important;z-index:30!important;font-size:13px!important;text-shadow:0 1px 4px rgba(0,0,0,.6)}',
        // Author + title, bottom-left above controls
        'body.ks-feed .caption{position:absolute!important;left:12px!important;right:84px!important;bottom:72px!important;top:auto!important;z-index:30!important;font-size:15px!important;line-height:1.45!important;text-shadow:0 1px 4px rgba(0,0,0,.6)}',
        // Playback controls: shrunk, pinned to bottom incl. safe area
        'body.ks-feed .control-wrapper{position:absolute!important;left:0!important;right:0!important;bottom:0!important;top:auto!important;z-index:31!important;font-size:12px!important;padding-bottom:env(safe-area-inset-bottom)!important}',
        // Prev/next arrows: bigger touch target, right edge
        'body.ks-feed .prev-btn,body.ks-feed .next-btn{width:40px!important;height:40px!important;z-index:30!important}',
        // Comment panel as bottom sheet overlay: video keeps playing
        // full-height behind it, top ~45% stays visible, comments
        // occupy the lower ~55% and scroll inside. Fixed positioning
        // only -- do NOT restructure the desktop flex row into a
        // column (v1.0.3 did, and the feed height collapsed to black).
        'body.ks-feed .video-sidebar-layout{--sidebar-width:100vw!important}',
        'body.ks-feed .video-sidebar-layout .sidebar{position:fixed!important;left:0!important;right:0!important;bottom:0!important;top:auto!important;width:100vw!important;height:0!important;z-index:35!important;transition:height .3s ease!important;border-radius:16px 16px 0 0!important;overflow:hidden!important;touch-action:pan-y!important}',
        'body.ks-feed .video-sidebar-layout .sidebar.isExpand,body.ks-feed .video-sidebar-layout .sidebar.ks-sheet-open{width:100vw!important;height:55dvh!important;background:#16161a!important}',
        // v1.0.8: shell owns the open state (ks-sheet-open). If the page
        // hides sheet content with a transform/visibility until its own
        // expand state, force it visible while our sheet is open.
        'body.ks-feed .video-sidebar-layout .sidebar.ks-sheet-open .content-hider,body.ks-feed .video-sidebar-layout .sidebar.ks-sheet-open .content{transform:none!important;visibility:visible!important;opacity:1!important}',
        'body.ks-feed .video-sidebar-layout .sidebar .content-hider{width:100vw!important;height:100%!important}',
        'body.ks-feed .video-sidebar-layout .sidebar .content-hider .content{width:100vw!important;height:100%!important}',
        'body.ks-feed .comment-side .comment-list{overflow-y:auto!important;-webkit-overflow-scrolling:touch!important;overscroll-behavior:contain!important;padding-bottom:env(safe-area-inset-bottom)!important}',
        // Expand/close button would sit offscreen (left:-73px desktop);
        // pin it as a visible close chip at the sheet top-right.
        'body.ks-feed .video-sidebar-layout .sidebar .expand-btn{left:auto!important;right:10px!important;top:8px!important;z-index:40!important;transform:none!important}',
        'body.ks-feed .video-sidebar-layout .sidebar:not(.isExpand):not(.ks-sheet-open) .expand-btn{display:none!important}',
        // While comments are open, keep the sheet clean: hide caption,
        // action rail and controls (they return when the sheet closes)
        'body.ks-comments-open .caption,body.ks-comments-open .video-interact-panel,body.ks-comments-open .control-wrapper{display:none!important}',
        // Drag handle injected by player script
        '#ks-sheet-handle{position:absolute;top:0;left:0;right:0;height:26px;z-index:39;display:flex;align-items:flex-start;justify-content:center;padding-top:7px;touch-action:none}',
        '#ks-sheet-handle i{display:block;width:44px;height:5px;border-radius:3px;background:rgba(255,255,255,.45)}',
        // Speed/volume popups: desktop hover menus were clipped by
        // overflow:hidden ancestors and opened offscreen; anchor them
        // above the control bar, inside the screen, touch-sized.
        'body.ks-feed .control-wrapper{overflow:visible!important}',
        'body.ks-feed .control-wrapper [class*="menu"],body.ks-feed .control-wrapper [class*="popup"],body.ks-feed .control-wrapper [class*="popover"],body.ks-feed .control-wrapper [class*="dropdown"],body.ks-feed .control-wrapper [class*="speed"],body.ks-feed .control-wrapper [class*="rate"]{bottom:54px!important;top:auto!important;right:8px!important;left:auto!important;z-index:60!important;max-width:92vw!important}',
        'body.ks-feed .control-wrapper button,body.ks-feed .control-wrapper [class*="btn"]{min-width:40px!important;min-height:40px!important}',
        // Progress bar: taller touch target for dragging
        'body.ks-feed .control-wrapper [class*="progress"]{min-height:18px!important;touch-action:none!important}',
        // Caption clamp with tap-to-expand (ks-expanded toggled in JS)
        'body.ks-feed .caption:not(.ks-expanded){display:-webkit-box!important;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden!important}',
        // Landscape: show whole frame instead of cropping
        '@media (orientation:landscape){body.ks-feed .VideoPlayer video{object-fit:contain!important}}',
        // Non-feed pages (search/profile/live): stop horizontal overflow
        'html,body{overflow-x:hidden!important}',
        'body:not(.ks-feed) main,body:not(.ks-feed) .wb-right,body:not(.ks-feed) .wb-container{min-width:0!important;width:auto!important;max-width:100vw!important}',
        'body:not(.ks-feed) img,body:not(.ks-feed) video{max-width:100%!important}',
        // Login modal must fit the phone width on every page
        '[class*="login-modal"],[class*="LoginModal"]{max-width:94vw!important}'
      ].join('\\n');
      function inject() {
        if (document.getElementById('ks-layout')) return;
        var s = document.createElement('style');
        s.id = 'ks-layout';
        s.textContent = css;
        (document.head || document.documentElement).appendChild(s);
      }
      inject();
      // Perf (v1.0.5): CSS keys off body.ks-feed / body.ks-comments-open
      // classes instead of body:has(...) selectors. :has() invalidation
      // re-evaluates on every DOM mutation, and the swiper mutates the
      // DOM constantly while sliding -- that was a main jank source.
      var sidebarEl = null;
      function markFeed() {
        if (!document.body) return;
        var feed = !!document.querySelector('.swiper-feed');
        if (document.body.classList.contains('ks-feed') !== feed) {
          document.body.classList.toggle('ks-feed', feed);
        }
        var side = document.querySelector(
          '.video-sidebar-layout .sidebar');
        if (side !== sidebarEl) {
          sidebarEl = side;
          if (side) {
            new MutationObserver(markFeed).observe(side,
              { attributes: true, attributeFilter: ['class'] });
          }
        }
        var open = !!(side && (side.classList.contains('isExpand') ||
          side.classList.contains('ks-sheet-open')));
        if (document.body.classList.contains('ks-comments-open') !== open) {
          document.body.classList.toggle('ks-comments-open', open);
        }
      }
      var markPending = false;
      function scheduleMark() {
        if (markPending) return;
        markPending = true;
        requestAnimationFrame(function() {
          markPending = false;
          inject();
          markFeed();
        });
      }
      markFeed();
      new MutationObserver(scheduleMark).observe(document.documentElement,
        { childList: true, subtree: false });
      document.addEventListener('DOMContentLoaded', scheduleMark);
      window.addEventListener('popstate', scheduleMark);
      setInterval(markFeed, 1000);
      // Menu login entry: click the page's own login button (in the
      // hidden sidebar, still in DOM) so the official modal opens.
      window.ksLogin = function() {
        var btn = document.querySelector('.sidebar-login-button');
        if (!btn) {
          var els = document.querySelectorAll('span,button,a,div');
          for (var i = 0; i < els.length; i++) {
            if (els[i].children.length === 0 &&
                (els[i].innerText || '').trim() === '立即登录') {
              btn = els[i]; break;
            }
          }
        }
        if (btn) { btn.click(); return true; }
        return false;
      };
    })();
    """

    // Sound + rate enforcement + comment-sheet gestures (v1.0.5 deep fix).
    //
    // Why v1.0.4 failed on device:
    // - Rate: only playbackRate was set, never defaultPlaybackRate, so
    //   every src change / new slide reset to 1x; and if the page player
    //   resets rate in its own ratechange handling, a 900ms patrol loses
    //   the fight. Now: desired rate is enforced on play/loadeddata/
    //   canplay/ratechange + a 400ms patrol, defaultPlaybackRate is set
    //   too, and a correction budget stops ping-pong loops.
    // - Mute: each video was unmuted only once (WeakSet), but the page
    //   sets muted=true when it starts autoplay, after our unmute, and
    //   it was never corrected again. Now muted state is patrolled
    //   continuously while sound is on in the shell menu; if unmuting
    //   makes playback get refused (pause right after), we re-mute,
    //   resume, and unmute on the next touch instead.
    // - The page's own speed menu stays usable: clicks inside the
    //   control bar's speed/rate area open a 3s window where a
    //   ratechange is adopted as the new desired rate (and synced back
    //   to the shell menu) instead of being corrected away.
    static let playerScript = """
    (function() {
      var desiredRate = parseFloat(localStorage.getItem('ksRate') || '1');
      if (isNaN(desiredRate) || desiredRate <= 0) desiredRate = 1;
      var soundOn = localStorage.getItem('ksSound') !== '0';
      var needTouch = false;      // unmute refused; wait for a touch
      var pageMenuUntil = 0;      // page speed-menu adoption window
      var corrections = [];       // timestamps, anti ping-pong budget
      var lastDiag = '';

      function videos() {
        return document.querySelectorAll('video');
      }
      function playingVideo() {
        var found = null;
        videos().forEach(function(v) {
          if (!v.paused && v.readyState >= 2) found = v;
        });
        return found || document.querySelector('video');
      }
      function postDiag() {
        var v = playingVideo();
        var d = {
          rate: v ? Math.round(v.playbackRate * 100) / 100 : 0,
          muted: v ? !!v.muted : true,
          paused: v ? !!v.paused : true,
          desiredRate: desiredRate,
          soundOn: soundOn,
          videos: videos().length,
          swipe: (typeof swipeMethod !== 'undefined' && swipeMethod) ||
            'none',
          swipes: (typeof swipeCount !== 'undefined' && swipeCount) || 0,
          swipeSensitivity: (typeof swipeSensitivity !== 'undefined' &&
            swipeSensitivity) || 'sensitive',
          comments: (typeof commentsDesired !== 'undefined' &&
            commentsDesired) ? 'open' : 'closed',
          commentsSource: (typeof commentsSource !== 'undefined' &&
            commentsSource) || 'none'
        };
        var key = JSON.stringify(d);
        if (key !== lastDiag) {
          lastDiag = key;
          try {
            window.webkit.messageHandlers.diag.postMessage(d);
          } catch (e) {}
        }
        return d;
      }
      window.ksDiag = function() { lastDiag = ''; return postDiag(); };

      function budgetOK() {
        var now = Date.now();
        corrections = corrections.filter(function(t) {
          return now - t < 3000;
        });
        if (corrections.length >= 12) return false;
        corrections.push(now);
        return true;
      }

      function enforceRate(v) {
        try {
          if (v.defaultPlaybackRate !== desiredRate) {
            v.defaultPlaybackRate = desiredRate;
          }
          if (Math.abs(v.playbackRate - desiredRate) > 0.01) {
            v.playbackRate = desiredRate;
          }
        } catch (e) {}
      }
      function enforceSound(v) {
        if (!soundOn || needTouch) return;
        if (v.muted && !v.paused && v.readyState >= 2) {
          var wasPlaying = !v.paused;
          try {
            v.muted = false;
            if (v.volume === 0) v.volume = 1;
          } catch (e) { return; }
          if (wasPlaying) {
            setTimeout(function() {
              // Autoplay policy refused sound: it paused us. Re-mute,
              // resume, and unmute on the next user touch instead.
              if (v.paused && soundOn) {
                needTouch = true;
                try { v.muted = true; } catch (e) {}
                v.play().catch(function() {});
                postDiag();
              }
            }, 500);
          }
        }
      }
      function enforce(v) { enforceRate(v); enforceSound(v); }

      function hook(v) {
        if (v.dataset.ksHooked) return;
        v.dataset.ksHooked = '1';
        v.setAttribute('playsinline', '');
        v.setAttribute('webkit-playsinline', '');
        ['play', 'loadeddata', 'canplay'].forEach(function(ev) {
          v.addEventListener(ev, function() { enforce(v); postDiag(); });
        });
        v.addEventListener('ratechange', function() {
          if (Math.abs(v.playbackRate - desiredRate) <= 0.01) {
            postDiag();
            return;
          }
          if (Date.now() < pageMenuUntil) {
            // User picked a rate in the page's own menu: adopt it.
            desiredRate = v.playbackRate;
            localStorage.setItem('ksRate', String(desiredRate));
            try { v.defaultPlaybackRate = desiredRate; } catch (e) {}
            postDiag();
            return;
          }
          if (budgetOK()) {
            setTimeout(function() { enforceRate(v); postDiag(); }, 60);
          }
        });
        v.addEventListener('volumechange', function() {
          enforceSound(v);
          postDiag();
        });
      }
      function patrol() {
        videos().forEach(function(v) { hook(v); enforce(v); });
        if (typeof applySheet === 'function') applySheet();
        ensureHandle();
        postDiag();
      }

      window.ksSetRate = function(r) {
        desiredRate = r;
        localStorage.setItem('ksRate', String(r));
        corrections = [];
        videos().forEach(function(v) { hook(v); enforceRate(v); });
        return postDiag();
      };
      window.ksSetSound = function(on) {
        soundOn = !!on;
        localStorage.setItem('ksSound', on ? '1' : '0');
        needTouch = false;
        videos().forEach(function(v) {
          hook(v);
          if (on) { enforceSound(v); }
          else { try { v.muted = true; } catch (e) {} }
        });
        return postDiag();
      };

      // Page speed menu: any tap inside the control bar that looks like
      // speed/rate opens the adoption window for the next ratechange.
      document.addEventListener('touchend', function(e) {
        var bar = e.target.closest &&
          e.target.closest('.control-wrapper');
        if (!bar) return;
        var t = (e.target.innerText || '');
        var cls = (e.target.className || '') + ' ' +
          ((e.target.parentElement || {}).className || '');
        if (/倍速|speed|rate/i.test(t + ' ' + cls) ||
            /^\\s*[0-9.]+\\s*x\\s*$/i.test(t)) {
          pageMenuUntil = Date.now() + 3000;
        }
      }, { passive: true, capture: true });

      // Any touch: if unmute was refused earlier, this is the moment
      // iOS allows sound. Also dismiss the page's unmute prompt.
      document.addEventListener('touchstart', function() {
        if (!soundOn) return;
        if (needTouch) {
          needTouch = false;
          videos().forEach(function(v) {
            try {
              v.muted = false;
              if (v.volume === 0) v.volume = 1;
              if (v.paused) v.play().catch(function() {});
            } catch (e) {}
          });
        }
        var prompts = document.querySelectorAll(
          '[class*="mute"],[class*="Mute"],[class*="sound"],' +
          '[class*="Sound"],[class*="volume"],[class*="Volume"]');
        prompts.forEach(function(el) {
          var t = (el.innerText || '').trim();
          if ((t === '取消静音' || t === '点击取消静音') &&
              el.children.length === 0) el.click();
        });
        setTimeout(postDiag, 300);
      }, { passive: true });

      patrol();
      setInterval(patrol, 400);

      // Background playback: page pauses on hide; resume the video
      // that was playing (audio session + background mode in shell).
      var wasPlaying = null;
      document.addEventListener('visibilitychange', function() {
        if (document.hidden) {
          wasPlaying = null;
          videos().forEach(function(v) {
            if (!v.paused) wasPlaying = v;
          });
          if (wasPlaying) {
            setTimeout(function() {
              if (wasPlaying && wasPlaying.paused) {
                wasPlaying.play().catch(function() {});
              }
            }, 300);
          }
        }
      });

      // Comment sheet (v1.0.8 takeover): on device, tapping the
      // comment icon opened-then-closed / never opened. The sheet
      // height depended entirely on the page's own isExpand toggle,
      // so any page-side toggle double-fire, class-name drift, or
      // our gesture layers eating/replaying the tap left height:0.
      // Now the shell owns the desired state: intercept the rail
      // comment tap, flip commentsDesired, apply ks-sheet-open +
      // isExpand ourselves, let the page load comments via its
      // expand button once, and patrol-enforce the desired state
      // so the page cannot close it under us. Close only via the
      // handle, the page close chip, or tapping comment again.
      var commentsDesired = false;
      var commentsSource = 'none';
      var commentsGuardUntil = 0;  // enforce-closed window after close
      var commentsProgrammatic = false;  // our own expand-btn click
      function sidebarEl() {
        return document.querySelector(
          '.video-sidebar-layout .sidebar');
      }
      function pageSheetOpen() {
        var side = sidebarEl();
        return !!(side && side.classList.contains('isExpand'));
      }
      function applySheet() {
        var side = sidebarEl();
        if (!side) return;
        if (commentsDesired) {
          side.classList.add('ks-sheet-open');
          side.classList.add('isExpand');
          document.body.classList.add('ks-comments-open');
        } else if (Date.now() < commentsGuardUntil) {
          side.classList.remove('ks-sheet-open');
          side.classList.remove('isExpand');
          document.body.classList.remove('ks-comments-open');
        }
      }
      function setComments(open, source) {
        commentsDesired = !!open;
        commentsSource = source || 'unknown';
        var side = sidebarEl();
        var btn = side && side.querySelector('.expand-btn');
        if (open) {
          // Let the page load/render comments through its own open
          // path once; whatever toggle state that leaves behind,
          // applySheet + patrol force the sheet open afterwards.
          if (btn && !pageSheetOpen()) {
            commentsProgrammatic = true;
            try { btn.click(); } catch (e) {}
            commentsProgrammatic = false;
          }
          commentsGuardUntil = 0;
          applySheet();
          setTimeout(applySheet, 120);
          setTimeout(applySheet, 400);
          ensureHandle();
        } else {
          if (btn && pageSheetOpen()) {
            commentsProgrammatic = true;
            try { btn.click(); } catch (e) {}
            commentsProgrammatic = false;
          }
          commentsGuardUntil = Date.now() + 1500;
          applySheet();
          setTimeout(applySheet, 120);
        }
        postDiag();
      }
      window.ksToggleComments = function() {
        setComments(!commentsDesired, 'shell');
      };
      function closeSheet() { setComments(false, 'handle'); }
      function ensureHandle() {
        var side = document.querySelector(
          '.video-sidebar-layout .sidebar.ks-sheet-open') ||
          document.querySelector(
            '.video-sidebar-layout .sidebar.isExpand');
        if (!side || side.querySelector('#ks-sheet-handle')) return;
        var h = document.createElement('div');
        h.id = 'ks-sheet-handle';
        h.innerHTML = '<i></i>';
        side.appendChild(h);
        var startY = null;
        h.addEventListener('touchstart', function(e) {
          startY = e.touches[0].clientY;
        }, { passive: true });
        h.addEventListener('touchmove', function(e) {
          if (startY !== null &&
              e.touches[0].clientY - startY > 56) {
            startY = null;
            closeSheet();
          }
        }, { passive: true });
        h.addEventListener('click', function(e) {
          e.stopPropagation();
          closeSheet();
        });
      }
      // Rail comment tap: capture before the page, toggle ourselves,
      // and stop the page from also toggling (double-fire = instant
      // close). Matches comment-classed elements anywhere in the
      // feed, not only inside .video-interact-panel, in case the
      // rail markup differs per slide.
      document.addEventListener('click', function(e) {
        if (!e.target.closest) return;
        if (e.target.closest('.sidebar')) {
          // Page close chip inside the sheet: sync our state after
          // the page handles it; patrol guard keeps it closed.
          if (e.target.closest('.expand-btn') && commentsDesired &&
              !commentsProgrammatic) {
            commentsDesired = false;
            commentsSource = 'expand-btn';
            commentsGuardUntil = Date.now() + 1500;
            setTimeout(applySheet, 60);
            postDiag();
          }
          return;
        }
        var hit = e.target.closest(
          '[class*="comment"],[class*="Comment"]');
        if (!hit || !e.target.closest('.swiper-feed')) return;
        if (e.target.closest('.caption,.control-wrapper')) return;
        if (!e.target.closest('.video-interact-panel')) {
          var r = hit.getBoundingClientRect();
          if (r.width > 140 || r.height > 140) return;
        }
        e.preventDefault();
        e.stopPropagation();
        setComments(!commentsDesired, 'rail-tap');
      }, { capture: true });
      document.addEventListener('touchmove', function(e) {
        if (e.target.closest &&
            e.target.closest('.video-sidebar-layout .sidebar')) {
          e.stopPropagation();
        }
      }, { passive: true });
      // Caption tap to expand/collapse
      document.addEventListener('click', function(e) {
        var cap = e.target.closest && e.target.closest('.caption');
        if (cap && !e.target.closest('a')) {
          cap.classList.toggle('ks-expanded');
        }
      });
      // Double-tap video to like (page has no such gesture on desktop)
      var lastTap = 0, lastX = 0, lastY = 0;
      document.addEventListener('touchend', function(e) {
        if (!e.target.closest || !e.target.closest('.swiper-feed')) return;
        if (e.target.closest('.video-interact-panel') ||
            e.target.closest('.control-wrapper') ||
            e.target.closest('.caption') ||
            e.target.closest('.sidebar')) return;
        var t = e.changedTouches[0];
        var now = Date.now();
        if (now - lastTap < 320 &&
            Math.abs(t.clientX - lastX) < 48 &&
            Math.abs(t.clientY - lastY) < 48) {
          lastTap = 0;
          var panel = document.querySelector('.video-interact-panel');
          var like = panel && (panel.querySelector('[class*="like"]') ||
                               panel.querySelector('[class*="Like"]'));
          if (like) like.click();
          var heart = document.createElement('div');
          heart.textContent = '♥';
          heart.style.cssText = 'position:fixed;z-index:99;color:#ff4d6d;' +
            'font-size:84px;pointer-events:none;transform:translate(-50%,-50%);' +
            'left:' + t.clientX + 'px;top:' + t.clientY + 'px;' +
            'text-shadow:0 2px 14px rgba(0,0,0,.45);transition:all .55s ease';
          document.body.appendChild(heart);
          requestAnimationFrame(function() {
            heart.style.opacity = '0';
            heart.style.transform = 'translate(-50%,-90%) scale(1.35)';
          });
          setTimeout(function() { heart.remove(); }, 600);
        } else {
          lastTap = now; lastX = t.clientX; lastY = t.clientY;
        }
      }, { passive: true });

      // Swipe switching (v1.0.6, sensitivity tuned v1.0.7): desktop
      // swiper expects wheel / keyboard / arrow clicks; touch swipes
      // mostly fell under its threshold. Own gesture fires exactly
      // one slide change immediately on touchmove. v1.0.6 still
      // needed too large a swipe on device, so the default preset
      // is now sensitive: 20px drag (or a fast 12px flick), 0.85
      // follow damping, 300ms anti-double-fire lock. Menu presets:
      // sensitive / standard / dull, persisted in localStorage.
      // Trigger order: swiper instance slideNext/slidePrev, then
      // the page's prev/next arrow click, then ArrowDown/ArrowUp
      // keys, then a wheel event.
      var swipePresets = {
        sensitive: { threshold: 20, flick: 12, flickMs: 260,
                     velocity: 0.35, damping: 0.85, lockMs: 300 },
        standard:  { threshold: 35, flick: 18, flickMs: 280,
                     velocity: 0.45, damping: 0.65, lockMs: 330 },
        dull:      { threshold: 50, flick: 24, flickMs: 280,
                     velocity: 0.55, damping: 0.45, lockMs: 380 }
      };
      var swipeSensitivity =
        localStorage.getItem('ksSwipeSensitivity') || 'sensitive';
      if (!swipePresets[swipeSensitivity]) swipeSensitivity = 'sensitive';
      function swipePreset() { return swipePresets[swipeSensitivity]; }
      window.ksSetSwipeSensitivity = function(level) {
        if (!swipePresets[level]) return postDiag();
        swipeSensitivity = level;
        localStorage.setItem('ksSwipeSensitivity', level);
        return postDiag();
      };
      var swipeMethod = 'none', swipeCount = 0;
      var sw = null;             // active gesture state
      var lastSwitchAt = 0;
      var suppressClickUntil = 0;
      function switchVideo(dir) {  // dir: +1 next, -1 prev
        var now = Date.now();
        if (now - lastSwitchAt < swipePreset().lockMs) return false;
        lastSwitchAt = now;
        var feed = document.querySelector('.swiper-feed');
        var inst = feed && (feed.swiper || feed.__swiper__);
        try {
          if (inst && dir > 0 && inst.slideNext) {
            inst.slideNext(300); swipeMethod = 'swiper';
          } else if (inst && dir < 0 && inst.slidePrev) {
            inst.slidePrev(300); swipeMethod = 'swiper';
          } else {
            var btn = document.querySelector(
              dir > 0 ? '.next-btn' : '.prev-btn');
            if (btn) { btn.click(); swipeMethod = 'arrow-btn'; }
            else {
              var key = dir > 0 ? 'ArrowDown' : 'ArrowUp';
              ['keydown', 'keyup'].forEach(function(type) {
                document.dispatchEvent(new KeyboardEvent(type, {
                  key: key, code: key, bubbles: true, cancelable: true
                }));
              });
              swipeMethod = 'keyboard';
              if (feed) {
                feed.dispatchEvent(new WheelEvent('wheel', {
                  deltaY: dir * 240, bubbles: true, cancelable: true
                }));
              }
            }
          }
        } catch (e) { swipeMethod = 'error'; }
        swipeCount++;
        suppressClickUntil = now + 450;
        postDiag();
        return true;
      }
      function swipeExcluded(target) {
        if (!target.closest) return true;
        if (document.body.classList.contains('ks-comments-open')) {
          return true;
        }
        return !!target.closest(
          '.sidebar, .control-wrapper, .video-interact-panel, ' +
          '.caption, .prev-btn, .next-btn, a, button, input, ' +
          'textarea, select, [class*="login"], [class*="Login"], ' +
          '[class*="comment"], [class*="Comment"]');
      }
      document.addEventListener('touchstart', function(e) {
        if (e.touches.length !== 1 || sw) { sw = null; return; }
        if (!e.target.closest ||
            !e.target.closest('.swiper-feed')) return;
        if (swipeExcluded(e.target)) return;
        var t = e.touches[0];
        sw = { x: t.clientX, y: t.clientY, t: Date.now(),
               fired: false, vertical: false };
      }, { passive: true, capture: true });
      document.addEventListener('touchmove', function(e) {
        if (!sw || e.touches.length !== 1) return;
        var t = e.touches[0];
        var dx = t.clientX - sw.x, dy = t.clientY - sw.y;
        if (!sw.vertical) {
          // Clearly horizontal movement never switches: leave it to
          // edge-back / other gestures (anti-misfire balance).
          if (Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy) * 1.2) {
            sw = null; return;
          }
          if (Math.abs(dy) > 8 && Math.abs(dy) > Math.abs(dx) * 1.3) {
            sw.vertical = true;
          } else return;
        }
        // Vertical swipe is ours: keep the page swiper / browser
        // scroll from also consuming it (double switch / eaten swipe).
        e.preventDefault();
        e.stopPropagation();
        // Follow-the-finger feedback until the switch fires.
        var feed = document.querySelector('.swiper-feed');
        if (!sw.fired && Math.abs(dy) >= swipePreset().threshold) {
          sw.fired = true;
          if (feed) {
            feed.style.transition = 'transform .18s ease';
            feed.style.transform = '';
          }
          switchVideo(dy < 0 ? 1 : -1);
        } else if (!sw.fired && feed) {
          feed.style.transition = 'none';
          feed.style.transform =
            'translateY(' + Math.round(dy * swipePreset().damping) + 'px)';
        }
      }, { passive: false, capture: true });
      function endSwipe(e) {
        if (!sw) return;
        var feed = document.querySelector('.swiper-feed');
        if (feed && feed.style.transform) {
          feed.style.transition = 'transform .18s ease';
          feed.style.transform = '';
        }
        if (!sw.fired && e.changedTouches && e.changedTouches[0]) {
          var t = e.changedTouches[0];
          var dy = t.clientY - sw.y;
          var dt = Date.now() - sw.t;
          // Fast flick: short distance + real velocity switches.
          var preset = swipePreset();
          var velocity = dt > 0 ? Math.abs(dy) / dt : 0;
          if (Math.abs(dy) >= preset.flick && dt < preset.flickMs &&
              velocity >= preset.velocity &&
              Math.abs(dy) > Math.abs(t.clientX - sw.x) * 1.3) {
            switchVideo(dy < 0 ? 1 : -1);
          }
        }
        if (sw.fired || sw.vertical) {
          e.preventDefault();
          e.stopPropagation();
        }
        sw = null;
      }
      document.addEventListener('touchend', endSwipe,
        { passive: false, capture: true });
      document.addEventListener('touchcancel', function() {
        var feed = document.querySelector('.swiper-feed');
        if (feed) { feed.style.transform = ''; }
        sw = null;
      }, { passive: true, capture: true });
      // A swipe must not end as a tap (pause toggle / like).
      document.addEventListener('click', function(e) {
        if (Date.now() < suppressClickUntil &&
            e.target.closest && e.target.closest('.swiper-feed') &&
            !e.target.closest('[class*="comment"],[class*="Comment"],' +
              '.video-interact-panel,.control-wrapper,.sidebar')) {
          e.preventDefault();
          e.stopPropagation();
        }
      }, { capture: true });
      window.ksSwipeInfo = function() {
        return { method: swipeMethod, count: swipeCount };
      };
    })();
    """

    // Narrow filtering: only download-app banners/prompts, never content.
    // v1.0.5 perf: the old version observed the whole subtree and, every
    // 600ms, ran innerText over every a/button/div/span in the page --
    // innerText forces layout, so sliding (constant DOM mutation) janked
    // hard. Now: scoped selectors only, text checked on the few
    // candidates, plain 2.5s interval, no MutationObserver.
    static let optimizeScript = """
    (function() {
      function viewport() {
        var m = document.querySelector('meta[name="viewport"]');
        if (!m) {
          if (!document.head) return;
          m = document.createElement('meta');
          m.name = 'viewport';
          document.head.appendChild(m);
        }
        // Device-width: layout CSS restructures the desktop feed to
        // fullscreen at phone width, so text renders at real size
        // instead of a shrunk 1280px desktop page.
        var want = 'width=device-width, initial-scale=1, ' +
                   'viewport-fit=cover, user-scalable=yes';
        if (m.content !== want) m.content = want;
      }
      var phrases = ['下载快手', '打开快手App', '打开快手APP', '立即下载',
                     '下载APP', '下载App', '去App内', '在App内打开',
                     '扫码下载'];
      function clean() {
        viewport();
        var nodes = document.querySelectorAll(
          '[class*="download"], [class*="Download"], [class*="app-banner"],' +
          '[class*="AppBanner"], [class*="open-app"], [class*="OpenApp"]');
        nodes.forEach(function(el) {
          if (el.style.display === 'none') return;
          var t = (el.textContent || '');
          var hit = phrases.some(function(p) { return t.indexOf(p) >= 0; });
          if (!hit || el.querySelector('video')) return;
          var rect = el.getBoundingClientRect();
          if (rect.height > 0 && rect.height < 420) {
            el.style.setProperty('display', 'none', 'important');
          }
        });
      }
      clean();
      document.addEventListener('DOMContentLoaded', clean);
      setInterval(clean, 2500);
    })();
    """

    static let bgScript = """
    (function() {
      function sample() {
        try {
          var el = document.elementFromPoint(window.innerWidth / 2, 8);
          var node = el;
          while (node) {
            var bg = getComputedStyle(node).backgroundColor;
            var m = bg && bg.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)(?:,\\s*([\\d.]+))?\\)/);
            if (m && (m[4] === undefined || parseFloat(m[4]) > 0.5)) {
              window.webkit.messageHandlers.bgcolor.postMessage(
                [parseInt(m[1]), parseInt(m[2]), parseInt(m[3])]);
              return;
            }
            node = node.parentElement;
          }
        } catch (e) {}
      }
      sample();
      setInterval(function() {
        if (!document.hidden) sample();
      }, 3000);
    })();
    """

    static let readyScript = """
    (function() {
      var sent = false;
      function check() {
        if (sent) return;
        var hasVideo = !!document.querySelector('video');
        var text = (document.body && document.body.innerText) || '';
        if (hasVideo || text.trim().length > 40) {
          sent = true;
          window.webkit.messageHandlers.ready.postMessage(true);
        }
      }
      check();
      var iv = setInterval(function() {
        check();
        if (sent) clearInterval(iv);
      }, 150);
      setTimeout(function() { clearInterval(iv); }, 10000);
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate,
                             WKScriptMessageHandler {
        let model: WebViewModel
        private var progressObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        init(model: WebViewModel) { self.model = model }

        func observe(_ webView: WKWebView) {
            progressObservation = webView.observe(
                \.estimatedProgress, options: [.new]
            ) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.model.progress = view.estimatedProgress
                }
            }
            loadingObservation = webView.observe(
                \.isLoading, options: [.new]
            ) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.model.isLoading = view.isLoading
                }
            }
        }

        func installEdgeGestures(on webView: WKWebView) {
            let left = UIScreenEdgePanGestureRecognizer(
                target: self, action: #selector(handleLeftEdge(_:)))
            left.edges = .left
            webView.addGestureRecognizer(left)
            let right = UIScreenEdgePanGestureRecognizer(
                target: self, action: #selector(handleRightEdge(_:)))
            right.edges = .right
            webView.addGestureRecognizer(right)
        }
        @objc func handleLeftEdge(_ g: UIScreenEdgePanGestureRecognizer) {
            if g.state == .ended, g.translation(in: g.view).x > 60 {
                model.goBackOrHome()
            }
        }
        @objc func handleRightEdge(_ g: UIScreenEdgePanGestureRecognizer) {
            if g.state == .ended, g.translation(in: g.view).x < -60 {
                model.goBackOrHome()
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url,
                  let scheme = url.scheme?.lowercased() else {
                decisionHandler(.allow); return
            }
            if !["http", "https", "about", "blob", "data"].contains(scheme) {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            // Download-landing guard: main-frame navigation to the site
            // root or a download page means we got bounced off the feed;
            // force back to new-reco with desktop UA, at most twice.
            if navigationAction.targetFrame?.isMainFrame == true,
               let host = url.host, host == "www.kuaishou.com",
               url.path == "/" || url.path.isEmpty
                || url.path.lowercased().contains("download") {
                if model.redirectGuardCount < 2 {
                    model.redirectGuardCount += 1
                    decisionHandler(.cancel)
                    webView.customUserAgent = WebViewModel.desktopUA
                    webView.load(URLRequest(url: model.homeURL))
                    return
                }
            }
            if url.path.contains("new-reco") {
                model.redirectGuardCount = 0
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView,
                     didFinish navigation: WKNavigation!) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.model.hideSplash()
            }
        }
        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            model.hideSplash()
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            switch message.name {
            case "bgcolor":
                if let rgb = message.body as? [Double] {
                    model.applyBackdrop(rgb: rgb)
                } else if let rgb = message.body as? [Int] {
                    model.applyBackdrop(rgb: rgb.map(Double.init))
                }
            case "ready":
                model.hideSplash()
            case "diag":
                if let d = message.body as? [String: Any] {
                    model.applyDiag(d)
                }
            default:
                break
            }
        }
    }
}
