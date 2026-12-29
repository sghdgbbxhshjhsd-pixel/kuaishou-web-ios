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

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = model.desktopMode
            ? WebViewModel.desktopUA : WebViewModel.mobileUA
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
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
        // Comment sidebar: full-width sheet instead of 438px desktop panel
        'body:has(.swiper-feed) .video-sidebar-layout{--sidebar-width:100vw!important}',
        'body:has(.swiper-feed) .video-sidebar-layout .sidebar.isExpand{width:100vw!important}',
        // Login modal must fit the phone width
        'body:has(.swiper-feed) [class*="login-modal"],body:has(.swiper-feed) [class*="LoginModal"]{max-width:100vw!important}'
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
