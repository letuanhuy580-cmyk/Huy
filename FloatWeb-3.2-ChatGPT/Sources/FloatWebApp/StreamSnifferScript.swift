import Foundation

/// Observes player streams while preserving the page's original MSE append calls.
/// A bounded in-memory ring of unencrypted muxed fMP4 fragments supports explicit user-triggered AirPlay.
enum StreamSnifferScript {
    static let messageName = "floatwebStream"

    static let source = #"""
(() => {
  if (window.__floatWebStreamSnifferInstalled) return;
  window.__floatWebStreamSnifferInstalled = true;

  const maxText = 3000000;
  const playlists = new Map();
  const addresses = new Set();
  const capturedSubtitleFiles = new Map();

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
  const isDASHManifestText = text =>
    typeof text === "string" && /<MPD(?:\s|>)/i.test(text.slice(0, 2048));

  const reportDASH = address => {
    const url = absolute(address);
    if (!url || !/^https?:/i.test(url) || addresses.has("dash" + url)) return;
    if (addresses.size > 200) addresses.clear();
    addresses.add("dash" + url);
    post({ type: "dash", url });
  };


  const reportPlaylist = (address, text) => {
    const url = absolute(address);
    if (!url || !isPlaylistText(text) || text.length > maxText) return;
    const previous = playlists.get(url);
    const now = Date.now();
    // Keep live/LL-HLS snapshots current while a cast session is open.
    // Identical responses are still deduplicated; changed manifests may pass once per second.
    if (previous && (previous.text === text || now - previous.time < 1000)) return;
    playlists.set(url, { text, time: now });
    if (playlists.size > 60) playlists.delete(playlists.keys().next().value);
    post({ type: "playlist", url, text });
  };

  const reportSubtitleFile = (address, text, contentType = "") => {
    try {
      const url = absolute(address);
      if (!url || typeof text !== "string" || !text.trim() || text.length > 2500000) return false;
      const head = text.replace(/^\uFEFF/, "").trimStart().slice(0, 4096);
      const looksVTT = /^WEBVTT(?:\s|$)/i.test(head);
      const looksSRT = /(?:^|\n)\s*(?:\d+\s*\n)?\d{1,2}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{1,2}:\d{2}:\d{2}[,.]\d{3}/m.test(head);
      if (!(looksVTT || looksSRT)) return false;
      const path = (() => { try { return new URL(url).pathname.split("/").pop() || ""; } catch (_) { return ""; } })();
      const label = decodeURIComponent(path.replace(/\.(?:vtt|srt)$/i, "") || "Website subtitles");
      const languageMatch = url.match(/(?:^|[._/-])(vi|en|ja|ko|zh|th|fr|de|es|pt)(?:[._/?#-]|$)/i);
      const previous = capturedSubtitleFiles.get(url);
      const format = looksVTT ? "vtt" : "srt";
      if (previous && previous.text === text && previous.format === format) return true;
      capturedSubtitleFiles.set(url, {
        trackID: url, sourceURL: url, label,
        language: languageMatch ? languageMatch[1].toLowerCase() : "",
        isDefault: false, format, text
      });
      if (capturedSubtitleFiles.size > 12) capturedSubtitleFiles.delete(capturedSubtitleFiles.keys().next().value);
      return true;
    } catch (_) { return false; }
  };

  const sendCapturedSubtitleFiles = captureID => {
    try {
      capturedSubtitleFiles.forEach(track => {
        if (track.sentCaptureID === captureID) return;
        track.sentCaptureID = captureID;
        const { sentCaptureID, ...payload } = track;
        post({ type: "website_subtitle_track", captureID, ...payload });
      });
    } catch (_) {}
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

  const startsLikeDASHManifest = buffer => {
    try {
      const head = new Uint8Array(buffer, 0, Math.min(2048, buffer.byteLength));
      return isDASHManifestText(new TextDecoder("utf-8").decode(head));
    } catch (_) { return false; }
  };

  const inspectBlob = (url, blob) => {
    try {
      blob.slice(0, 4096).text().then(head => {
        if (reportSubtitleFile(url, head, blob.type)) {
          blob.text().then(text => reportSubtitleFile(url, text, blob.type), () => {});
        } else if (isPlaylistText(head)) {
          blob.text().then(text => reportPlaylist(url, text), () => {});
        }
      }, () => {});
    } catch (_) {}
  };

  const inspectXHR = function () {
    try {
      if (this.status >= 400) return;
      const url = this.responseURL || this.__floatWebRequestURL;
      const kind = this.responseType;
      if (kind === "" || kind === "text") {
        const text = this.responseText;
        const contentType = this.getResponseHeader("content-type") || "";
        if (reportSubtitleFile(url, text, contentType)) return;
        if (isPlaylistText(text)) reportPlaylist(url, text);
        else if (isDASHManifestText(text)) reportDASH(url);
      } else if (kind === "arraybuffer") {
        const buffer = this.response;
        if (buffer && buffer.byteLength <= maxText) {
          const text = new TextDecoder("utf-8").decode(buffer);
          const contentType = this.getResponseHeader("content-type") || "";
          if (reportSubtitleFile(url, text, contentType)) return;
          if (startsLikePlaylist(buffer)) reportPlaylist(url, text);
          else if (startsLikeDASHManifest(buffer)) reportDASH(url);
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
              const isHLS = type.indexOf("mpegurl") >= 0 || /\.m3u8($|[?#])/i.test(url);
              const isDASH = type.indexOf("dash+xml") >= 0 || /\.mpd($|[?#])/i.test(url);
              const isSubtitle = /\.(?:vtt|srt)($|[?#])/i.test(url) ||
                type.indexOf("text/vtt") >= 0 || type.indexOf("subrip") >= 0 ||
                type.indexOf("subtitle") >= 0;
              const likelyText = length > 0 && length < 300000 &&
                (!type || type.indexOf("text/") === 0 || type.indexOf("octet-stream") >= 0);
              if (isHLS || isDASH || isSubtitle || likelyText) {
                response.clone().text().then(text => {
                  if (reportSubtitleFile(url, text, type)) return;
                  if (isPlaylistText(text)) reportPlaylist(url, text);
                  else if (isDASH || isDASHManifestText(text)) reportDASH(url);
                }, () => {});
              }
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
        if (object && typeof object.addSourceBuffer === "function" && object.sourceBuffers) {
          mediaSourcesByURL.set(url, object);
          if (mediaSourcesByURL.size > 40) mediaSourcesByURL.delete(mediaSourcesByURL.keys().next().value);
          try { queueMicrotask(() => maybeAttachActiveCaptureToMediaSource(object)); } catch (_) {}
        }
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
        else if (/\.mpd($|[?#])/i.test(entry.name)) reportDASH(entry.name);
      });
    }).observe({ type: "resource", buffered: true });
  } catch (_) {}

  // MSE relay is opt-in: it starts only after a real tap on FloatWeb's video control.
  // Only one multiplexed, unencrypted ISO-BMFF SourceBuffer is accepted.
  const reportedSourceBuffers = new WeakSet();
  const sourceBufferTypes = new WeakMap();
  const sourceBufferInfo = new WeakMap();
  const mediaSourcesByURL = new Map();
  const activeMSECaptures = new Map();
  const tracedMediaSourcePrototypes = new WeakSet();
  const tracedAppendBufferPrototypes = new WeakSet();
  let nextSourceBufferID = 0;

  const bytesOf = value => {
    try {
      if (value instanceof ArrayBuffer) return new Uint8Array(value.slice(0));
      if (ArrayBuffer.isView(value)) {
        return new Uint8Array(value.buffer.slice(value.byteOffset, value.byteOffset + value.byteLength));
      }
    } catch (_) {}
    return null;
  };
  const concatBytes = (left, right) => {
    const output = new Uint8Array((left ? left.length : 0) + right.length);
    if (left) output.set(left, 0);
    output.set(right, left ? left.length : 0);
    return output;
  };
  const hasBox = (bytes, name) => {
    if (!bytes || name.length !== 4) return false;
    for (let i = 4; i + 4 <= bytes.length; i++) {
      if (bytes[i] === name.charCodeAt(0) && bytes[i + 1] === name.charCodeAt(1) &&
          bytes[i + 2] === name.charCodeAt(2) && bytes[i + 3] === name.charCodeAt(3)) return true;
    }
    return false;
  };
  const parseTopBoxes = bytes => {
    const result = [];
    if (!bytes) return { boxes: result, consumed: 0 };
    let offset = 0;
    while (offset + 8 <= bytes.length) {
      let size = (bytes[offset] * 0x1000000) + (bytes[offset + 1] << 16) +
        (bytes[offset + 2] << 8) + bytes[offset + 3];
      const type = String.fromCharCode(bytes[offset + 4], bytes[offset + 5],
        bytes[offset + 6], bytes[offset + 7]);
      let header = 8;
      if (size === 1) {
        if (offset + 16 > bytes.length) break;
        const high = (bytes[offset + 8] * 0x1000000) + (bytes[offset + 9] << 16) +
          (bytes[offset + 10] << 8) + bytes[offset + 11];
        const low = (bytes[offset + 12] * 0x1000000) + (bytes[offset + 13] << 16) +
          (bytes[offset + 14] << 8) + bytes[offset + 15];
        size = high * 0x100000000 + low;
        header = 16;
      } else if (size === 0) {
        size = bytes.length - offset;
      }
      if (!Number.isSafeInteger(size) || size < header || offset + size > bytes.length) break;
      result.push({ type, bytes: bytes.slice(offset, offset + size) });
      offset += size;
    }
    return { boxes: result, consumed: offset };
  };
  const topBoxes = bytes => parseTopBoxes(bytes).boxes;
  const extractInitialization = bytes => {
    const boxes = topBoxes(bytes);
    const ftyp = boxes.find(box => box.type === "ftyp");
    const moov = boxes.find(box => box.type === "moov");
    if (!ftyp || !moov) return null;
    const output = new Uint8Array(ftyp.bytes.length + moov.bytes.length);
    output.set(ftyp.bytes, 0);
    output.set(moov.bytes, ftyp.bytes.length);
    return output;
  };
  const mediaOnly = bytes => {
    const parsed = parseTopBoxes(bytes);
    if (!parsed.boxes.length) return bytes;
    const kept = parsed.boxes.filter(box => box.type !== "ftyp" && box.type !== "moov");
    const tail = bytes.slice(parsed.consumed);
    const length = kept.reduce((sum, box) => sum + box.bytes.length, 0) + tail.length;
    const output = new Uint8Array(length);
    let offset = 0;
    kept.forEach(box => { output.set(box.bytes, offset); offset += box.bytes.length; });
    output.set(tail, offset);
    return output;
  };
  const boxPayload = box => {
    const data = box && box.bytes;
    if (!data || data.length < 8) return new Uint8Array(0);
    const shortSize = (data[0] * 0x1000000) + (data[1] << 16) +
      (data[2] << 8) + data[3];
    return data.subarray(shortSize === 1 ? 16 : 8);
  };
  const childBoxes = box => topBoxes(boxPayload(box));
  // Init-only DRM check using structural box boundaries, never compressed sample bytes.
  const protectedInitializationMarker = bytes => {
    const top = topBoxes(bytes);
    if (top.some(box => box.type === "pssh")) return "pssh";
    const moov = top.find(box => box.type === "moov");
    if (!moov) return "";
    const moovChildren = childBoxes(moov);
    if (moovChildren.some(box => box.type === "pssh")) return "pssh";
    for (const trak of moovChildren.filter(box => box.type === "trak")) {
      const mdia = childBoxes(trak).find(box => box.type === "mdia");
      const minf = mdia && childBoxes(mdia).find(box => box.type === "minf");
      const stbl = minf && childBoxes(minf).find(box => box.type === "stbl");
      const stsd = stbl && childBoxes(stbl).find(box => box.type === "stsd");
      if (!stsd) continue;
      const entries = topBoxes(boxPayload(stsd).subarray(8));
      const protectedEntry = entries.find(box =>
        box.type === "encv" || box.type === "enca" || box.type === "pssh");
      if (protectedEntry) return protectedEntry.type;
    }
    return "";
  };
  const bufferedEnd = ranges => {
    try {
      let end = 0;
      for (let i = 0; i < ranges.length; i++) end = Math.max(end, ranges.end(i));
      return end;
    } catch (_) { return 0; }
  };
  const asBase64 = bytes => {
    let binary = "";
    const step = 0x6000;
    for (let offset = 0; offset < bytes.length; offset += step) {
      binary += String.fromCharCode.apply(null, bytes.subarray(offset, Math.min(offset + step, bytes.length)));
    }
    return btoa(binary);
  };
  const postPayload = (kind, info, sequence, bytes, duration = 0, startTime = 0) => {
    if (!info.captureID || !bytes || !bytes.length || bytes.length > 4 * 1024 * 1024) return;
    const chunkSize = 96 * 1024;
    const parts = Math.ceil(bytes.length / chunkSize);
    const payloadID = kind === "init" ? "init-" + info.id : String(sequence);
    for (let part = 0; part < parts; part++) {
      const chunk = bytes.subarray(part * chunkSize, Math.min((part + 1) * chunkSize, bytes.length));
      post({
        type: "mse_payload", captureID: info.captureID, bufferID: info.id,
        payloadKind: kind, payloadID, sequence, duration, startTime, mime: info.mime,
        part, parts, data: asBase64(chunk)
      });
    }
  };

  const subtitleClock = seconds => {
    const ms = Math.max(0, Math.round((Number(seconds) || 0) * 1000));
    const hours = Math.floor(ms / 3600000);
    const minutes = Math.floor((ms % 3600000) / 60000);
    const wholeSeconds = Math.floor((ms % 60000) / 1000);
    const remainder = ms % 1000;
    return String(hours).padStart(2, "0") + ":" +
      String(minutes).padStart(2, "0") + ":" +
      String(wholeSeconds).padStart(2, "0") + "." +
      String(remainder).padStart(3, "0");
  };

  const startSubtitleCollection = (session, video) => {
    const fingerprint = session.subtitleFingerprints || (session.subtitleFingerprints = new Map());
    const originalModes = session.subtitleModes || (session.subtitleModes = new Map());
    const collect = () => {
      try {
        sendCapturedSubtitleFiles(session.captureID);
        const tracks = Array.from(video.textTracks || []);
        const elements = Array.from(video.querySelectorAll("track"));
        const subtitleTracks = tracks.filter(track => {
          const kind = String(track.kind || "").toLowerCase();
          return kind === "subtitles" || kind === "captions" || kind === "forced";
        });
        const hasShowingTrack = subtitleTracks.some(track => track.mode === "showing");
        subtitleTracks.forEach((track, index) => {
          const element = elements.find(candidate => candidate.track === track) || null;
          if (element && element.src && track.mode === "disabled") {
            if (!originalModes.has(track)) originalModes.set(track, track.mode);
            try { track.mode = "hidden"; } catch (_) {}
          }
          const cues = track.cues ? Array.from(track.cues) : [];
          if (!cues.length) return;
          const selected = cues.slice(0, 12000).filter(cue =>
            Number.isFinite(cue.startTime) && Number.isFinite(cue.endTime) &&
            cue.endTime > cue.startTime && typeof cue.text === "string" && cue.text.length
          );
          if (!selected.length) return;
          const trackID = element && element.src
            ? absolute(element.src)
            : "texttrack:" + [kind, track.language || "", track.label || "", index].join(":");
          const text = "WEBVTT\n\n" + selected.map(cue =>
            subtitleClock(cue.startTime) + " --> " + subtitleClock(cue.endTime) +
            "\n" + cue.text.replace(/\r\n/g, "\n").replace(/\r/g, "\n")
          ).join("\n\n") + "\n";
          if (text.length > 2500000) return;
          let hash = 2166136261;
          for (let i = 0; i < text.length; i++) {
            hash ^= text.charCodeAt(i);
            hash = Math.imul(hash, 16777619);
          }
          const isDefault = track.mode === "showing" ||
            (!hasShowingTrack && !!(element && element.default));
          const signature = String(hash >>> 0) + "|" + selected.length +
            "|" + track.mode + "|" + String(isDefault);
          if (fingerprint.get(trackID) === signature) return;
          fingerprint.set(trackID, signature);
          post({
            type: "website_subtitle_track",
            captureID: session.captureID,
            trackID,
            sourceURL: element && element.src ? absolute(element.src) : "",
            label: (element && element.label) || track.label || track.language || "Website subtitles",
            language: (element && element.srclang) || track.language || "",
            isDefault,
            format: "vtt",
            text
          });
        });
      } catch (_) {}
    };
    collect();
    if (!session.subtitleTimer) session.subtitleTimer = window.setInterval(collect, 1200);
  };

  // Continue the explicitly user-authorized relay if the same video element
  // replaces its ManagedMediaSource/MediaSource during playback.
  const mediaSourceURL = mediaSource => {
    try {
      for (const [url, candidate] of mediaSourcesByURL.entries()) {
        if (candidate === mediaSource) return url;
      }
    } catch (_) {}
    return "";
  };
  const mediaSourceForVideo = video => {
    try {
      if (video && video.srcObject && video.srcObject.sourceBuffers) return video.srcObject;
      const address = video ? (video.currentSrc || video.src || "") : "";
      return address ? (mediaSourcesByURL.get(address) || null) : null;
    } catch (_) { return null; }
  };
  const cachedSegmentsNearCurrentTime = (info, video) => {
    let selected = info.recentSegments.slice();
    if (!selected.length) return selected;
    const currentTime = video && Number.isFinite(video.currentTime) ? video.currentTime : 0;
    let startIndex = selected.findIndex(segment =>
      currentTime >= segment.startTime && currentTime <= segment.startTime + segment.duration
    );
    if (startIndex < 0) {
      startIndex = selected.findIndex(segment => segment.startTime >= currentTime);
    }
    if (startIndex < 0) startIndex = Math.max(0, selected.length - 12);
    const windowStart = Math.max(0, startIndex - 1);
    return selected.slice(windowStart, Math.min(selected.length, startIndex + 12));
  };
  const maybeAttachActiveCaptureToMediaSource = mediaSource => {
    try {
      const buffers = Array.from(mediaSource && mediaSource.sourceBuffers ? mediaSource.sourceBuffers : []);
      if (buffers.length !== 1) return false;
      const buffer = buffers[0];
      const info = sourceBufferInfo.get(buffer);
      if (!info || info.captureID) return false;
      const session = Array.from(activeMSECaptures.values()).find(candidate =>
        candidate && candidate.video && candidate.video.isConnected &&
        mediaSourceForVideo(candidate.video) === mediaSource
      );
      if (!session || session.infos.has(info)) return false;

      const video = session.video;
      const mime = String(info.mime || "");
      const hasVideoCodec = /(?:avc1|avc3|hvc1|hev1|vp09|av01)/i.test(mime);
      const hasAudioCodec = /(?:mp4a|ac-3|ec-3|opus)/i.test(mime);
      if (!/^video\/mp4/i.test(mime) || !hasVideoCodec || !hasAudioCodec) {
        post({
          type: "mse_capture_continue_rejected", captureID: session.captureID,
          bufferID: info.id, reason: "replacement_source_not_one_muxed_video_mp4",
          mime, sourceURL: mediaSourceURL(mediaSource)
        });
        return false;
      }
      if (video.mediaKeys) {
        post({
          type: "mse_capture_continue_rejected", captureID: session.captureID,
          bufferID: info.id, reason: "encrypted_media_keys_present",
          sourceURL: mediaSourceURL(mediaSource)
        });
        return false;
      }
      const protectedMarker = info.initData
        ? protectedInitializationMarker(info.initData) : "";
      if (protectedMarker) {
        post({
          type: "mse_capture_continue_rejected", captureID: session.captureID,
          bufferID: info.id, reason: "protected_initialization",
          marker: protectedMarker, sourceURL: mediaSourceURL(mediaSource)
        });
        return false;
      }

      const replacedBufferIDs = Array.from(session.infos)
        .filter(previous => previous && previous !== info)
        .map(previous => previous.id);
      // Only the SourceBuffer currently attached to the video element belongs to
      // this relay generation. Detach old buffers so their late append callbacks
      // cannot interleave fragments with the replacement timeline.
      session.infos.forEach(previous => {
        if (!previous || previous === info) return;
        if (previous.captureID === session.captureID) previous.captureID = null;
        previous.pendingMediaBytes = new Uint8Array(0);
        previous.pendingMediaDuration = 0;
        previous.pendingMediaSequence = 0;
        previous.pendingMediaStartTime = 0;
      });
      session.infos.clear();
      info.captureID = session.captureID;
      info.initSent = false;
      session.infos.add(info);
      post({
        type: "mse_capture_continue", captureID: session.captureID,
        bufferID: info.id, replacedBufferIDs: replacedBufferIDs.join(","),
        mime, sourceURL: mediaSourceURL(mediaSource),
        currentTime: Number.isFinite(video.currentTime) ? video.currentTime : 0
      });
      if (info.initData) {
        postPayload("init", info, 0, info.initData);
        info.initSent = true;
      }
      cachedSegmentsNearCurrentTime(info, video).forEach(segment => {
        postPayload("segment", info, segment.sequence, segment.bytes, segment.duration, segment.startTime);
      });
      return true;
    } catch (_) {
      return false;
    }
  };
  const scheduleActiveCaptureAttachment = video => {
    try {
      queueMicrotask(() => {
        const mediaSource = mediaSourceForVideo(video);
        if (mediaSource) maybeAttachActiveCaptureToMediaSource(mediaSource);
      });
    } catch (_) {}
  };

  const traceMediaSource = Constructor => {
    try {
      if (!Constructor || !Constructor.prototype) return;
      const prototype = Constructor.prototype;
      if (tracedMediaSourcePrototypes.has(prototype)) return;
      const originalAdd = prototype.addSourceBuffer;
      if (typeof originalAdd !== "function") return;
      prototype.addSourceBuffer = function (mimeType) {
        const buffer = originalAdd.apply(this, arguments);
        const mime = String(mimeType || "");
        sourceBufferTypes.set(buffer, mime);
        const info = {
          id: "sb" + (++nextSourceBufferID),
          mediaSource: this,
          mime,
          initData: null,
          initCandidate: null,
          initSent: false,
          captureID: null,
          appendSequence: 0,
          pendingMediaBytes: new Uint8Array(0),
          pendingMediaDuration: 0,
          pendingMediaSequence: 0,
          pendingMediaStartTime: 0,
          recentSegments: [],
          recentSegmentBytes: 0,
          lastBufferedEnd: bufferedEnd(buffer.buffered)
        };
        sourceBufferInfo.set(buffer, info);
        try { queueMicrotask(() => maybeAttachActiveCaptureToMediaSource(this)); } catch (_) {}
        try {
          post({ type: "mse", kind: "source_buffer", mime });
          const bufferPrototype = Object.getPrototypeOf(buffer);
          if (bufferPrototype && !tracedAppendBufferPrototypes.has(bufferPrototype) &&
              typeof bufferPrototype.appendBuffer === "function") {
            const originalAppend = bufferPrototype.appendBuffer;
            bufferPrototype.appendBuffer = function (data) {
              const state = sourceBufferInfo.get(this);
              const bytes = bytesOf(data);
              if (!reportedSourceBuffers.has(this)) {
                reportedSourceBuffers.add(this);
                post({
                  type: "mse", kind: "first_append",
                  mime: state ? state.mime : (sourceBufferTypes.get(this) || ""),
                  bytes: bytes ? bytes.length : 0
                });
              }

              if (state && bytes && bytes.length <= 4 * 1024 * 1024 && !state.initData) {
                if (hasBox(bytes, "ftyp") || hasBox(bytes, "moov") || state.initCandidate) {
                  state.initCandidate = concatBytes(state.initCandidate, bytes);
                  const initialization = extractInitialization(state.initCandidate);
                  if (initialization) {
                    state.initData = initialization;
                    state.initCandidate = null;
                    if (state.captureID && !state.initSent) {
                      const protectedMarker = protectedInitializationMarker(initialization);
                      if (protectedMarker) {
                        post({ type: "mse_capture_rejected", captureID: state.captureID,
                          reason: "protected_init", marker: protectedMarker });
                        state.captureID = null;
                      } else {
                        postPayload("init", state, 0, initialization);
                        state.initSent = true;
                      }
                    }
                  }
                  if (state.initCandidate && state.initCandidate.length > 2 * 1024 * 1024) {
                    state.initCandidate = null;
                  }
                }
              }

              if (!state || !bytes || !bytes.length) {
                return originalAppend.apply(this, arguments);
              }

              // Keep a bounded copy of complete fMP4 appends before the AirPlay button is
              // tapped. MSE may already have tens of seconds buffered, with no new append
              // arriving until much later; the relay needs those existing fragments.
              const sequence = ++state.appendSequence;
              const before = bufferedEnd(this.buffered);
              if (state.pendingMediaBytes.length === 0) {
                state.pendingMediaSequence = sequence;
                state.pendingMediaStartTime = before;
              }
              const handler = () => {
                const after = bufferedEnd(this.buffered);
                const duration = Math.max(0, after - before);
                const media = mediaOnly(bytes);
                state.pendingMediaBytes = concatBytes(state.pendingMediaBytes, media);
                state.pendingMediaDuration += duration;
                if (state.pendingMediaBytes.length > 8 * 1024 * 1024) {
                  if (state.captureID) {
                    post({
                      type: "mse_capture_fragment_skipped",
                      captureID: state.captureID,
                      reason: "incomplete_fragment_buffer_limit",
                      bytes: state.pendingMediaBytes.length
                    });
                  }
                  state.pendingMediaBytes = new Uint8Array(0);
                  state.pendingMediaDuration = 0;
                  state.pendingMediaSequence = 0;
                  state.pendingMediaStartTime = after;
                  return;
                }
                const parsed = parseTopBoxes(state.pendingMediaBytes);
                let hasMoof = false;
                let lastMediaEnd = -1;
                parsed.boxes.forEach((box, index) => {
                  if (box.type === "moof") hasMoof = true;
                  if (box.type === "mdat" && hasMoof) lastMediaEnd = index;
                });
                if (lastMediaEnd >= 0) {
                  const completedBoxes = parsed.boxes.slice(0, lastMediaEnd + 1);
                  const completedBytes = new Uint8Array(
                    completedBoxes.reduce((sum, box) => sum + box.bytes.length, 0)
                  );
                  let offset = 0;
                  completedBoxes.forEach(box => {
                    completedBytes.set(box.bytes, offset);
                    offset += box.bytes.length;
                  });
                  if (hasBox(completedBytes, "moof") && hasBox(completedBytes, "mdat")) {
                    const segmentSequence = state.pendingMediaSequence || sequence;
                    const segmentDuration = state.pendingMediaDuration;
                    const segmentStartTime = state.pendingMediaStartTime;
                    if (completedBytes.length <= 4 * 1024 * 1024) {
                      const cachedSegment = {
                        sequence: segmentSequence,
                        startTime: segmentStartTime,
                        duration: segmentDuration,
                        bytes: completedBytes
                      };
                      state.recentSegments.push(cachedSegment);
                      state.recentSegmentBytes += completedBytes.length;
                      while (state.recentSegments.length > 128 ||
                             state.recentSegmentBytes > 32 * 1024 * 1024) {
                        const discarded = state.recentSegments.shift();
                        if (discarded) state.recentSegmentBytes -= discarded.bytes.length;
                      }
                      if (state.captureID) {
                        postPayload("segment", state, segmentSequence, completedBytes, segmentDuration, segmentStartTime);
                      }
                    } else if (state.captureID) {
                      post({
                        type: "mse_capture_fragment_skipped",
                        captureID: state.captureID,
                        reason: "fragment_over_4mb",
                        bytes: completedBytes.length
                      });
                    }
                  }
                  const remainingBoxes = parsed.boxes.slice(lastMediaEnd + 1);
                  const remainingSize = remainingBoxes.reduce((sum, box) => sum + box.bytes.length, 0);
                  const tail = state.pendingMediaBytes.slice(parsed.consumed);
                  const remainder = new Uint8Array(remainingSize + tail.length);
                  offset = 0;
                  remainingBoxes.forEach(box => {
                    remainder.set(box.bytes, offset);
                    offset += box.bytes.length;
                  });
                  remainder.set(tail, offset);
                  state.pendingMediaBytes = remainder;
                  state.pendingMediaDuration = 0;
                  state.pendingMediaSequence = remainder.length ? sequence : 0;
                  state.pendingMediaStartTime = after;
                }
              };
              this.addEventListener("updateend", handler, { once: true });
              try {
                return originalAppend.apply(this, arguments);
              } catch (error) {
                this.removeEventListener("updateend", handler);
                throw error;
              }
            };
            tracedAppendBufferPrototypes.add(bufferPrototype);
          }
        } catch (_) {}
        return buffer;
      };
      tracedMediaSourcePrototypes.add(prototype);
    } catch (_) {}
  };

  const startMSECapture = video => {
    try {
      if (navigator.userActivation && !navigator.userActivation.isActive) {
        post({ type: "mse_capture_rejected", reason: "no_active_user_gesture" });
        return "";
      }
      let mediaSource = video && video.srcObject && video.srcObject.sourceBuffers
        ? video.srcObject : null;
      const sourceAddress = video ? (video.currentSrc || video.src || "") : "";
      if (!mediaSource && sourceAddress) mediaSource = mediaSourcesByURL.get(sourceAddress) || null;
      if (!mediaSource || !mediaSource.sourceBuffers) {
        post({ type: "mse_capture_rejected", reason: "media_source_not_found" });
        return "";
      }
      const buffers = Array.from(mediaSource.sourceBuffers);
      if (buffers.length !== 1) {
        post({ type: "mse_capture_rejected", reason: "requires_one_muxed_source_buffer", buffers: buffers.length });
        return "";
      }
      const buffer = buffers[0];
      const info = sourceBufferInfo.get(buffer);
      const mime = info ? info.mime : "";
      const hasVideoCodec = /(?:avc1|avc3|hvc1|hev1|vp09|av01)/i.test(mime);
      const hasAudioCodec = /(?:mp4a|ac-3|ec-3|opus)/i.test(mime);
      if (!info || !/^video\/mp4/i.test(mime) || !hasVideoCodec || !hasAudioCodec) {
        post({ type: "mse_capture_rejected", reason: "requires_muxed_video_mp4_and_audio", mime });
        return "";
      }
      if (video.mediaKeys) {
        post({ type: "mse_capture_rejected", reason: "encrypted_media_keys_present" });
        return "";
      }
      const protectedMarker = info.initData
        ? protectedInitializationMarker(info.initData) : "";
      if (protectedMarker) {
        post({ type: "mse_capture_rejected", reason: "protected_init", marker: protectedMarker });
        return "";
      }

      const existingCapture = Array.from(activeMSECaptures.values()).find(session =>
        session && session.video === video && session.infos.has(info) &&
        info.captureID === session.captureID
      );
      if (existingCapture) {
        post({
          type: "mse_capture_reused",
          captureID: existingCapture.captureID,
          bufferID: info.id,
          currentTime: Number.isFinite(video.currentTime) ? video.currentTime : 0
        });
        startSubtitleCollection(existingCapture, video);
        return existingCapture.captureID;
      }

      const captureID = "mse-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 10);
      info.captureID = captureID;
      const session = { captureID, video, infos: new Set([info]), subtitleTimer: null, subtitleFingerprints: new Map() };
      activeMSECaptures.set(captureID, session);
      video.addEventListener("ended", () => {
        if (activeMSECaptures.get(captureID) === session) {
          post({ type: "mse_capture_end", captureID: captureID });
          stopMSECapture(captureID);
        }
      }, { once: true });
      info.initSent = false;
      info.lastBufferedEnd = bufferedEnd(buffer.buffered);
      const currentTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
      let selectedSegments = info.recentSegments.slice();
      if (selectedSegments.length) {
        let startIndex = selectedSegments.findIndex(segment =>
          currentTime >= segment.startTime &&
          currentTime <= segment.startTime + segment.duration
        );
        if (startIndex < 0) {
          startIndex = selectedSegments.findIndex(segment => segment.startTime >= currentTime);
        }
        if (startIndex < 0) startIndex = Math.max(0, selectedSegments.length - 12);
        const windowStart = Math.max(0, startIndex - 1);
        selectedSegments = selectedSegments.slice(windowStart, Math.min(selectedSegments.length, startIndex + 12));
      }
      post({
        type: "mse_capture_start", captureID, bufferID: info.id, mime,
        currentTime,
        duration: Number.isFinite(video.duration) ? video.duration : 0,
        cachedSegments: selectedSegments.length,
        cachedBytes: selectedSegments.reduce((sum, segment) => sum + segment.bytes.length, 0),
        startBufferTime: selectedSegments[0] ? selectedSegments[0].startTime : "none"
      });
      startSubtitleCollection(session, video);
      if (info.initData) {
        postPayload("init", info, 0, info.initData);
        info.initSent = true;
      }
      selectedSegments.forEach(segment => {
        postPayload("segment", info, segment.sequence, segment.bytes, segment.duration, segment.startTime);
      });
      return captureID;
    } catch (_) {
      return "";
    }
  };
  window.__floatWebStartMSECapture = startMSECapture;
  const stopMSECapture = captureID => {
    const id = String(captureID || "");
    const session = activeMSECaptures.get(id);
    if (!session) return false;
    if (session.subtitleTimer) {
      window.clearInterval(session.subtitleTimer);
      session.subtitleTimer = null;
    }
    if (session.subtitleModes) {
      session.subtitleModes.forEach((mode, track) => {
        try { track.mode = mode; } catch (_) {}
      });
      session.subtitleModes.clear();
    }
    session.infos.forEach(info => {
      if (info.captureID === id) info.captureID = null;
      info.pendingMediaBytes = new Uint8Array(0);
      info.pendingMediaDuration = 0;
      info.pendingMediaSequence = 0;
    });
    activeMSECaptures.delete(id);
    return true;
  };
  window.__floatWebStopMSECapture = stopMSECapture;

  traceMediaSource(window.MediaSource);
  traceMediaSource(window.ManagedMediaSource);

  const inspectActiveMSEVideoSource = event => {
    const video = event.target;
    if (!(video instanceof HTMLVideoElement)) return;
    scheduleActiveCaptureAttachment(video);
  };
  document.addEventListener("loadstart", inspectActiveMSEVideoSource, true);
  document.addEventListener("loadedmetadata", inspectActiveMSEVideoSource, true);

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

  // Direct-stream casts pause the WebView player. MSE relay casts mute it but keep it
  // running so the page continues to append new media fragments for the TV.
  const preCastMutedState = new WeakMap();
  let mutedForMSERelay = [];
  window.__floatWebPrepareMSEForRelay = (video, captureID = "") => {
    try {
      if (!(video instanceof HTMLVideoElement) || !video.isConnected || video.ended) return false;
      if (!preCastMutedState.has(video)) preCastMutedState.set(video, !!video.muted);
      if (!mutedForMSERelay.includes(video)) mutedForMSERelay.push(video);
      video.muted = true;
      const fields = {
        captureID: String(captureID || ""),
        pausedBefore: String(video.paused),
        readyState: String(video.readyState),
        currentTime: String(Number.isFinite(video.currentTime) ? video.currentTime : 0)
      };
      if (video.paused) {
        const result = video.play();
        if (result && typeof result.then === "function") {
          result.then(() => {
            post({ type: "mse_source_playback", outcome: "playing", ...fields });
          }).catch(error => {
            post({
              type: "mse_source_playback",
              outcome: "rejected",
              reason: error && error.name ? String(error.name) : "play_rejected",
              ...fields
            });
          });
        } else {
          post({ type: "mse_source_playback", outcome: "play_requested", ...fields });
        }
      } else {
        post({ type: "mse_source_playback", outcome: "already_playing", ...fields });
      }
      return true;
    } catch (error) {
      post({
        type: "mse_source_playback",
        outcome: "error",
        reason: error && error.name ? String(error.name) : "unknown"
      });
      return false;
    }
  };
  window.addEventListener("message", event => {
    const data = event.data;
    if (!data || (data.type !== "__floatweb_pause_media" &&
                  data.type !== "__floatweb_resume_media" &&
                  data.type !== "__floatweb_mute_media" &&
                  data.type !== "__floatweb_unmute_media" &&
                  data.type !== "__floatweb_stop_mse_capture")) return;
    if (event.source !== window && event.source !== window.parent) return;

    if (data.type === "__floatweb_stop_mse_capture") {
      stopMSECapture(data.captureID);
    } else if (data.type === "__floatweb_mute_media") {
      mutedForMSERelay = Array.from(document.querySelectorAll("video"));
      mutedForMSERelay.forEach(video => {
        if (!preCastMutedState.has(video)) preCastMutedState.set(video, !!video.muted);
        try { video.muted = true; } catch (_) {}
      });
    } else if (data.type === "__floatweb_unmute_media") {
      const previous = mutedForMSERelay.slice();
      mutedForMSERelay = [];
      previous.forEach(video => {
        try {
          if (video && video.isConnected && preCastMutedState.has(video)) {
            video.muted = preCastMutedState.get(video);
            preCastMutedState.delete(video);
          }
        } catch (_) {}
      });
    } else if (data.type === "__floatweb_pause_media") {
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
