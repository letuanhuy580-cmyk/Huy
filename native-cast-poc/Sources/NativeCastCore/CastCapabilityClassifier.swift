import Foundation

public enum ProviderPlaybackPermission {
    case allowed
    case denied
    case unknown
}

public enum PageRemotePlaybackPolicy {
    case allowed
    case denied
    case notApplicable
    case unknown
}

public struct NativeCastSourceProbe {
    /// Used only for parsing in memory. It is never copied into diagnostics.
    public let candidateURL: String?
    public let mimeType: String?
    public let isManagedMediaSource: Bool
    public let providerPermission: ProviderPlaybackPermission
    public let pagePolicy: PageRemotePlaybackPolicy

    public init(
        candidateURL: String?,
        mimeType: String? = nil,
        isManagedMediaSource: Bool = false,
        providerPermission: ProviderPlaybackPermission,
        pagePolicy: PageRemotePlaybackPolicy
    ) {
        self.candidateURL = candidateURL
        self.mimeType = mimeType
        self.isManagedMediaSource = isManagedMediaSource
        self.providerPermission = providerPermission
        self.pagePolicy = pagePolicy
    }
}

public enum CastCapabilityClassifier {
    /// Classifies without creating AVPlayer or opening a network connection.
    /// Callers must check accepted == true before constructing any player.
    public static func classify(_ probe: NativeCastSourceProbe) -> NativeCastSourceClassification {
        let raw = (probe.candidateURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let components = raw.isEmpty ? nil : URLComponents(string: raw)
        let scheme = components?.scheme?.lowercased() ?? ""
        let host = components?.host.flatMap { $0.isEmpty ? nil : $0 }

        if probe.isManagedMediaSource || scheme == "blob" {
            return NativeCastSourceClassification(
                sourceKind: .mseBlobBlocked,
                sourceScheme: scheme.isEmpty ? "blob" : scheme,
                sourceHost: nil,
                accepted: false,
                classificationReason: probe.isManagedMediaSource
                    ? "managed_media_source_not_transferable"
                    : "blob_url_not_direct_media"
            )
        }

        guard let components, let urlScheme = components.scheme?.lowercased() else {
            return rejected(scheme: scheme, host: host, reason: "invalid_or_missing_url")
        }

        // A direct remote media URL must identify a real network host. Reject
        // hostless HTTPS URLs before MIME/type classification can accept them.
        guard let validHost = components.host, !validHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return rejected(scheme: urlScheme, host: nil, reason: "missing_or_invalid_host")
        }

        let pathExtension = URL(fileURLWithPath: components.path).pathExtension.lowercased()
        let mime = (probe.mimeType ?? "")
            .split(separator: ";", maxSplits: 1)
            .first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""

        let kind: NativeCastSourceKind
        if pathExtension == "mp4" || mime == "video/mp4" {
            kind = .mp4Direct
        } else if pathExtension == "m3u8" ||
                    mime == "application/vnd.apple.mpegurl" ||
                    mime == "application/x-mpegurl" ||
                    mime == "audio/mpegurl" {
            kind = .hlsDirect
        } else {
            return rejected(scheme: urlScheme, host: validHost, reason: "unsupported_media_type")
        }

        guard urlScheme == "https" else {
            return NativeCastSourceClassification(
                sourceKind: kind,
                sourceScheme: urlScheme,
                sourceHost: validHost,
                accepted: false,
                classificationReason: "https_required"
            )
        }

        guard probe.providerPermission == .allowed else {
            return NativeCastSourceClassification(
                sourceKind: kind,
                sourceScheme: urlScheme,
                sourceHost: validHost,
                accepted: false,
                classificationReason: probe.providerPermission == .denied
                    ? "provider_denied_external_playback"
                    : "provider_permission_unverified"
            )
        }

        guard probe.pagePolicy == .allowed || probe.pagePolicy == .notApplicable else {
            return NativeCastSourceClassification(
                sourceKind: kind,
                sourceScheme: urlScheme,
                sourceHost: validHost,
                accepted: false,
                classificationReason: probe.pagePolicy == .denied
                    ? "page_policy_denied"
                    : "page_policy_unverified"
            )
        }

        return NativeCastSourceClassification(
            sourceKind: kind,
            sourceScheme: urlScheme,
            sourceHost: validHost,
            accepted: true,
            classificationReason: kind == .mp4Direct ? "https_mp4_direct" : "https_hls_direct"
        )
    }

    private static func rejected(
        scheme: String,
        host: String?,
        reason: String
    ) -> NativeCastSourceClassification {
        NativeCastSourceClassification(
            sourceKind: .unsupportedOrUnknown,
            sourceScheme: scheme,
            sourceHost: host,
            accepted: false,
            classificationReason: reason
        )
    }
}
