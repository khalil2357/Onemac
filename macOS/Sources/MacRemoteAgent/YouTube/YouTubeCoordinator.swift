import Foundation
import SwiftUI
import WebKit
import AppKit

public struct YouTubeNowPlayingState: Equatable, Sendable {
    public var hasActiveMedia: Bool = false
    public var isPlaying: Bool = false
    public var title: String = ""
    public var artist: String = ""
    public var volume: Double = 1.0
    public var isMuted: Bool = false

    public init(
        hasActiveMedia: Bool = false,
        isPlaying: Bool = false,
        title: String = "",
        artist: String = "",
        volume: Double = 1.0,
        isMuted: Bool = false
    ) {
        self.hasActiveMedia = hasActiveMedia
        self.isPlaying = isPlaying
        self.title = title
        self.artist = artist
        self.volume = volume
        self.isMuted = isMuted
    }
}

public enum YouTubeAdBlockerService {
    public static let ruleListIdentifier = "OneMacYouTubeAdBlockerV1"

    /// WebKit content-blocking rules targeting YouTube ad telemetry, doubleclick/googlesyndication, and cosmetic ad containers.
    /// Intentionally leaves `googlevideo.com`, `youtubei/v1/player`, and `accounts.google.com` untouched for reliable playback & OAuth.
    public static func ruleListJSON() -> String {
        """
        [
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?doubleclick\\\\.net/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?googlesyndication\\\\.com/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?googleadservices\\\\.com/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?adservice\\\\.google\\\\.com/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?google-analytics\\\\.com/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?2mdn\\\\.net/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?youtube\\\\.com/api/stats/ads.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?youtube\\\\.com/pagead/.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?youtube\\\\.com/ptracking.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": { "url-filter": "^https?://([^/]*\\\\.)?youtube\\\\.com/get_midroll_info.*" },
            "action": { "type": "block" }
          },
          {
            "trigger": {
              "url-filter": "^https?://([^/]*\\\\.)?youtube\\\\.com/.*",
              "if-domain": ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"]
            },
            "action": {
              "type": "css-display-none",
              "selector": "ytd-ad-slot-renderer, ytd-banner-promo-renderer, ytd-display-ad-renderer, ytd-promoted-sparkles-web-renderer, ytd-companion-slot-renderer, ytd-action-companion-ad-renderer, ytd-in-feed-ad-layout-renderer, ytd-player-legacy-desktop-watch-ads-renderer, #masthead-ad, .ytp-ad-overlay-container, .ytp-ad-text-overlay, .ytp-ad-image-overlay, #player-ads"
            }
          }
        ]
        """
    }

    public static let adShieldUserScriptSource: String = """
    (function() {
        if (window.__oneMacAdShieldInstalled) return;
        window.__oneMacAdShieldInstalled = true;

        let savedVolume = null;
        let savedMuted = null;

        function handleAds() {
            if (!window.__oneMacAdBlockerEnabled) return;
            const player = document.getElementById('movie_player');
            const video = document.querySelector('video');
            const skipSelectors = [
                '.ytp-ad-skip-button',
                '.ytp-skip-ad-button',
                '.ytp-ad-skip-button-modern',
                '.ytp-ad-skip-button-slot button',
                '.ytp-ad-overlay-close-button'
            ];
            for (const sel of skipSelectors) {
                const btn = document.querySelector(sel);
                if (btn) {
                    try { btn.click(); } catch (_) {}
                }
            }

            if (player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'))) {
                if (video) {
                    if (savedVolume === null) savedVolume = video.volume;
                    if (savedMuted === null) savedMuted = video.muted;
                    video.muted = true;
                    if (isFinite(video.duration) && video.duration > 0.5 && video.currentTime < video.duration - 0.25) {
                        try { video.currentTime = video.duration - 0.1; } catch (_) {}
                    }
                }
            } else if (video && savedMuted !== null) {
                try {
                    video.muted = savedMuted;
                    if (savedVolume !== null) video.volume = savedVolume;
                } catch (_) {}
                savedVolume = null;
                savedMuted = null;
            }
        }

        const observer = new MutationObserver(handleAds);
        if (document.documentElement) {
            observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
        }
        setInterval(handleAds, 350);
    })();
    """

