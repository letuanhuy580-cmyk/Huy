import Foundation

/// Watches what the page's player downloads so the native cast screen can open the same stream.
/// Read-only: requests, responses and media elements are passed through unchanged.
enum StreamSnifferScript {
    static let messageName = "floatwebStream"

    static let source = #"""
(() => {
  if (window.__floatWebStreamSnifferInstalled) return;
  window.__floatWebStreamSnifferInstalled = true;

  const maxText = 3000000;
  const playlists = new Map();
  const addresses = new Set();

  const post = payload => {
    try {
      payload.page = location.href;
      payload.ua = navigator.userAgent;
      window.webkit.messageHandlers.floatwebStream.postMessage(payload);
    } catch (_) {}
  };

  const absolute = value => {
    try { return new URL(String(value), location.href).href; } catch (_) { return ""; }
  };

  const isPlaylistText = text =>
    typeof text === "string" && text.slice(0, 64).trimStart().startsWith("#EXTM3U");

  const reportPlaylist = (address, text) => {
    const url = absolute(address);
    if (!url || !isPlaylistText(text) || text.length > maxText) return;
    const previous = playlists.get(url);
    const now = Date.now();
    // Live playlists reload every few seconds; one update in ten seconds is enough.
    if (previous && (previous.text === text || now - previous.time < 10000)) return;
    playlists.set(url, { text, time: now });
    if (playlists.size > 60) playlists.delete(playlists.keys().next().value);
    post({ type: "playlist", url, text });
  };

  const reportAddress = (type, address, extra = {}) => {
    const url = absolute(address);
    if (!/^https?:/i.test(url) || addresses.has(type + url)) return;
    if (addresses.size > 200) addresses.clear();
    addresses.add(type + url);
    post(Object.assign({ type, url }, extra));
  };

  const startsLikePlaylist = buffer => {
    try {
      const head = new Uint8Array(buffer, 0, Math.min(16, buffer.byteLength));
      const skip = head[0] === 0xEF && head[1] === 0xBB && head[2] === 0xBF ? 3 : 0;
      return isPlaylistText(String.fromCharCode.apply(null, head.subarray(skip)));
    } catch (_) { return false; }
  };

  const inspectBlob = (url, blob) => {
    try {
      blob.slice(0, 16).text().then(head => {
        if (isPlaylistText(head)) blob.text().then(text => reportPlaylist(url, text), () => {});
      }, () => {});
    } catch (_) {}
  };

  const inspectXHR = function () {
    try {
      if (this.status >= 400) return;
      const url = this.responseURL || this.__floatWebRequestURL;
      const kind = this.responseType;
      if (kind === "" || kind === "text") {
        if (isPlaylistText(this.responseText)) reportPlaylist(url, this.responseText);
      } else if (kind === "arraybuffer") {
        const buffer = this.response;
        if (buffer && buffer.byteLength <= maxText && startsLikePlaylist(buffer)) {
          reportPlaylist(url, new TextDecoder("utf-8").decode(buffer));
        }
      } else if (kind === "blob") {
        const blob = this.response;
        if (blob && blob.size <= maxText) inspectBlob(url, blob);
      }
    } catch (_) {}
  };

  try {
    const prototype = XMLHttpRequest.prototype;
    const originalOpen = prototype.open;
    prototype.open = function (method, address) {
      try {
        this.__floatWebRequestURL = String(address);
        if (!this.__floatWebListening) {
          this.__floatWebListening = true;
          this.addEventListener("load", inspectXHR);
        }
      } catch (_) {}
      return originalOpen.apply(this, arguments);
    };
  } catch (_) {}

  try {
    const originalFetch = window.fetch;
    if (typeof originalFetch === "function") {
      window.fetch = function (input) {
        const promise = originalFetch.apply(this, arguments);
        try {
          promise.then(response => {
            try {
              if (!response.ok) return;
              const url = response.url || absolute(input && input.url ? input.url : input);
              const type = (response.headers.get("content-type") || "").toLowerCase();
              const length = Number(response.headers.get("content-length") || 0);
              const likely = type.indexOf("mpegurl") >= 0 || /\.m3u8($|[?#])/i.test(url) ||
                (length > 0 && length < 300000 &&
                  (!type || type.indexOf("text/") === 0 || type.indexOf("octet-stream") >= 0));
              if (likely) response.clone().text().then(text => reportPlaylist(url, text), () => {});
            } catch (_) {}
          }, () => {});
        } catch (_) {}
        return promise;
      };
    }
  } catch (_) {}

  // Some players rewrite the playlist in script and feed it back through a blob: address.
  try {
    const originalCreate = URL.createObjectURL;
    URL.createObjectURL = function (object) {
      const url = originalCreate.apply(this, arguments);
      try {
        if (typeof Blob !== "undefined" && object instanceof Blob &&
            object.size > 7 && object.size <= maxText &&
            (/mpegurl/i.test(object.type) || !/^(video|audio|image|font)\//i.test(object.type))) {
          inspectBlob(url, object);
        }
      } catch (_) {}
      return url;
    };
  } catch (_) {}

  try {
    new PerformanceObserver(list => {
      list.getEntries().forEach(entry => {
        if (/\.m3u8($|[?#])/i.test(entry.name)) reportAddress("url", entry.name);
      });
    }).observe({ type: "resource", buffered: true });
  } catch (_) {}

  document.addEventListener("loadedmetadata", event => {
    try {
      const video = event.target;
      if (!(video instanceof HTMLVideoElement)) return;
      video.querySelectorAll("source").forEach(source => {
        if (/mpegurl/i.test(source.type || "") && source.src) reportAddress("url", source.src);
      });
      const current = video.currentSrc || video.src || "";
      if (/^https?:/i.test(current)) {
        reportAddress("media", current, {
          duration: Number.isFinite(video.duration) ? video.duration : 0
        });
      }
    } catch (_) {}
  }, true);

  // Pause only after AirPlay becomes active; restore the same videos if the route drops.
  // The message is forwarded into nested players so iframe playback follows the same state.
  window.addEventListener("message", event => {
    const data = event.data;
    if (!data || (data.type !== "__floatweb_pause_media" &&
                  data.type !== "__floatweb_resume_media")) return;
    if (event.source !== window && event.source !== window.parent) return;

    if (data.type === "__floatweb_pause_media") {
      if (!Array.isArray(window.__floatwebPausedVideos)) {
        window.__floatwebPausedVideos = Array.from(document.querySelectorAll("video"))
          .filter(video => !video.paused && !video.ended);
      }
      document.querySelectorAll("video").forEach(video => {
        try { video.pause(); } catch (_) {}
      });
    } else {
      const previous = Array.isArray(window.__floatwebPausedVideos)
        ? window.__floatwebPausedVideos.slice() : [];
      window.__floatwebPausedVideos = null;
      previous.forEach(video => {
        try {
          if (video && video.isConnected && video.paused && !video.ended) {
            const result = video.play();
            if (result && typeof result.catch === "function") result.catch(() => {});
          }
        } catch (_) {}
      });
    }

    document.querySelectorAll("iframe").forEach(frame => {
      try { frame.contentWindow.postMessage(data, "*"); } catch (_) {}
    });
  });
})();
"""#
}
