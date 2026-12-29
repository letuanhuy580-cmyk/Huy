import Foundation
import WebKit

/// WKScriptMessageHandler proxy that avoids a retain cycle with WKWebView.
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: BrowserViewController?

    init(owner: BrowserViewController) {
        self.owner = owner
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receivedTrustedPageInteraction(message)
    }
}

enum BrowserScripts {
    /// Records real, trusted input events only. A programmatic element.click() has isTrusted == false.
    /// The native side applies a short freshness window before allowing window.open/target=_blank.
    static let trustedGesture = #"""
    (function () {
      if (window.__floatWebGestureMonitorInstalled) return;
      window.__floatWebGestureMonitorInstalled = true;
      let lastPost = 0;
      const playerSelector = [
        "video", "audio", ".jwplayer", ".jwplayer-container", ".jw-video",
        ".plyr", ".video-js", ".vjs-control-bar", ".vjs-ad-playing",
        ".dplayer", ".dplayer-controller", ".artplayer-app",
        ".fp-player", ".flowplayer", ".video-player", ".media-player",
        "[data-player]"
      ].join(",");
      const mark = function (event) {
        if (!event || event.isTrusted !== true) return;
        const now = Date.now();
        if (now - lastPost < 80) return;
        lastPost = now;
        const target = event.target instanceof Element
          ? event.target : (event.target && event.target.parentElement);
        const inVideoPlayer = !!(target && target.closest && target.closest(playerSelector));
        try {
          window.webkit.messageHandlers.floatWebTrustedGesture.postMessage({
            trusted: true,
            eventType: String(event.type || "input"),
            frameOrigin: String(location.origin || ""),
            inVideoPlayer: inVideoPlayer
          });
        } catch (_) {}
      };
      ["pointerdown", "touchend", "click", "keydown", "submit"].forEach(function (type) {
        document.addEventListener(type, mark, {capture: true, passive: true});
      });
    })();
    """#

    /// Best-effort auto-PiP for sites exposing WebKit's HTMLVideoElement presentation API.
    /// This is a request to WebKit, not a guarantee; websites and iOS can decline the transition.
    static let autoPiP = #"""
    (function () {
      if (window.__floatWebAutoPiPInstalled) return;
      window.__floatWebAutoPiPInstalled = true;
      const requestPiP = function () {
        try {
          if (localStorage.getItem("floatweb.autoPiP") !== "1") return;
          const videos = Array.from(document.querySelectorAll("video"));
          const video = videos.find(function (v) {
            return !v.paused && !v.ended &&
              typeof v.webkitSupportsPresentationMode === "function" &&
              v.webkitSupportsPresentationMode("picture-in-picture") &&
              typeof v.webkitSetPresentationMode === "function";
          });
          if (video) video.webkitSetPresentationMode("picture-in-picture");
        } catch (_) {}
      };
      document.addEventListener("visibilitychange", function () {
        if (document.visibilityState === "hidden") requestPiP();
      }, true);
      window.addEventListener("pagehide", requestPiP, true);
    })();
    """#
}