    public static let mediaBridgeUserScriptSource: String = """
    (function() {
        if (window.__oneMacMediaBridgeInstalled) return;
        window.__oneMacMediaBridgeInstalled = true;

        function extractMetadata() {
            const player = document.getElementById('movie_player');
            const isAd = !!(player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')));
            const video = document.querySelector('video');
            const msMeta = (navigator.mediaSession && navigator.mediaSession.metadata) ? navigator.mediaSession.metadata : null;

            let title = '';
            if (msMeta && msMeta.title) {
                title = msMeta.title;
            } else {
                const h1 = document.querySelector('ytd-watch-metadata h1 yt-formatted-string, h1.ytd-video-primary-info-renderer, .ytp-title-link, ytmusic-player-bar .title');
                if (h1 && h1.textContent) title = h1.textContent.trim();
            }
            if (!title && document.title) {
                title = document.title.replace(/\\s*-\\s*YouTube$/i, '').trim();
            }

            let artist = '';
            if (msMeta && msMeta.artist) {
                artist = msMeta.artist;
            } else {
                const ch = document.querySelector('ytd-watch-metadata #channel-name a, #upload-info #channel-name a, ytmusic-player-bar .byline a');
                if (ch && ch.textContent) artist = ch.textContent.trim();
            }

            const hasVideoSource = !!(video && (video.currentSrc || video.src) && video.readyState >= 1);
            const isPlaying = !!(video && !video.paused && !video.ended && video.readyState > 2);
            const volume = video ? Number(video.volume) : 1.0;
            const isMuted = (!isAd && video) ? Boolean(video.muted) : false;

            const payload = {
                hasActiveMedia: Boolean(hasVideoSource && title && title !== 'YouTube' && !title.startsWith('YouTube')),
                isPlaying: isPlaying,
                title: title || '',
                artist: artist || '',
                volume: isFinite(volume) ? volume : 1.0,
                isMuted: isMuted
            };
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.oneMacMedia) {
                    window.webkit.messageHandlers.oneMacMedia.postMessage(payload);
                }
            } catch (_) {}
        }

        window.__oneMacSyncMedia = extractMetadata;

        function bindVideoListeners() {
            const video = document.querySelector('video');
            if (!video || video.__oneMacBound) return;
            video.__oneMacBound = true;
            ['play', 'pause', 'ended', 'volumechange', 'loadedmetadata', 'playing'].forEach(ev => {
                video.addEventListener(ev, () => setTimeout(extractMetadata, 40), { passive: true });
            });
        }

        const mo = new MutationObserver(() => {
            bindVideoListeners();
        });
        if (document.documentElement) {
            mo.observe(document.documentElement, { childList: true, subtree: true });
        }
        window.addEventListener('yt-navigate-finish', () => setTimeout(extractMetadata, 250));
        setInterval(() => {
            bindVideoListeners();
            extractMetadata();
        }, 1200);
    })();
    """
}

private final class WeakYouTubeScriptHandler: NSObject, WKScriptMessageHandler {
    weak var owner: YouTubeCoordinator?

    init(owner: YouTubeCoordinator) {
        self.owner = owner
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "oneMacMedia", let dict = message.body as? [String: Any] else { return }
        let parsed = YouTubeCoordinator.parseMediaBridgePayload(dict)
        Task { @MainActor [weak owner] in
            owner?.applyParsedMediaState(parsed)
        }
    }
}

