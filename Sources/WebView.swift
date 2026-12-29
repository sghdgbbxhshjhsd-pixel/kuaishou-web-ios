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
    @Published var soundOn: Bool =
        UserDefaults.standard.object(forKey: "soundOn") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "soundOn")

    func setRate(_ r: Double) {
        playbackRate = r
        UserDefaults.standard.set(r, forKey: "playbackRate")
        webView?.evaluateJavaScript("window.ksSetRate && ksSetRate(\(r))")
    }
    func setSound(_ on: Bool) {
        soundOn = on
        UserDefaults.standard.set(on, forKey: "soundOn")
        webView?.evaluateJavaScript(
            "window.ksSetSound && ksSetSound(\(on ? "true" : "false"))")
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
        'body:has(.swiper-feed) .navbar{display:none!important}',
        'body:has(.swiper-feed) .wb-left{display:none!important}',
        'body:has(.swiper-feed) .light-bg{display:none!important}',
        'body:has(.swiper-feed){background:#000!important;overflow:hidden!important}',
        'body:has(.swiper-feed) .workbench{height:100dvh!important;overflow:hidden!important;background:#000!important}',
        'body:has(.swiper-feed) main{min-width:0!important;min-height:0!important;height:100dvh!important;display:block!important}',
        'body:has(.swiper-feed) .wb-right{width:100vw!important;height:100dvh!important}',
        // Height chain MUST stay 100dvh (v1.0.2 proven). v1.0.3 changed
        // these to 100% for the comment sheet, but .video-sidebar-layout
        // has no definite height, so the percentage collapsed to 0 and
        // the feed went black. Do not reintroduce percentage heights here.
        'body:has(.swiper-feed) .wb-container{padding:0!important;height:100dvh!important}',
        'body:has(.swiper-feed) .wb-content{border-radius:0!important;height:100dvh!important;overflow:hidden!important}',
        'body:has(.swiper-feed) .swiper-feed{width:100vw!important;height:100dvh!important}',
        'body:has(.swiper-feed) .swiper-slide{width:100vw!important;height:100dvh!important}',
        'body:has(.swiper-feed) .video-container,body:has(.swiper-feed) .VideoPlayer{width:100vw!important;height:100dvh!important;min-width:0!important;background:#000!important}',
        'body:has(.swiper-feed) .VideoPlayer video{width:100%!important;height:100%!important;object-fit:cover!important}',
        // Right action rail: avatar/like/comment/collect/share, bottom-right
        'body:has(.swiper-feed) .video-interact-panel{position:absolute!important;right:6px!important;bottom:104px!important;left:auto!important;top:auto!important;z-index:30!important;font-size:13px!important;text-shadow:0 1px 4px rgba(0,0,0,.6)}',
        // Author + title, bottom-left above controls
        'body:has(.swiper-feed) .caption{position:absolute!important;left:12px!important;right:84px!important;bottom:72px!important;top:auto!important;z-index:30!important;font-size:15px!important;line-height:1.45!important;text-shadow:0 1px 4px rgba(0,0,0,.6)}',
        // Playback controls: shrunk, pinned to bottom incl. safe area
        'body:has(.swiper-feed) .control-wrapper{position:absolute!important;left:0!important;right:0!important;bottom:0!important;top:auto!important;z-index:31!important;font-size:12px!important;padding-bottom:env(safe-area-inset-bottom)!important}',
        // Prev/next arrows: bigger touch target, right edge
        'body:has(.swiper-feed) .prev-btn,body:has(.swiper-feed) .next-btn{width:40px!important;height:40px!important;z-index:30!important}',
        // Comment panel as bottom sheet overlay: video keeps playing
        // full-height behind it, top ~45% stays visible, comments
        // occupy the lower ~55% and scroll inside. Fixed positioning
        // only -- do NOT restructure the desktop flex row into a
        // column (v1.0.3 did, and the feed height collapsed to black).
        'body:has(.swiper-feed) .video-sidebar-layout{--sidebar-width:100vw!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar{position:fixed!important;left:0!important;right:0!important;bottom:0!important;top:auto!important;width:100vw!important;height:0!important;z-index:35!important;transition:height .3s ease!important;border-radius:16px 16px 0 0!important;overflow:hidden!important;touch-action:pan-y!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar.isExpand{width:100vw!important;height:55dvh!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar .content-hider{width:100vw!important;height:100%!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar .content-hider .content{width:100vw!important;height:100%!important}',
        'body:has(.swiper-feed) .comment-side .comment-list{overflow-y:auto!important;-webkit-overflow-scrolling:touch!important;overscroll-behavior:contain!important;padding-bottom:env(safe-area-inset-bottom)!important}',
        // Expand/close button would sit offscreen (left:-73px desktop);
        // pin it as a visible close chip at the sheet top-right.
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar .expand-btn{left:auto!important;right:10px!important;top:8px!important;z-index:40!important;transform:none!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar:not(.isExpand) .expand-btn{display:none!important}',
        // While comments are open, keep the sheet clean: hide caption,
        // action rail and controls (they return when the sheet closes)
        'body:has(.video-sidebar-layout .sidebar.isExpand) .caption,body:has(.video-sidebar-layout .sidebar.isExpand) .video-interact-panel,body:has(.video-sidebar-layout .sidebar.isExpand) .control-wrapper{display:none!important}',
        // Drag handle injected by player script
        '#ks-sheet-handle{position:absolute;top:0;left:0;right:0;height:26px;z-index:39;display:flex;align-items:flex-start;justify-content:center;padding-top:7px;touch-action:none}',
        '#ks-sheet-handle i{display:block;width:44px;height:5px;border-radius:3px;background:rgba(255,255,255,.45)}',
        // Speed/volume popups: desktop hover menus were clipped by
        // overflow:hidden ancestors and opened offscreen; anchor them
        // above the control bar, inside the screen, touch-sized.
        'body:has(.swiper-feed) .control-wrapper{overflow:visible!important}',
        'body:has(.swiper-feed) .control-wrapper [class*="menu"],body:has(.swiper-feed) .control-wrapper [class*="popup"],body:has(.swiper-feed) .control-wrapper [class*="popover"],body:has(.swiper-feed) .control-wrapper [class*="dropdown"],body:has(.swiper-feed) .control-wrapper [class*="speed"],body:has(.swiper-feed) .control-wrapper [class*="rate"]{bottom:54px!important;top:auto!important;right:8px!important;left:auto!important;z-index:60!important;max-width:92vw!important}',
        'body:has(.swiper-feed) .control-wrapper button,body:has(.swiper-feed) .control-wrapper [class*="btn"]{min-width:40px!important;min-height:40px!important}',
        // Progress bar: taller touch target for dragging
        'body:has(.swiper-feed) .control-wrapper [class*="progress"]{min-height:18px!important;touch-action:none!important}',
        // Caption clamp with tap-to-expand (ks-expanded toggled in JS)
        'body:has(.swiper-feed) .caption:not(.ks-expanded){display:-webkit-box!important;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden!important}',
        // Landscape: show whole frame instead of cropping
        '@media (orientation:landscape){body:has(.swiper-feed) .VideoPlayer video{object-fit:contain!important}}',
        // Non-feed pages (search/profile/live): stop horizontal overflow
        'html,body{overflow-x:hidden!important}',
        'body:not(:has(.swiper-feed)) main,body:not(:has(.swiper-feed)) .wb-right,body:not(:has(.swiper-feed)) .wb-container{min-width:0!important;width:auto!important;max-width:100vw!important}',
        'body:not(:has(.swiper-feed)) img,body:not(:has(.swiper-feed)) video{max-width:100%!important}',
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
      new MutationObserver(inject).observe(document.documentElement,
        { childList: true, subtree: false });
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

    // Sound on by default + persistent playback rate + comment-sheet
    // gestures. The page starts videos muted for autoplay; unmute each
    // new video once (not fighting a later manual mute), and unmute
    // again on first touch in case autoplay policy held it back.
    // Rate is kept in localStorage and re-applied to every new video,
    // so shell-menu speed works even if the page's own menu misbehaves.
    static let playerScript = """
    (function() {
      var seen = new WeakSet();
      function rate() {
        var r = parseFloat(localStorage.getItem('ksRate') || '1');
        return isNaN(r) ? 1 : r;
      }
      function soundOn() {
        return localStorage.getItem('ksSound') !== '0';
      }
      function apply(v, force) {
        try {
          v.playbackRate = rate();
          if (soundOn() && (force || !seen.has(v))) {
            v.muted = false;
            if (v.volume === 0) v.volume = 1;
          }
        } catch (e) {}
        seen.add(v);
      }
      function scan(force) {
        document.querySelectorAll('video').forEach(function(v) {
          apply(v, force);
          if (!v.dataset.ksHooked) {
            v.dataset.ksHooked = '1';
            v.addEventListener('play', function() { apply(v, false); });
            v.addEventListener('loadeddata', function() {
              apply(v, false);
            });
          }
        });
      }
      window.ksSetRate = function(r) {
        localStorage.setItem('ksRate', String(r));
        scan(false);
        return r;
      };
      window.ksSetSound = function(on) {
        localStorage.setItem('ksSound', on ? '1' : '0');
        document.querySelectorAll('video').forEach(function(v) {
          v.muted = !on;
          if (on && v.volume === 0) v.volume = 1;
        });
        return on;
      };
      scan(false);
      setInterval(function() { scan(false); }, 900);
      // First touch: defeat autoplay mute + dismiss page unmute prompt
      var touched = false;
      document.addEventListener('touchend', function() {
        if (touched) return;
        touched = true;
        scan(true);
        document.querySelectorAll('div,span,button').forEach(function(el) {
          var t = (el.innerText || '').trim();
          if ((t === '取消静音' || t === '点击取消静音') &&
              el.children.length === 0) el.click();
        });
      }, { passive: true });
      // Background playback: page pauses on hide; resume the video
      // that was playing (audio session + background mode in shell).
      var wasPlaying = null;
      document.addEventListener('visibilitychange', function() {
        if (document.hidden) {
          wasPlaying = null;
          document.querySelectorAll('video').forEach(function(v) {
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
      // Comment sheet: keep touch scrolling inside the sheet (stop the
      // feed swiper from stealing it), drag handle + swipe-down close.
      function closeSheet() {
        var btn = document.querySelector(
          '.video-sidebar-layout .sidebar .expand-btn');
        if (btn) btn.click();
      }
      function ensureHandle() {
        var side = document.querySelector(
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
        h.addEventListener('click', closeSheet);
      }
      document.addEventListener('touchmove', function(e) {
        if (e.target.closest &&
            e.target.closest('.video-sidebar-layout .sidebar')) {
          e.stopPropagation();
        }
      }, { passive: true });
      new MutationObserver(ensureHandle).observe(
        document.documentElement, { childList: true, subtree: true,
                                    attributes: true,
                                    attributeFilter: ['class'] });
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
    })();
    """

    // Narrow filtering: only download-app banners/prompts, never content.
    static let optimizeScript = """
    (function() {
      function viewport() {
        var m = document.querySelector('meta[name="viewport"]');
        if (!m) {
          m = document.createElement('meta');
          m.name = 'viewport';
          document.head && document.head.appendChild(m);
        }
        if (!m) return;
        // Device-width: layout CSS restructures the desktop feed to
        // fullscreen at phone width, so text renders at real size
        // instead of a shrunk 1280px desktop page.
        var want = 'width=device-width, initial-scale=1, ' +
                   'viewport-fit=cover, user-scalable=yes';
        if (m.content !== want) m.content = want;
      }
      var phrases = ['下载快手', '打开快手App', '打开快手APP', '立即下载',
                     '下载APP', '下载App', '去App内', '在App内打开'];
      function clean() {
        viewport();
        var nodes = document.querySelectorAll(
          '[class*="download"], [class*="Download"], [class*="app-banner"],' +
          '[class*="AppBanner"], [class*="open-app"], [class*="OpenApp"]');
        nodes.forEach(function(el) {
          var t = (el.innerText || '');
          var hit = phrases.some(function(p) { return t.indexOf(p) >= 0; })
            || t.indexOf('扫码下载') >= 0;
          var rect = el.getBoundingClientRect();
          if (hit && rect.height > 0 && rect.height < 420 &&
              !el.querySelector('video')) {
            el.style.setProperty('display', 'none', 'important');
          }
        });
        document.querySelectorAll('a, button, div, span').forEach(function(el) {
          if (el.children.length > 2) return;
          var t = (el.innerText || '').trim();
          if (phrases.indexOf(t) >= 0) {
            var bar = el;
            for (var i = 0; i < 4 && bar.parentElement; i++) {
              var r = bar.getBoundingClientRect();
              if (r.height > 0 && r.height < 120 &&
                  r.width > window.innerWidth * 0.6) {
                bar.style.setProperty('display', 'none', 'important');
                break;
              }
              bar = bar.parentElement;
            }
          }
        });
        document.querySelectorAll('video').forEach(function(v) {
          v.setAttribute('playsinline', '');
          v.setAttribute('webkit-playsinline', '');
        });
      }
      clean();
      var pending = false;
      new MutationObserver(function() {
        if (pending) return;
        pending = true;
        setTimeout(function() { pending = false; clean(); }, 600);
      }).observe(document.documentElement,
                 { childList: true, subtree: true });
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
      setInterval(sample, 1500);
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
            default:
                break
            }
        }
    }
}
