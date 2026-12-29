import Foundation
import AVFoundation
import WebKit
import UIKit

/// Privacy-conscious diagnostics for WebKit media playback and AirPlay routing.
/// It records event metadata only; never stores full URLs, query strings, page text, or account data.
final class AirPlayDiagnostics: NSObject, WKScriptMessageHandler {
    static let shared = AirPlayDiagnostics()
    static let messageName = "floatwebAirPlayDiagnostics"

    static let mediaProbeScript = #"""
    (() => {
      const bridgeName = "floatwebAirPlayDiagnostics";
      const objectURLKinds = new Map();
      let nextMediaID = 0;
      const describeRanges = ranges => {
        try {
          const parts = [];
          for (let i = Math.max(0, ranges.length - 4); i < ranges.length; i++) {
            parts.push(ranges.start(i).toFixed(1) + "-" + ranges.end(i).toFixed(1));
          }
          return parts.join(",") || "none";
        } catch (_) { return "unavailable"; }
      };
      const bufferAheadSeconds = media => {
        try {
          const now = media.currentTime, ranges = media.buffered;
          for (let i = 0; i < ranges.length; i++) {
            if (now >= ranges.start(i) - 0.5 && now <= ranges.end(i)) return Math.round((ranges.end(i) - now) * 10) / 10;
          }
          return 0;
        } catch (_) { return null; }
      };
      const emit = (eventName, element, mediaEvent = null, extra = null) => {
        try {
          const media = element && (element instanceof HTMLMediaElement);
          const source = media ? (element.currentSrc || element.src || "") : "";
          let sourceHost = "";
          try { sourceHost = source ? new URL(source, location.href).hostname : location.hostname; }
          catch (_) { sourceHost = location.hostname; }
          const rect = media ? element.getBoundingClientRect() : null;
          const style = media ? getComputedStyle(element) : null;
          const mediaID = media
            ? (element.dataset.floatwebAirPlayDiagId || (element.dataset.floatwebAirPlayDiagId = String(++nextMediaID)))
            : null;
          const visible = media ? (
            rect.width > 0 && rect.height > 0 &&
            style.display !== "none" && style.visibility !== "hidden" &&
            Number(style.opacity || 1) > 0
          ) : null;
          const inViewport = media ? (
            rect.bottom > 0 && rect.right > 0 &&
            rect.top < window.innerHeight && rect.left < window.innerWidth
          ) : null;
          const quality = media && element instanceof HTMLVideoElement && typeof element.getVideoPlaybackQuality === "function"
            ? element.getVideoPlaybackQuality() : null;
          const info = {
            event: eventName,
            mediaID: mediaID,
            buffered: media ? describeRanges(element.buffered) : null,
            bufferAhead: media ? bufferAheadSeconds(element) : null,
            seekable: media ? describeRanges(element.seekable) : null,
            playbackRate: media ? element.playbackRate : null,
            totalVideoFrames: quality ? quality.totalVideoFrames : null,
            droppedVideoFrames: quality ? quality.droppedVideoFrames : null,
            webkitDecodedFrames: media && typeof element.webkitDecodedFrameCount === "number" ? element.webkitDecodedFrameCount : null,
            webkitDroppedFrames: media && typeof element.webkitDroppedFrameCount === "number" ? element.webkitDroppedFrameCount : null,
            isVisible: visible,
            inViewport: inViewport,
            boxWidth: media ? Math.round(rect.width) : null,
            boxHeight: media ? Math.round(rect.height) : null,
            playbackTargetAvailability: mediaEvent && mediaEvent.availability ? String(mediaEvent.availability) : null,
            pageHost: location.hostname,
            sourceHost: sourceHost,
            tag: media ? element.tagName.toLowerCase() : "document",
            paused: media ? !!element.paused : null,
            muted: media ? !!element.muted : null,
            readyState: media ? element.readyState : null,
            networkState: media ? element.networkState : null,
            currentTime: media && Number.isFinite(element.currentTime) ? Math.round(element.currentTime * 10) / 10 : null,
            duration: media && Number.isFinite(element.duration) ? Math.round(element.duration * 10) / 10 : null,
            videoWidth: media && element instanceof HTMLVideoElement ? element.videoWidth : null,
            videoHeight: media && element instanceof HTMLVideoElement ? element.videoHeight : null,
            wirelessTarget: media && typeof element.webkitCurrentPlaybackTargetIsWireless === "boolean" ? element.webkitCurrentPlaybackTargetIsWireless : null,
            wirelessVideoPlaybackDisabled: media && element instanceof HTMLVideoElement && typeof element.webkitWirelessVideoPlaybackDisabled === "boolean" ? element.webkitWirelessVideoPlaybackDisabled : null,
            disableRemotePlayback: media && element instanceof HTMLVideoElement ? !!element.disableRemotePlayback : null,
            airplayAttribute: media && element instanceof HTMLVideoElement ? (element.getAttribute("x-webkit-airplay") || element.getAttribute("airplay") || "unset") : null,
            remotePlaybackAttributePresent: media && element instanceof HTMLVideoElement ? element.hasAttribute("disableremoteplayback") : null,
            remotePlaybackAttributeValue: media && element instanceof HTMLVideoElement ? (element.getAttribute("disableremoteplayback") === null ? "absent" : element.getAttribute("disableremoteplayback")) : null,
            pageReadyState: document.readyState,
            controlsList: media && element instanceof HTMLVideoElement && element.controlsList ? Array.from(element.controlsList).join(",") : null,
            currentSrcKind: media && element instanceof HTMLVideoElement ? (() => { const value = element.currentSrc || element.src || ""; if (!value) return "empty"; try { return new URL(value, location.href).protocol.replace(":", ""); } catch (_) { return "unparseable"; } })() : null,
            currentSrcObjectKind: media && element instanceof HTMLVideoElement ? (objectURLKinds.get(source)?.kind || (source.startsWith("blob:") ? "blob_unclassified" : "not_blob")) : null,
            currentSrcFormat: media && element instanceof HTMLVideoElement ? (() => {
              const value = element.currentSrc || element.src || "";
              if (!value) return "empty";
              if (value.startsWith("blob:")) return objectURLKinds.get(value)?.kind || "blob_unclassified";
              let pathname = value;
              try { pathname = new URL(value, location.href).pathname.toLowerCase(); } catch (_) {}
              if (/\.m3u8$/i.test(pathname)) return "hls";
              if (/\.mp4$/i.test(pathname)) return "mp4";
              return "direct_or_other";
            })() : null,
            currentSrcObjectMimeType: media && element instanceof HTMLVideoElement ? (objectURLKinds.get(source)?.mimeType || "") : null,
            srcObjectKind: media && element instanceof HTMLVideoElement ? (() => {
              const object = element.srcObject;
              if (!object) return "none";
              try {
                if (typeof window.ManagedMediaSource === "function" && object instanceof window.ManagedMediaSource) return "managed_media_source";
                if (typeof window.MediaSource === "function" && object instanceof window.MediaSource) return "media_source";
                if (typeof Blob !== "undefined" && object instanceof Blob) return "blob";
                if (typeof MediaStream !== "undefined" && object instanceof MediaStream) return "media_stream";
              } catch (_) {}
              return "other";
            })() : null,
            sourceAlternativeSummary: media && element instanceof HTMLVideoElement ? (() => {
              const counts = { hls: 0, mp4: 0, video: 0, other: 0 };
              const candidates = Array.from(element.querySelectorAll("source"));
              candidates.forEach(candidate => {
                const type = String(candidate.getAttribute("type") || "").split(";")[0].trim().toLowerCase();
                const candidateSrc = candidate.getAttribute("src") || "";
                if (type.includes("mpegurl") || /\.m3u8(?:$|[?#])/i.test(candidateSrc)) counts.hls++;
                else if (type === "video/mp4" || /\.mp4(?:$|[?#])/i.test(candidateSrc)) counts.mp4++;
                else if (type.startsWith("video/")) counts.video++;
                else counts.other++;
              });
              return "total:" + candidates.length + ",hls:" + counts.hls + ",mp4:" + counts.mp4 + ",video:" + counts.video + ",other:" + counts.other;
            })() : null,
            playbackPickerAvailable: media && element instanceof HTMLVideoElement ? typeof element.webkitShowPlaybackTargetPicker === "function" : null,
            hasWirelessTarget: media && typeof element.webkitHasWirelessPlaybackTarget === "boolean" ? element.webkitHasWirelessPlaybackTarget : null,
            errorCode: media && element.error ? element.error.code : null,
            visibility: document.visibilityState,
            presentationMode: media && element instanceof HTMLVideoElement && typeof element.webkitPresentationMode === "string" ? element.webkitPresentationMode : null
          };
          if (extra && typeof extra === "object") {
            const allowedExtraKeys = [
              "attributeName", "oldAttributePresent", "newAttributePresent",
              "changeMethod", "requestedDisabled", "callSiteHost",
              "callSiteLine", "callSiteColumn", "attributeMethodsInstalled",
              "propertySetterInstalled", "initialRemotePlaybackPolicy",
              "htmlInsertionMethod", "htmlContainsVideo", "htmlContainsRemotePolicy",
              "insertionMethod", "nodeName", "policySource", "createdVideoCount",
              "disabledVideoCount", "presentationMode",
              "htmlInsertionMethodsInstalled", "htmlSetterMethodsInstalled",
              "parserMethodsInstalled", "nodeInsertionMethodsInstalled",
              "videoCreationMethodsInstalled",
              "mediaObjectKind", "mediaObjectMimeType", "objectURLProbeInstalled",
              "mediaSourceAvailable", "managedMediaSourceAvailable"
            ];
            allowedExtraKeys.forEach(key => {
              if (!Object.prototype.hasOwnProperty.call(extra, key)) return;
              const value = extra[key];
              if (typeof value === "boolean" || (typeof value === "number" && Number.isFinite(value)) ||
                  (typeof value === "string" && value.length <= 100)) {
                info[key] = value;
              }
            });
          }
          window.webkit.messageHandlers[bridgeName].postMessage(info);
        } catch (_) {}
      };
      // Classify blob URLs without logging the URL, token, bytes, or request data.
      const classifyURLObject = object => {
        try {
          if (typeof window.ManagedMediaSource === "function" && object instanceof window.ManagedMediaSource) return "managed_media_source";
          if (typeof window.MediaSource === "function" && object instanceof window.MediaSource) return "media_source";
          if (typeof Blob !== "undefined" && object instanceof Blob) return "blob";
          if (typeof MediaStream !== "undefined" && object instanceof MediaStream) return "media_stream";
        } catch (_) {}
        return "other";
      };
      const installObjectURLProbe = () => {
        try {
          const descriptor = Object.getOwnPropertyDescriptor(URL, "createObjectURL");
          if (!descriptor || typeof descriptor.value !== "function" || !descriptor.writable) return false;
          if (descriptor.value.__floatWebObjectURLProbe === true) return true;
          const original = descriptor.value;
          const wrapped = function(object) {
            const kind = classifyURLObject(object);
            const mimeType = typeof Blob !== "undefined" && object instanceof Blob
              ? String(object.type || "").slice(0, 100) : "";
            const objectURL = Reflect.apply(original, this, [object]);
            objectURLKinds.set(objectURL, { kind: kind, mimeType: mimeType });
            if (objectURLKinds.size > 128) {
              const oldest = objectURLKinds.keys().next().value;
              objectURLKinds.delete(oldest);
            }
            emit("media.object_url_created", null, null, {
              mediaObjectKind: kind,
              mediaObjectMimeType: mimeType
            });
            return objectURL;
          };
          Object.defineProperty(wrapped, "__floatWebObjectURLProbe", { value: true });
          Object.defineProperty(URL, "createObjectURL", { ...descriptor, value: wrapped });
          emit("media.object_url_probe_ready", null, null, {
            objectURLProbeInstalled: true,
            mediaSourceAvailable: typeof window.MediaSource === "function",
            managedMediaSourceAvailable: typeof window.ManagedMediaSource === "function"
          });
          return true;
        } catch (_) {
          emit("media.object_url_probe_ready", null, null, { objectURLProbeInstalled: false });
          return false;
        }
      };
      installObjectURLProbe();
      const watch = element => {
        if (!(element instanceof HTMLMediaElement) || element.dataset.floatwebAirPlayDiag === "1") return;
        element.dataset.floatwebAirPlayDiag = "1";
        const events = [
          "loadstart", "loadedmetadata", "loadeddata", "canplay", "play", "playing",
          "pause", "waiting", "stalled", "suspend", "ended", "error",
          "webkitplaybacktargetavailabilitychanged",
          "webkitcurrentplaybacktargetiswirelesschanged", "webkitpresentationmodechanged",
          "seeking", "seeked"
        ];
        events.forEach(name => element.addEventListener(name, event => emit(name, element, event), { passive: true }));
        // One sample per 10 s of playback, to measure drift and buffering over a long video.
        let lastSample = 0;
        element.addEventListener("timeupdate", () => {
          const now = performance.now();
          if (element.paused || now - lastSample < 10000) return;
          lastSample = now;
          emit("sample", element);
        }, { passive: true });
        const initialRemotePlaybackPolicy = element instanceof HTMLVideoElement
          ? (element.hasAttribute("disableremoteplayback") ? "disabled_at_first_observation" : "not_disabled_at_first_observation")
          : "not_video";
        emit("observed", element, null, {
          initialRemotePlaybackPolicy: initialRemotePlaybackPolicy
        });
      };
      const scan = root => {
        if (!root) return;
        if (root instanceof HTMLMediaElement) watch(root);
        if (root.querySelectorAll) root.querySelectorAll("video,audio").forEach(watch);
      };
      // Trace the origin of disableremoteplayback writes without changing the
      // effective value or allowing remote playback. Only host + line/column are logged;
      // full script URLs, query strings, stack traces and attribute values are never stored.
      const policyAttributeName = "disableremoteplayback";
      const callSiteSummary = () => {
        try {
          const stack = String(new Error().stack || "").split("\n");
          for (const frame of stack.slice(4)) {
            const match = frame.match(/(?:blob:)?https?:\/\/([^\/\s):]+)[^)\s]*?:(\d+):(\d+)/);
            if (match) {
              return {
                callSiteHost: match[1].slice(0, 100),
                callSiteLine: Number(match[2]),
                callSiteColumn: Number(match[3])
              };
            }
          }
        } catch (_) {}
        return { callSiteHost: "unavailable", callSiteLine: 0, callSiteColumn: 0 };
      };
      const reportPolicyWrite = (video, method) => {
        if (!(video instanceof HTMLVideoElement)) return;
        const site = callSiteSummary();
        emit("video.remote_playback_policy_write", video, null, {
          changeMethod: method,
          requestedDisabled: video.hasAttribute(policyAttributeName),
          callSiteHost: site.callSiteHost,
          callSiteLine: site.callSiteLine,
          callSiteColumn: site.callSiteColumn
        });
      };
      const collectVideos = root => {
        const videos = [];
        if (!root) return videos;
        try {
          if (root instanceof HTMLVideoElement) videos.push(root);
          if (root.querySelectorAll) root.querySelectorAll("video").forEach(video => videos.push(video));
          if (root instanceof HTMLTemplateElement && root.content) {
            root.content.querySelectorAll("video").forEach(video => videos.push(video));
          }
        } catch (_) {}
        return Array.from(new Set(videos));
      };
      const reportedPolicyInsertions = new WeakSet();
      const reportPolicyVideoInsertion = (video, method, siteOverride = null) => {
        if (!(video instanceof HTMLVideoElement) || !video.hasAttribute(policyAttributeName)) return;
        if (reportedPolicyInsertions.has(video)) return;
        reportedPolicyInsertions.add(video);
        watch(video);
        const site = siteOverride || callSiteSummary();
        emit("video.subtree_inserted_with_remote_policy", video, null, {
          insertionMethod: method,
          nodeName: "VIDEO",
          policySource: "present_when_subtree_inserted",
          callSiteHost: site.callSiteHost,
          callSiteLine: site.callSiteLine,
          callSiteColumn: site.callSiteColumn
        });
      };
      const inspectHTMLInput = (method, value) => {
        if (typeof value !== "string") return;
        const hasVideo = /<\s*video\b/i.test(value);
        if (!hasVideo) return;
        const hasRemotePolicy = /\bdisable[\s_-]*remote[\s_-]*playback\b/i.test(value);
        const site = callSiteSummary();
        emit("video.html_insertion_trace", null, null, {
          htmlInsertionMethod: method,
          htmlContainsVideo: true,
          htmlContainsRemotePolicy: hasRemotePolicy,
          policySource: hasRemotePolicy ? "html_string_contains_remote_policy_token" : "html_string_contains_video",
          callSiteHost: site.callSiteHost,
          callSiteLine: site.callSiteLine,
          callSiteColumn: site.callSiteColumn
        });
      };
      const installAttributeWriteTracer = () => {
        let attributeMethodsInstalled = 0;
        let htmlInsertionMethodsInstalled = 0;
        let parserMethodsInstalled = 0;
        let nodeInsertionMethodsInstalled = 0;
        let videoCreationMethodsInstalled = 0;
        let htmlSetterMethodsInstalled = 0;

        const wrapMethod = (prototype, methodName, group, handler) => {
          try {
            if (!prototype) return false;
            const descriptor = Object.getOwnPropertyDescriptor(prototype, methodName);
            if (!descriptor || typeof descriptor.value !== "function" || !descriptor.writable) return false;
            if (descriptor.value.__floatWebPolicyTrace === true) return true;
            const original = descriptor.value;
            const wrapped = function(...args) {
              const result = Reflect.apply(original, this, args);
              try { handler.call(this, args, result); } catch (_) {}
              return result;
            };
            Object.defineProperty(wrapped, "__floatWebPolicyTrace", { value: true });
            Object.defineProperty(prototype, methodName, { ...descriptor, value: wrapped });
            if (group === "html") htmlInsertionMethodsInstalled++;
            else if (group === "parser") parserMethodsInstalled++;
            else if (group === "insertion") nodeInsertionMethodsInstalled++;
            else if (group === "creation") videoCreationMethodsInstalled++;
            return true;
          } catch (_) { return false; }
        };
        const wrapSetter = (prototype, propertyName, group, handler) => {
          try {
            if (!prototype) return false;
            const descriptor = Object.getOwnPropertyDescriptor(prototype, propertyName);
            if (!descriptor || typeof descriptor.set !== "function" || !descriptor.configurable) return false;
            if (descriptor.set.__floatWebPolicyTrace === true) return true;
            const originalSetter = descriptor.set;
            const wrappedSetter = function(value) {
              Reflect.apply(originalSetter, this, [value]);
              try { handler.call(this, value); } catch (_) {}
            };
            Object.defineProperty(wrappedSetter, "__floatWebPolicyTrace", { value: true });
            Object.defineProperty(prototype, propertyName, { ...descriptor, set: wrappedSetter });
            if (group === "html") htmlSetterMethodsInstalled++;
            return true;
          } catch (_) { return false; }
        };

        const wrapAttributeMethod = (prototype, methodName, nameIndex, normalizeName) => {
          const installed = wrapMethod(prototype, methodName, "attribute", function(args) {
            const rawName = args[nameIndex];
            const relevant = typeof rawName === "string" &&
              normalizeName(rawName) === policyAttributeName &&
              this instanceof HTMLVideoElement;
            if (relevant) reportPolicyWrite(this, methodName);
          });
          if (installed) attributeMethodsInstalled++;
        };
        wrapAttributeMethod(Element.prototype, "setAttribute", 0, value => value.toLowerCase());
        wrapAttributeMethod(Element.prototype, "removeAttribute", 0, value => value.toLowerCase());
        wrapAttributeMethod(Element.prototype, "toggleAttribute", 0, value => value.toLowerCase());
        wrapAttributeMethod(Element.prototype, "setAttributeNS", 1, value => value.split(":").pop().toLowerCase());
        wrapAttributeMethod(Element.prototype, "removeAttributeNS", 1, value => value.toLowerCase());

        let propertySetterInstalled = false;
        try {
          let prototype = HTMLMediaElement.prototype;
          while (prototype && !propertySetterInstalled) {
            const descriptor = Object.getOwnPropertyDescriptor(prototype, "disableRemotePlayback");
            if (descriptor && typeof descriptor.set === "function" && descriptor.configurable) {
              const originalSetter = descriptor.set;
              const wrappedSetter = function(value) {
                Reflect.apply(originalSetter, this, [value]);
                if (this instanceof HTMLVideoElement) reportPolicyWrite(this, "disableRemotePlayback.setter");
              };
              Object.defineProperty(wrappedSetter, "__floatWebPolicyTrace", { value: true });
              Object.defineProperty(prototype, "disableRemotePlayback", {
                ...descriptor,
                set: wrappedSetter
              });
              propertySetterInstalled = true;
            }
            prototype = Object.getPrototypeOf(prototype);
          }
        } catch (_) {}

        // Inspect HTML strings without retaining or logging their contents.
        wrapSetter(Element.prototype, "innerHTML", "html", function(value) {
          inspectHTMLInput("Element.innerHTML", value);
        });
        wrapSetter(Element.prototype, "outerHTML", "html", function(value) {
          inspectHTMLInput("Element.outerHTML", value);
        });
        wrapMethod(Element.prototype, "insertAdjacentHTML", "html", function(args) {
          inspectHTMLInput("Element.insertAdjacentHTML", args[1]);
        });

        // Parser APIs can create detached videos before they enter the observed document.
        wrapMethod(DOMParser.prototype, "parseFromString", "parser", function(args) {
          inspectHTMLInput("DOMParser.parseFromString", args[0]);
        });
        wrapMethod(Range.prototype, "createContextualFragment", "parser", function(args) {
          inspectHTMLInput("Range.createContextualFragment", args[0]);
        });
        wrapMethod(Document.prototype, "write", "parser", function(args) {
          inspectHTMLInput("Document.write", args.join(""));
        });
        wrapMethod(Document.prototype, "writeln", "parser", function(args) {
          inspectHTMLInput("Document.writeln", args.join(""));
        });

        // Watch video elements at creation time, before page code sets remote-playback policy.
        const wrapVideoCreation = (methodName, tagIndex) => {
          wrapMethod(Document.prototype, methodName, "creation", function(args, result) {
            const tag = String(args[tagIndex] || "").toLowerCase().split(":").pop();
            if (tag === "video" && result instanceof HTMLVideoElement) {
              watch(result);
              const site = callSiteSummary();
              emit("video.element_created", result, null, {
                changeMethod: methodName,
                policySource: "created_before_page_configuration",
                callSiteHost: site.callSiteHost,
                callSiteLine: site.callSiteLine,
                callSiteColumn: site.callSiteColumn
              });
            }
          });
        };
        wrapVideoCreation("createElement", 0);
        wrapVideoCreation("createElementNS", 1);

        // Catch insertion of already-configured videos, including fragments from detached parsers.
        const wrapNodeInsertion = (methodName, childIndexes) => {
          wrapMethod(Node.prototype, methodName, "insertion", function(args) {
            const candidates = [];
            childIndexes.forEach(index => candidates.push(...collectVideos(args[index])));
            const uniqueCandidates = Array.from(new Set(candidates));
            uniqueCandidates.forEach(video => reportPolicyVideoInsertion(video, "Node." + methodName));
          });
        };
        wrapNodeInsertion("appendChild", [0]);
        wrapNodeInsertion("insertBefore", [0]);
        wrapNodeInsertion("replaceChild", [0]);

        wrapMethod(Node.prototype, "cloneNode", "insertion", function(args, result) {
          if (result instanceof HTMLVideoElement) {
            watch(result);
            if (result.hasAttribute(policyAttributeName)) {
              const site = callSiteSummary();
              emit("video.element_cloned_with_remote_policy", result, null, {
                insertionMethod: "Node.cloneNode",
                nodeName: "VIDEO",
                policySource: "cloned_with_remote_policy",
                callSiteHost: site.callSiteHost,
                callSiteLine: site.callSiteLine,
                callSiteColumn: site.callSiteColumn
              });
            }
          } else {
            collectVideos(result).forEach(video => reportPolicyVideoInsertion(video, "Node.cloneNode"));
          }
        });

        emit("diagnostics.remote_playback_tracing_ready", null, null, {
          attributeMethodsInstalled: attributeMethodsInstalled,
          propertySetterInstalled: propertySetterInstalled,
          htmlInsertionMethodsInstalled: htmlInsertionMethodsInstalled,
          htmlSetterMethodsInstalled: htmlSetterMethodsInstalled,
          parserMethodsInstalled: parserMethodsInstalled,
          nodeInsertionMethodsInstalled: nodeInsertionMethodsInstalled,
          videoCreationMethodsInstalled: videoCreationMethodsInstalled
        });
      };
      installAttributeWriteTracer();

      scan(document);
      const observer = new MutationObserver(records => {
        records.forEach(record => {
          if (record.type === "attributes" && record.target instanceof HTMLVideoElement) {
            const video = record.target;
            const name = record.attributeName || "";
            const newValue = video.getAttribute(name);
            emit("video.attribute_changed", video, null, {
              attributeName: name.toLowerCase(),
              oldAttributePresent: record.oldValue !== null,
              newAttributePresent: video.hasAttribute(name),
              changeMethod: "mutation_observer_unattributed"
            });
          } else if (record.type === "childList") {
            record.addedNodes.forEach(node => {
              scan(node);
              collectVideos(node).forEach(video => reportPolicyVideoInsertion(video, "MutationObserver.childList"));
            });
          }
        });
      });
      observer.observe(document, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeOldValue: true,
        attributeFilter: ["disableremoteplayback", "x-webkit-airplay", "airplay"]
      });
      document.addEventListener("DOMContentLoaded", () => {
        scan(document);
        emit("document.dom_content_loaded", null);
      }, { once: true });
      document.addEventListener("visibilitychange", () => emit("document.visibilitychange", null), { passive: true });
      document.addEventListener("fullscreenchange", () => emit("document.fullscreenchange", null), { passive: true });
    })();
    """#

    private let queue = DispatchQueue(label: "com.huy.floatweb.airplay.diagnostics")
    private let lock = NSLock()
    private var started = false
    private let sessionID = String(UUID().uuidString.prefix(8))
    private var lastWriteError: String?

    private var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FloatWeb-AirPlay-Diagnostics.log")
    }

    func start() {
        lock.lock()
        let shouldStart = !started
        started = true
        lock.unlock()
        guard shouldStart else { return }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(routeDidChange(_:)),
                           name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance())
        center.addObserver(self, selector: #selector(audioInterrupted(_:)),
                           name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
        center.addObserver(self, selector: #selector(mediaServicesChanged(_:)),
                           name: AVAudioSession.mediaServicesWereLostNotification, object: AVAudioSession.sharedInstance())
        center.addObserver(self, selector: #selector(mediaServicesChanged(_:)),
                           name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        center.addObserver(self, selector: #selector(appStateChanged(_:)),
                           name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appStateChanged(_:)),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appStateChanged(_:)),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appStateChanged(_:)),
                           name: UIApplication.willEnterForegroundNotification, object: nil)

        record(event: "diagnostics.started")
        logSessionSnapshot(reason: "app_launch")
    }

    func logSessionSnapshot(reason: String) {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        record(event: "audio.route_snapshot", fields: [
            "reason": reason,
            "category": session.category.rawValue,
            "mode": session.mode.rawValue,
            "routeSharingPolicy": String(describing: session.routeSharingPolicy),
            "outputs": outputs.isEmpty ? "none" : outputs,
            "otherAudioPlaying": String(session.isOtherAudioPlaying),
            "sampleRate": String(session.sampleRate),
            "outputChannels": String(session.outputNumberOfChannels),
            "categoryOptions": String(session.categoryOptions.rawValue)
        ])
    }

    func record(event: String, fields: [String: String] = [:]) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Seconds since boot: a monotonic clock for comparing iPhone events with what the TV shows.
        let monotonic = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        let details = fields.keys.sorted().map { key in
            "\(key)=\(fields[key] ?? "")"
        }.joined(separator: " ")
        let line = "\(formatter.string(from: Date())) mono=\(monotonic) event=\(event) session=\(sessionID) \(details)\n"
        NSLog("[FloatWebAirPlay] %@", line.trimmingCharacters(in: .newlines))

        queue.async { [weak self] in
            guard let self else { return }
            let url = self.logURL
            let fileManager = FileManager.default
            do {
                try fileManager.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                   let size = attributes[.size] as? NSNumber,
                   size.intValue > 2 * 1024 * 1024 {
                    try fileManager.removeItem(at: url)
                    let marker = "\(ISO8601DateFormatter().string(from: Date())) event=diagnostics.log_rotated reason=size_limit session=\(self.sessionID)\n"
                    try Data(marker.utf8).write(to: url, options: .atomic)
                }

                guard let data = line.data(using: .utf8) else { return }
                if fileManager.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: url, options: .atomic)
                }
                self.lastWriteError = nil
            } catch {
                self.lastWriteError = error.localizedDescription
                NSLog("[FloatWebAirPlay] log_write_failed: %@", error.localizedDescription)
            }
        }
    }

    struct LogSnapshot {
        let text: String
        let byteCount: Int
        let modifiedAt: Date?
        let writeError: String?
    }

    /// Waits for every queued append before reading, so the in-app viewer never shows a stale file.
    func readLogSnapshot() -> LogSnapshot {
        queue.sync {
            let url = logURL
            let data = (try? Data(contentsOf: url)) ?? Data()
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modifiedAt = attributes?[.modificationDate] as? Date
            return LogSnapshot(
                text: String(data: data, encoding: .utf8) ?? "",
                byteCount: data.count,
                modifiedAt: modifiedAt,
                writeError: lastWriteError
            )
        }
    }

    /// Returns the same Documents log after all pending writes have completed.
    func logFileURLForSharing() -> URL? {
        queue.sync {
            FileManager.default.fileExists(atPath: logURL.path) ? logURL : nil
        }
    }

    /// Clears the visible log synchronously, then records a fresh marker.
    func clearLog() {
        queue.sync {
            let url = logURL
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                let marker = "\(ISO8601DateFormatter().string(from: Date())) event=diagnostics.log_cleared session=\(sessionID)\n"
                try Data(marker.utf8).write(to: url, options: .atomic)
                lastWriteError = nil
            } catch {
                lastWriteError = error.localizedDescription
                NSLog("[FloatWebAirPlay] log_clear_failed: %@", error.localizedDescription)
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageName, let body = message.body as? [String: Any] else { return }
        let allowedKeys = [
            "event", "pageHost", "sourceHost", "tag", "paused", "muted", "readyState",
            "networkState", "currentTime", "duration", "videoWidth", "videoHeight",
            "wirelessTarget", "wirelessVideoPlaybackDisabled", "disableRemotePlayback", "airplayAttribute",
            "controlsList", "currentSrcKind", "playbackPickerAvailable", "hasWirelessTarget", "playbackTargetAvailability",
            "remotePlaybackAttributePresent", "remotePlaybackAttributeValue", "pageReadyState",
            "attributeName", "oldAttributePresent", "oldAttributeValue", "newAttributePresent", "newAttributeValue",
            "testMode", "testStatus", "trustedGesture", "userActivation", "targetAvailability",
            "mediaID", "isVisible", "inViewport", "boxWidth", "boxHeight",
            "trustedGesture", "userActivation", "targetAvailability",
            "errorCode", "visibility",
            "changeMethod", "requestedDisabled", "callSiteHost", "callSiteLine", "callSiteColumn",
            "attributeMethodsInstalled", "propertySetterInstalled", "initialRemotePlaybackPolicy",
            "htmlInsertionMethod", "htmlContainsVideo", "htmlContainsRemotePolicy",
            "insertionMethod", "nodeName", "policySource", "createdVideoCount",
            "disabledVideoCount", "presentationMode", "htmlInsertionMethodsInstalled",
            "htmlSetterMethodsInstalled", "parserMethodsInstalled", "nodeInsertionMethodsInstalled",
            "videoCreationMethodsInstalled",
            "buffered", "bufferAhead", "seekable", "playbackRate", "totalVideoFrames",
            "droppedVideoFrames", "webkitDecodedFrames", "webkitDroppedFrames",
            "mediaObjectKind", "mediaObjectMimeType", "objectURLProbeInstalled",
            "mediaSourceAvailable", "managedMediaSourceAvailable",
            "currentSrcObjectKind", "currentSrcObjectMimeType", "currentSrcFormat", "srcObjectKind",
            "sourceAlternativeSummary"
        ]
        var fields: [String: String] = [:]
        for key in allowedKeys {
            if let value = body[key], !(value is NSNull) {
                fields[key] = String(String(describing: value).prefix(200))
            }
        }
        record(event: "web.media", fields: fields)
    }

    @objc private func routeDidChange(_ notification: Notification) {
        let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        let reason = raw.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            .map { String(describing: $0) } ?? "unknown"
        record(event: "audio.route_change", fields: ["reason": reason])
        logSessionSnapshot(reason: "route_change")
    }

    @objc private func audioInterrupted(_ notification: Notification) {
        let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let type = raw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            .map { String(describing: $0) } ?? "unknown"
        let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        var phase = "unknown"
        if let raw, let interruptionType = AVAudioSession.InterruptionType(rawValue: raw) {
            phase = interruptionType == .began ? "began" : "ended"
        }
        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
        record(event: "audio.interruption", fields: [
            "type": type,
            "phase": phase,
            "options": String(optionsRaw),
            "shouldResume": String(options.contains(.shouldResume))
        ])
        logSessionSnapshot(reason: "interruption")
    }

    @objc private func mediaServicesChanged(_ notification: Notification) {
        record(event: "audio.media_services", fields: ["notification": notification.name.rawValue])
        logSessionSnapshot(reason: "media_services_changed")
    }

    @objc private func appStateChanged(_ notification: Notification) {
        record(event: "app.lifecycle", fields: ["state": notification.name.rawValue])
        logSessionSnapshot(reason: "app_lifecycle")
    }
}