@MainActor
public final class YouTubeCoordinator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    private static let adBlockerPrefKey = "OneMac.youtubeAdBlockerEnabled"

    @Published public var currentURLString: String = "https://www.youtube.com"
    @Published public var pageTitle: String = "YouTube"
    @Published public var searchOrURLInput: String = ""
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var popupWebView: WKWebView? = nil
    @Published public var hasLoadedSession: Bool = false
    @Published public var nowPlaying = YouTubeNowPlayingState()
    @Published public var isAdBlockerEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isAdBlockerEnabled, forKey: Self.adBlockerPrefKey)
            syncAdBlockerState()
        }
    }

    public let webView: WKWebView
    private var lastNonZeroVolume: Double = 1.0
    private var compiledRuleList: WKContentRuleList?

    public override init() {
        let savedAdPref = UserDefaults.standard.object(forKey: Self.adBlockerPrefKey) as? Bool ?? true
        self.isAdBlockerEnabled = savedAdPref

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let ucc = config.userContentController
        let adStateFlag = WKUserScript(
            source: "window.__oneMacAdBlockerEnabled = \(savedAdPref ? "true" : "false");",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        ucc.addUserScript(adStateFlag)
        ucc.addUserScript(WKUserScript(
            source: YouTubeAdBlockerService.adShieldUserScriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))
        ucc.addUserScript(WKUserScript(
            source: YouTubeAdBlockerService.mediaBridgeUserScriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        self.webView = wv

        super.init()
        ucc.add(WeakYouTubeScriptHandler(owner: self), name: "oneMacMedia")
        wv.navigationDelegate = self
        wv.uiDelegate = self
        installAdBlockerRuleList()
    }

    private func installAdBlockerRuleList() {
        let json = YouTubeAdBlockerService.ruleListJSON()
        WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: YouTubeAdBlockerService.ruleListIdentifier,
            encodedContentRuleList: json
        ) { [weak self] ruleList, _ in
            Task { @MainActor [weak self] in
                guard let self, let ruleList else { return }
                self.compiledRuleList = ruleList
                if self.isAdBlockerEnabled {
                    self.webView.configuration.userContentController.add(ruleList)
                }
            }
        }
    }

    private func syncAdBlockerState() {
        let ucc = webView.configuration.userContentController
        if isAdBlockerEnabled {
            if let compiledRuleList {
                ucc.add(compiledRuleList)
            } else {
                installAdBlockerRuleList()
            }
        } else {
            ucc.removeAllContentRuleLists()
        }
        webView.evaluateJavaScript("window.__oneMacAdBlockerEnabled = \(isAdBlockerEnabled ? "true" : "false");", completionHandler: nil)
    }

    public func loadInitialIfNeeded() {
        if webView.url == nil, let url = URL(string: "https://www.youtube.com") {
            hasLoadedSession = true
            webView.load(URLRequest(url: url))
        }
    }

    public func navigate(to urlString: String) {
        errorMessage = nil
        guard let url = URL(string: urlString) else { return }
        hasLoadedSession = true
        webView.load(URLRequest(url: url))
    }

    public func submitSearchOrURL() {
        let trimmed = searchOrURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let directURL = Self.resolveInputToYouTubeURL(trimmed) {
            navigate(to: directURL.absoluteString)
        }
    }

    nonisolated public static func resolveInputToYouTubeURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            if let url = URL(string: trimmed),
               let host = url.host?.lowercased(),
               (host.contains("youtube.com") || host.contains("youtu.be") || host.contains("youtube-nocookie.com")) {
                return url
            }
        }
        if trimmed.contains("youtube.com/") || trimmed.contains("youtu.be/") {
            return URL(string: "https://\(trimmed)")
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return URL(string: "https://www.youtube.com/results?search_query=\(encoded)")
    }

    nonisolated public static func parseMediaBridgePayload(_ dict: [String: Any]) -> YouTubeNowPlayingState {
        let hasActive = dict["hasActiveMedia"] as? Bool ?? false
        let isPlaying = dict["isPlaying"] as? Bool ?? false
        let title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (dict["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawVolume = dict["volume"] as? Double ?? 1.0
        let clampedVol = min(1.0, max(0.0, rawVolume))
        let isMuted = dict["isMuted"] as? Bool ?? false
        return YouTubeNowPlayingState(
            hasActiveMedia: hasActive || isPlaying,
            isPlaying: isPlaying,
            title: title,
            artist: artist,
            volume: clampedVol,
            isMuted: isMuted
        )
    }

    public func applyParsedMediaState(_ state: YouTubeNowPlayingState) {
        if state.volume > 0.02 {
            lastNonZeroVolume = state.volume
        }
        // Keep mini-player alive while a track is paused on a watch/music page so user can resume from sidebar
        if state.hasActiveMedia {
            nowPlaying = state
        } else if nowPlaying.hasActiveMedia && (currentURLString.contains("/watch") || currentURLString.contains("music.youtube")) {
            nowPlaying.isPlaying = false
            nowPlaying.volume = state.volume
            nowPlaying.isMuted = state.isMuted
        } else {
            nowPlaying = state
        }
    }

    // MARK: - Sidebar Playback & Volume Controls

    public func togglePlayPause() {
        let js = """
        (function() {
            const btn = document.querySelector('.ytp-play-button, ytmusic-player-bar #play-pause-button');
            const v = document.querySelector('video');
            if (btn) { btn.click(); }
            else if (v) { if (v.paused) v.play(); else v.pause(); }
            if (window.__oneMacSyncMedia) setTimeout(window.__oneMacSyncMedia, 80);
        })();
        """
        nowPlaying.isPlaying.toggle()
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func nextTrack() {
        let js = """
        (function() {
            const nextBtn = document.querySelector('.ytp-next-button, ytmusic-player-bar .next-button');
            if (nextBtn) { nextBtn.click(); }
            if (window.__oneMacSyncMedia) setTimeout(window.__oneMacSyncMedia, 350);
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func previousTrack() {
        let js = """
        (function() {
            const prevBtn = document.querySelector('.ytp-prev-button, ytmusic-player-bar .previous-button');
            const v = document.querySelector('video');
            if (prevBtn && prevBtn.getAttribute('aria-disabled') !== 'true') {
                prevBtn.click();
            } else if (v && v.currentTime > 3) {
                v.currentTime = 0;
            } else if (window.history.length > 1) {
                window.history.back();
            }
            if (window.__oneMacSyncMedia) setTimeout(window.__oneMacSyncMedia, 350);
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func setVolume(_ value: Double) {
        let clamped = min(1.0, max(0.0, value))
        if clamped > 0.02 {
            lastNonZeroVolume = clamped
        }
        nowPlaying.volume = clamped
        nowPlaying.isMuted = clamped <= 0.005
        let pct = Int(round(clamped * 100))
        let mutedJS = clamped <= 0.005 ? "true" : "false"
        let js = """
        (function() {
            const v = document.querySelector('video');
            if (v) {
                v.volume = \(clamped);
                v.muted = \(mutedJS);
            }
            const p = document.getElementById('movie_player');
            if (p && typeof p.setVolume === 'function') {
                p.setVolume(\(pct));
                if (\(mutedJS) && typeof p.mute === 'function') p.mute();
                else if (!\(mutedJS) && typeof p.unMute === 'function') p.unMute();
            }
            if (window.__oneMacSyncMedia) setTimeout(window.__oneMacSyncMedia, 60);
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func toggleMute() {
        if nowPlaying.isMuted || nowPlaying.volume <= 0.005 {
            setVolume(max(0.25, lastNonZeroVolume))
        } else {
            lastNonZeroVolume = nowPlaying.volume
            nowPlaying.isMuted = true
            let js = """
            (function() {
                const v = document.querySelector('video');
                if (v) v.muted = true;
                const p = document.getElementById('movie_player');
                if (p && typeof p.mute === 'function') p.mute();
                if (window.__oneMacSyncMedia) setTimeout(window.__oneMacSyncMedia, 60);
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    public func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    public func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    public func reload() {
        errorMessage = nil
        webView.reload()
    }

    public func togglePictureInPicture() {
        let js = """
        (function() {
            const v = document.querySelector('video');
            if (!v) return 'no-video';
            if (document.pictureInPictureElement) {
                document.exitPictureInPicture();
                return 'exited';
            } else if (document.pictureInPictureEnabled && v.requestPictureInPicture) {
                v.requestPictureInPicture();
                return 'entered';
            } else if (v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture')) {
                v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
                return 'webkit-toggled';
            }
            return 'unsupported';
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func openInExternalBrowser() {
        if let url = webView.url ?? URL(string: currentURLString) {
            NSWorkspace.shared.open(url)
        }
    }

    public func syncNavigationState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url?.absoluteString {
            currentURLString = url
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === self.webView {
            isLoading = true
            errorMessage = nil
            syncNavigationState()
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === self.webView {
            isLoading = false
            syncNavigationState()
            webView.evaluateJavaScript("window.__oneMacAdBlockerEnabled = \(isAdBlockerEnabled ? "true" : "false"); if (window.__oneMacSyncMedia) window.__oneMacSyncMedia();", completionHandler: nil)
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            isLoading = false
            let nsErr = error as NSError
            if nsErr.code != NSURLErrorCancelled {
                errorMessage = error.localizedDescription
            }
            syncNavigationState()
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            isLoading = false
            let nsErr = error as NSError
            if nsErr.code != NSURLErrorCancelled {
                errorMessage = error.localizedDescription
            }
            syncNavigationState()
        }
    }

    // MARK: - WKUIDelegate (Google OAuth popups & new-tab links)

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            let host = url.host?.lowercased() ?? ""
            if host.contains("accounts.google.com") || host.contains("google.com") {
                let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 640), configuration: configuration)
                popup.customUserAgent = self.webView.customUserAgent
                popup.navigationDelegate = self
                popup.uiDelegate = self
                self.popupWebView = popup
                return popup
            }
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
        }
        return nil
    }

    public func webViewDidClose(_ webView: WKWebView) {
        if webView === popupWebView {
            popupWebView = nil
            self.webView.reload()
        }
    }
}
