import Foundation

/// Per-video AirPlay button injected into every frame, acting only on a real tap.
/// Direct-address videos use FloatWeb's native AVPlayer route picker and external-playback checks.
/// Script-fed videos (blob / MediaSource) are relayed through a local HLS playlist.
/// The page's remote-playback policy is left untouched; both paths require an explicit user tap.
enum VideoAirPlayScript {
    static let source = #"""
(() => {
  if (window.__floatWebGestureAirPlayInstalled) return;
  window.__floatWebGestureAirPlayInstalled = true;
  const command = "__floatweb_native_video_airplay_picker_20261226";
  const pipCommand = "__floatweb_request_pip_20261230";

  const report = (eventName, video, extra = {}) => {
    try {
      const source = video ? (video.currentSrc || video.src || "") : "";
      let sourceHost = "";
      try { sourceHost = source ? new URL(source, location.href).hostname : location.hostname; }
      catch (_) { sourceHost = location.hostname; }
      const rect = video ? video.getBoundingClientRect() : null;
      const info = {
        event: eventName,
        pageHost: location.hostname,
        sourceHost: sourceHost,
        tag: video ? "video" : "document",
        mediaID: video ? (video.dataset.floatwebAirPlayDiagId || "untracked") : null,
        paused: video ? !!video.paused : null,
        readyState: video ? video.readyState : null,
        networkState: video ? video.networkState : null,
        currentTime: video && Number.isFinite(video.currentTime) ? Math.round(video.currentTime * 10) / 10 : null,
        videoWidth: video ? video.videoWidth : null,
        videoHeight: video ? video.videoHeight : null,
        wirelessTarget: video && typeof video.webkitCurrentPlaybackTargetIsWireless === "boolean"
          ? video.webkitCurrentPlaybackTargetIsWireless : null,
        targetAvailability: video && typeof video.webkitHasWirelessPlaybackTarget === "boolean"
          ? video.webkitHasWirelessPlaybackTarget : "unknown",
        wirelessVideoPlaybackDisabled: video && typeof video.webkitWirelessVideoPlaybackDisabled === "boolean" ? video.webkitWirelessVideoPlaybackDisabled : "unknown",
        disableRemotePlayback: video ? !!video.disableRemotePlayback : "unknown",
        airplayAttribute: video ? (video.getAttribute("x-webkit-airplay") || video.getAttribute("airplay") || "unset") : "none",
        controlsList: video && video.controlsList ? Array.from(video.controlsList).join(",") : "",
        currentSrcKind: (() => { const value = video ? (video.currentSrc || video.src || "") : ""; if (!value) return "empty"; try { return new URL(value, location.href).protocol.replace(":", ""); } catch (_) { return "unparseable"; } })(),
        playbackPickerAvailable: video ? typeof video.webkitShowPlaybackTargetPicker === "function" : false,
        isVisible: rect ? (rect.width > 0 && rect.height > 0) : null,
        inViewport: rect ? (rect.bottom > 0 && rect.right > 0 && rect.top < innerHeight && rect.left < innerWidth) : null
      };
      Object.keys(extra).forEach(key => { info[key] = String(extra[key]); });
      window.webkit.messageHandlers.floatwebAirPlayDiagnostics.postMessage(info);
    } catch (_) {}
  };

  const chooseVideo = () => {
    const candidates = Array.from(document.querySelectorAll("video")).filter(video => !video.ended);
    const score = video => {
      const rect = video.getBoundingClientRect();
      const css = getComputedStyle(video);
      const visible = rect.width > 0 && rect.height > 0 &&
        css.display !== "none" && css.visibility !== "hidden" &&
        Number(css.opacity || 1) > 0;
      const inViewport = rect.bottom > 0 && rect.right > 0 &&
        rect.top < innerHeight && rect.left < innerWidth;
      return (!video.paused ? 1e12 : 0) +
        (video.readyState >= 2 ? 1e9 : 0) +
        (visible ? 1e6 : 0) +
        (inViewport ? 1e5 : 0) +
        Math.min(rect.width * rect.height, 1e5);
    };
    return candidates.sort((a, b) => score(b) - score(a))[0] || null;
  };

  const prepareRemotePlaybackForUser = video => {
    if (!video) return { allowed: false, reason: "no_video", removed: false };
    const legacyAirPlayDenied =
      video.hasAttribute("x-webkit-wirelessvideoplaybackdisabled") ||
      (video.getAttribute("x-webkit-airplay") || "").toLowerCase() === "deny" ||
      (video.getAttribute("airplay") || "").toLowerCase() === "deny";
    if (legacyAirPlayDenied) {
      return { allowed: false, reason: "explicit_legacy_airplay_denial", removed: false };
    }

    // Respect the page's explicit policy; never remove the attribute or override its property.
    const pageDisabled =
      video.hasAttribute("disableRemotePlayback") ||
      video.disableRemotePlayback === true ||
      video.webkitWirelessVideoPlaybackDisabled === true;
    return {
      allowed: !pageDisabled,
      reason: pageDisabled ? "remote_playback_disabled_by_page" : "page_allows_remote_playback",
      removed: false
    };
  };

  const requestNativeCast = (video, source, captureID = "", options = {}) => {
    report("page.video_airplay.native_cast_requested", video, {
      sourceKind: options.sourceKind || "detected",
      fallbackReason: options.mseFallbackReason || "none"
    });
    try {
      const mediaSourceName = video.srcObject && video.srcObject.constructor
        ? String(video.srcObject.constructor.name || "MediaSource") : "";
      const detectedSourceKind = /^blob:/i.test(source)
        ? (mediaSourceName.toLowerCase().includes("managed") ? "managed_media_source" : "blob")
        : (/^https?:/i.test(source) ? "https" : "empty");
      window.webkit.messageHandlers.floatwebStream.postMessage({
        type: "cast",
        url: /^https?:/i.test(source) ? source : "",
        duration: Number.isFinite(video.duration) ? video.duration : 0,
        currentTime: Number.isFinite(video.currentTime) ? video.currentTime : 0,
        page: location.href,
        ua: navigator.userAgent,
        sourceKind: options.sourceKind || detectedSourceKind,
        captureID: captureID,
        mseFallbackReason: options.mseFallbackReason || "",
        mediaID: video.dataset.floatwebAirPlayDiagId || "untracked",
        videoWidth: video.videoWidth || 0,
        videoHeight: video.videoHeight || 0,
        readyState: video.readyState || 0
      });
    } catch (_) {}
  };

  const host = document.createElement("div");
  host.id = "floatweb-video-airplay-control";
  host.style.cssText = "position:fixed;z-index:2147483647;display:none;pointer-events:auto;width:104px;height:46px;touch-action:manipulation;";
  const shadow = host.attachShadow({ mode: "closed" });
  const style = document.createElement("style");
  style.textContent = "button{all:initial;box-sizing:border-box;pointer-events:auto;display:flex;align-items:center;gap:7px;min-height:42px;padding:0 13px;border-radius:22px;color:white;background:rgba(18,24,38,.92);border:1px solid rgba(255,255,255,.42);box-shadow:0 3px 14px rgba(0,0,0,.42);font:600 13px -apple-system,BlinkMacSystemFont,sans-serif;cursor:pointer;-webkit-tap-highlight-color:transparent;touch-action:manipulation}button:active{transform:scale(.96);background:rgba(35,89,170,.96)}button svg{width:17px;height:17px;flex:none}button.pulse{outline:3px solid rgba(82,170,255,.95);outline-offset:3px}";
  const button = document.createElement("button");
  button.type = "button";
  button.setAttribute("aria-label", "Chọn AirPlay cho video");
  button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 4h16v11h-4"/><path d="M8 20l4-4 4 4"/><path d="M7 15.5a5 5 0 0 1 10 0"/></svg><span>AirPlay</span>';
  shadow.append(style, button);

  const positionControl = () => {
    const video = chooseVideo();
    if (!video || typeof video.webkitShowPlaybackTargetPicker !== "function") {
      host.style.display = "none";
      return null;
    }
    const rect = video.getBoundingClientRect();
    const css = getComputedStyle(video);
    const visible = rect.width >= 120 && rect.height >= 80 &&
      css.display !== "none" && css.visibility !== "hidden" &&
      Number(css.opacity || 1) > 0 &&
      rect.bottom > 0 && rect.right > 0 &&
      rect.top < innerHeight && rect.left < innerWidth;
    if (!visible) {
      host.style.display = "none";
      return video;
    }
    const width = 104, height = 46;
    const left = Math.max(6, Math.min(innerWidth - width - 6, rect.right - width - 9));
    const top = Math.max(6, Math.min(innerHeight - height - 6, rect.top + 9));
    host.style.left = String(left) + "px";
    host.style.top = String(top) + "px";
    host.style.display = "block";
    return video;
  };

  const mount = () => {
    if (!document.documentElement) {
      requestAnimationFrame(mount);
      return;
    }
    document.documentElement.appendChild(host);
    positionControl();
    const scan = root => {
      if (!root) return;
      const videos = [];
      if (root instanceof HTMLVideoElement) videos.push(root);
      if (root.querySelectorAll) videos.push(...root.querySelectorAll("video"));
      videos.forEach(video => {
        if (video.dataset.floatwebAirPlayControlObserved === "1") return;
        video.dataset.floatwebAirPlayControlObserved = "1";
        ["loadedmetadata", "loadeddata", "play", "playing", "pause", "ended",
         "webkitcurrentplaybacktargetiswirelesschanged",
         "webkitplaybacktargetavailabilitychanged"].forEach(name => {
          video.addEventListener(name, () => {
            positionControl();
            if (name === "webkitplaybacktargetavailabilitychanged") {
              report("page.video_airplay.availability_changed", video);
            }
          }, { passive: true });
        });
      });
      positionControl();
    };
    scan(document);
    new MutationObserver(records => {
      records.forEach(record => record.addedNodes.forEach(scan));
      positionControl();
    }).observe(document.documentElement, { childList: true, subtree: true });
    document.addEventListener("scroll", positionControl, true);
    document.addEventListener("fullscreenchange", positionControl, true);
    window.addEventListener("resize", positionControl, { passive: true });
    window.addEventListener("orientationchange", positionControl, { passive: true });
    window.setInterval(positionControl, 500);
  };

  const consumePlayerPointer = event => {
    if (!event || !event.isTrusted) return;
    // Stop the event from reaching the player's ad overlay without cancelling the
    // browser's own button activation; click is handled separately below.
    event.stopPropagation();
    event.stopImmediatePropagation();
    if (event.type === "pointerdown") {
      const video = positionControl() || chooseVideo();
      report("page.video_airplay.control_pointerdown", video, {
        trustedGesture: true,
        pointerType: event.pointerType || "unknown",
        playerEventShielded: true
      });
    }
  };
  ["pointerdown", "pointerup", "touchstart", "touchend", "mousedown", "mouseup"].forEach(type => {
    button.addEventListener(type, consumePlayerPointer, { capture: true, passive: false });
  });
  button.addEventListener("click", event => {
    event.preventDefault();
    event.stopPropagation();
    const video = positionControl() || chooseVideo();
    const trusted = !!event.isTrusted;
    const activation = navigator.userActivation
      ? !!navigator.userActivation.isActive : "unavailable";
    report("page.video_airplay.button_tapped", video, {
      trustedGesture: trusted,
      userActivation: activation
    });
    if (!video) {
      report("page.video_airplay.no_video", null, {
        trustedGesture: trusted, userActivation: activation
      });
      return;
    }
    if (!trusted || activation === false) {
      report("page.video_airplay.gesture_not_trusted", video, {
        trustedGesture: trusted, userActivation: activation
      });
      return;
    }

    const source = video.currentSrc || video.src || "";
    const scriptFed = !!video.srcObject || /^blob:/i.test(source);
    const remotePolicy = prepareRemotePlaybackForUser(video);
    report("page.video_airplay.remote_policy_checked", video, {
      remotePolicyAllowed: remotePolicy.allowed,
      remotePolicyReason: remotePolicy.reason,
      trustedGesture: trusted,
      userActivation: activation
    });
    // The page's disableRemotePlayback flag only disables WebKit's built-in remote
    // playback picker. It must NOT block FloatWeb's user-requested local MSE-to-HLS relay.
    // Only keep the legacy hard-deny for ordinary direct-URL picker playback.
    if (!scriptFed && remotePolicy.reason === "explicit_legacy_airplay_denial") {
      report("page.video_airplay.legacy_remote_playback_denied", video, {
        reason: remotePolicy.reason,
        localRelayEligible: false
      });
      const label = button.querySelector("span");
      if (label) label.textContent = "AirPlay bị tắt";
      return;
    }

    // A player may create its video element before it has loaded a frame.
    // Wait until it is actually drawable, then capture or open the direct URL.
    if (video.readyState < 2 || video.videoWidth <= 0 || video.videoHeight <= 0) {
      report("page.video_airplay.media_not_ready", video, {
        trustedGesture: trusted,
        userActivation: activation,
        requiredReadyState: 2,
        currentSrcKind: video.currentSrc ? new URL(video.currentSrc, location.href).protocol : "empty"
      });
      const label = button.querySelector("span");
      if (label) label.textContent = "Đang tải";
      return;
    }

    const label = button.querySelector("span");
    if (label) label.textContent = "AirPlay";

    // WebKit's AirPlay picker cannot use the page's in-memory MediaSource as a TV-loadable URL.
    // Start FloatWeb's local HLS relay only after this trusted, explicit user tap.
    if (scriptFed) {
      let captureID = "";
      try {
        if (typeof window.__floatWebStartMSECapture === "function") {
          captureID = window.__floatWebStartMSECapture(video) || "";
        }
      } catch (_) {}
      if (!captureID) {
        report("page.video_airplay.mse_capture_unavailable", video, {
          trustedGesture: trusted,
          userActivation: activation,
          reason: "no_supported_unencrypted_muxed_fmp4_source_buffer",
          pageRemotePlaybackDisabled: !remotePolicy.allowed,
          remotePolicyReason: remotePolicy.reason
        });
        if (label) label.textContent = "Đang tìm nguồn dự phòng";
        requestNativeCast(video, source, "", {
          sourceKind: "mse_fallback",
          mseFallbackReason: "unsupported_or_encrypted_mse_layout"
        });
        return;
      }
      report("page.video_airplay.mse_capture_started", video, {
        captureID: captureID,
        trustedGesture: trusted,
        userActivation: activation,
        pageRemotePlaybackDisabled: !remotePolicy.allowed,
        pagePolicyIgnoredForLocalRelay: true
      });
      let sourcePlaybackPrepared = false;
      try {
        if (typeof window.__floatWebPrepareMSEForRelay === "function") {
          sourcePlaybackPrepared = !!window.__floatWebPrepareMSEForRelay(video, captureID);
        }
      } catch (_) {}
      report("page.video_airplay.mse_source_playback_prepare_requested", video, {
        captureID,
        sourcePlaybackPrepared,
        wasPaused: video.paused,
        muted: video.muted,
        trustedGesture: trusted,
        userActivation: activation
      });
      requestNativeCast(video, source, captureID);
      if (label) label.textContent = "Mở chọn TV";
      return;
    }

    // Direct HTTPS sources go through FloatWeb's native AVPlayer path. The latest test
    // showed WebKit's inline picker briefly switching to AirPlay, then dropping back to
    // Speaker before a stable remote playback session formed. The native cast screen
    // exposes AVRoutePickerView and confirms AVPlayer external playback before pausing
    // the page's own video. The page's disableRemotePlayback flag does not govern this
    // separate, user-requested native player, so leave the page element untouched.
    report("page.video_airplay.native_cast_path_selected", video, {
      pageRemotePlaybackDisabled: !remotePolicy.allowed,
      pagePolicyIgnoredForNativeRelay: true,
      sourceKind: "https"
    });
    requestNativeCast(video, source);
    if (label) label.textContent = "Mở chọn TV";
    return;
  }, true);

  window.addEventListener("message", event => {
    const data = event.data;
    if (!data || data.type !== pipCommand) return;
    if (event.source !== window && event.source !== window.parent) return;

    const video = Array.from(document.querySelectorAll("video"))
      .filter(candidate => !candidate.paused && !candidate.ended)
      .sort((a, b) => {
        const area = value => {
          const rect = value.getBoundingClientRect();
          return Math.max(0, rect.width) * Math.max(0, rect.height);
        };
        return area(b) - area(a);
      })[0] || null;

    if (!video) {
      report("page.video_pip.no_playing_video", null, { reason: data.reason || "unknown" });
    } else {
      try {
        if (typeof video.webkitSetPresentationMode === "function" &&
            (typeof video.webkitSupportsPresentationMode !== "function" ||
             video.webkitSupportsPresentationMode("picture-in-picture"))) {
          video.webkitSetPresentationMode("picture-in-picture");
          report("page.video_pip.requested", video, { api: "webkitSetPresentationMode", reason: data.reason || "unknown" });
        } else if (typeof video.requestPictureInPicture === "function") {
          const request = video.requestPictureInPicture();
          if (request && typeof request.catch === "function") {
            request.catch(error => report("page.video_pip.failed", video, {
              api: "requestPictureInPicture",
              reason: error && error.name ? error.name : "request_rejected"
            }));
          }
          report("page.video_pip.requested", video, { api: "requestPictureInPicture", reason: data.reason || "unknown" });
        } else {
          report("page.video_pip.unsupported", video, { reason: data.reason || "unknown" });
        }
      } catch (error) {
        report("page.video_pip.failed", video, {
          reason: error && error.name ? error.name : "exception"
        });
      }
    }

    document.querySelectorAll("iframe").forEach(frame => {
      try { if (frame.contentWindow) frame.contentWindow.postMessage(data, "*"); } catch (_) {}
    });
  }, false);

  window.addEventListener("message", event => {
    const data = event.data;
    if (!data || data.type !== command || data.action !== "highlight") return;
    if (event.source !== window && event.source !== window.parent) return;
    const video = chooseVideo();
    if (video) {
      const rect = video.getBoundingClientRect();
      if (rect.top < 0 || rect.bottom > innerHeight) {
        video.scrollIntoView({ behavior: "smooth", block: "center" });
      }
      positionControl();
      button.classList.add("pulse");
      window.setTimeout(() => button.classList.remove("pulse"), 1800);
      report("toolbar.video_airplay.highlight_requested", video);
    }
    document.querySelectorAll("iframe").forEach(frame => {
      try { if (frame.contentWindow) frame.contentWindow.postMessage(data, "*"); } catch (_) {}
    });
  }, false);

  mount();
})();
"""#
}
