//
//  CameraDiagnosticsViewModel.swift
//  SSHSwiftUIDemo
//
//  Updated: 2025-12-24 — align with new /cgi-bin/hls_status.cgi schema
//

import Foundation
import SwiftUI
import OSLog

@MainActor
final class CameraDiagnosticsViewModel: ObservableObject {
    private let log = Logger(subsystem: "SSHSwiftUIDemo", category: "CameraDiagnosticsVM")

    // MARK: Inputs
    let host: String
    let config: CameraDiagnosticsConfig

    // ✅ Your actual CGI
    private let endpointPath = "/cgi-bin/hls_status.cgi"

    // MARK: UI State
    @Published private(set) var lastUpdated: Date? = nil
    @Published private(set) var lastError: String? = nil

    @Published private(set) var summaryTitle: String = "HLS Diagnostics"
    @Published private(set) var summarySubtitle: String = "No data yet"
    @Published private(set) var detailText: String = ""

    // Health flags (UI can use these directly)
    @Published private(set) var mismatch: Bool = true
    @Published private(set) var stalePlaylist: Bool = false
    @Published private(set) var staleSegment: Bool = false

    @Published private(set) var health: CameraHealth = .broken
    @Published private(set) var healthReason: String = "No data yet"

    var isHealthy: Bool { lastError == nil && health == .live }

    private var pollTask: Task<Void, Never>?

    // MARK: Init
    init(host: String, config: CameraDiagnosticsConfig = .default) {
        self.host = host
        self.config = config
        log.debug("[CameraDiagnosticsVM] init host=\(host, privacy: .public) cfg(pl=\(config.stalePlaylistSeconds), seg=\(config.staleSegmentSeconds))")
    }
    
    deinit {
        print("[DEINIT] \(String(describing: Self.self))")
    }

    // MARK: Control
    func start() async {
        print("[CameraDiagnosticsVM] start() called — file=\(#fileID) line=\(#line)")

        stop()
        pollTask = Task { [weak self] in
            guard let self else { return }
            await self.pollLoop()
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: Poll loop
    private func pollLoop() async {
        log.info("[CameraDiagnosticsVM] ▶️ pollLoop start endpoint=\(self.endpointPath, privacy: .public)")
        while !Task.isCancelled {
            do {
                try await refreshOnce()
            } catch {
                log.error("[CameraDiagnosticsVM] refreshOnce error: \(String(describing: error), privacy: .public)")
            }
            try? await Task.sleep(nanoseconds: 900_000_000) // ~0.9s
        }
        log.info("[CameraDiagnosticsVM] ⏹️ pollLoop end")
    }

    // MARK: Fetch & Decode
    private func refreshOnce() async throws {
        guard let url = URL(string: "http://\(host)\(endpointPath)") else {
            lastError = "Bad URL"
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 2.5)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, resp) = try await URLSession.shared.data(for: req)

        guard let http = resp as? HTTPURLResponse else {
            lastError = "Non-HTTP response"
            return
        }
        guard (200..<300).contains(http.statusCode) else {
            lastError = "HTTP \(http.statusCode)"
            return
        }

        //let decoded: HLSStatusResponse
        var decoded = try JSONDecoder().decode(HLSStatusResponse.self, from: data)

        do {
            decoded = try JSONDecoder().decode(HLSStatusResponse.self, from: data)
        } catch {
            lastError = "Decode failed"
            detailText = (String(data: data, encoding: .utf8) ?? "")
            log.error("[CameraDiagnosticsVM] ❌ decode failed bytes=\(data.count, privacy: .public) err=\(String(describing: error), privacy: .public)")
            return
        }

        // MARK: Derived truth
        lastUpdated = Date()
        lastError = nil

        // Our CGI already computes mismatch + stale booleans, but we also allow local tuning via config.
        mismatch = decoded.mismatch

        // Use CGI booleans if present; additionally apply local thresholds as a safety net.
        stalePlaylist = decoded.stale.playlist || ((decoded.hls.playlist_age_s ?? 0) > config.stalePlaylistSeconds && decoded.hls.playlist_age_s != nil)
        staleSegment  = decoded.stale.segment  || ((decoded.hls.newest_segment_age_s ?? 0) > config.staleSegmentSeconds && decoded.hls.newest_segment_age_s != nil)

        // Health
        deriveHealth(ffmpegAlive: decoded.processes.ffmpeg.alive,
                     cameraAlive: decoded.processes.camera_video.alive,
                     stalePlaylist: stalePlaylist,
                     staleSegment: staleSegment,
                     mismatch: mismatch)

        // MARK: Summary
        let ff = decoded.processes.ffmpeg
        let cam = decoded.processes.camera_video

        let ffPidText = ff.pid.isEmpty ? "pid ?" : "pid \(ff.pid)"
        summaryTitle = "FFmpeg • \(ffPidText)"

        let aliveText = ff.alive ? "alive" : "dead"
        let camText = cam.alive ? "cam ok" : "cam dead"

        let pl = decoded.hls.playlist_age_s.map { "pl \($0)s" } ?? "pl ?"
        let seg = decoded.hls.newest_segment_age_s.map { "seg \($0)s" } ?? "seg ?"
        let type = decoded.hls.segment_type.isEmpty ? "?" : decoded.hls.segment_type

        var bits = [aliveText, camText, pl, seg, type]
        if mismatch { bits.append("mismatch") }
        if !decoded.warnings.isEmpty { bits.append("⚠️ \(decoded.warnings.count)") }
        summarySubtitle = bits.joined(separator: " • ")

        // MARK: Detail
        let warningsBlock: String = decoded.warnings.isEmpty
        ? ""
        : "WARNINGS:\n" + decoded.warnings.map { "• \($0)" }.joined(separator: "\n") + "\n\n"

        let requested = decoded.requested
        let requestedBlock =
        """
        REQUESTED:
        • prores=\(requested.prores ?? "null")
        • dyn=\(requested.dyn ?? "null")
        • res=\(requested.res ?? "null")
        • \(requested.width.map(String.init) ?? "null")x\(requested.height.map(String.init) ?? "null")
        • fps=\(requested.fps.map(String.init) ?? "null") intra=\(requested.intra.map(String.init) ?? "null")

        """

        let meta =
        """
        TIMESTAMP: \(decoded.timestamp)

        HEALTH:
        • health=\(health.label)
        • reason=\(healthReason)
        • mismatch=\(mismatch)
        • stale.playlist=\(stalePlaylist)
        • stale.segment=\(staleSegment)

        HLS:
        • playlist_age_s=\(decoded.hls.playlist_age_s.map(String.init) ?? "null")
        • newest_segment=\(decoded.hls.newest_segment)
        • newest_segment_age_s=\(decoded.hls.newest_segment_age_s.map(String.init) ?? "null")
        • segment_type=\(decoded.hls.segment_type)

        PROCS:
        • camera pid=\(cam.pid) alive=\(cam.alive)
        • ffmpeg pid=\(ff.pid) alive=\(ff.alive)

        """

        let tail = decoded.ffmpeg_log_tail
            .replacingOccurrences(of: "\\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        detailText = warningsBlock
        + requestedBlock
        + meta
        + "FFMPEG_LOG_TAIL:\n"
        + (tail.isEmpty ? "(empty)" : tail)
    }

    private func deriveHealth(
        ffmpegAlive: Bool,
        cameraAlive: Bool,
        stalePlaylist: Bool,
        staleSegment: Bool,
        mismatch: Bool
    ) {
        if !ffmpegAlive || !cameraAlive {
            health = .broken
            healthReason = (!cameraAlive && !ffmpegAlive)
                ? "Camera + FFmpeg down"
                : (!cameraAlive ? "Camera process down" : "FFmpeg process down")
            return
        }

        if stalePlaylist || staleSegment {
            health = .stale
            healthReason = stalePlaylist ? "Playlist not updating" : "Segments not updating"
            return
        }

        if mismatch {
            // mismatch already includes stale/dead, but if it’s still true here,
            // it’s usually a “soft mismatch” (e.g. drift / internal flagging).
            health = .stale
            healthReason = "Mismatch flagged by server"
            return
        }

        health = .live
        healthReason = "Stream healthy"
    }
}

// MARK: - Codable schema for /cgi-bin/hls_status.cgi (new)

private struct HLSStatusResponse: Decodable {
    let status: String
    let timestamp: String
    let requested: Requested
    let processes: Processes
    let hls: HLS
    let stale: Stale
    let mismatch: Bool
    let ffmpeg_log_tail: String
    let warnings: [String]

    struct Requested: Decodable {
        let prores: String?
        let dyn: String?
        let res: String?
        let width: Int?
        let height: Int?
        let fps: Int?
        let intra: Int?
    }

    struct Processes: Decodable {
        let camera_video: Proc
        let ffmpeg: Proc
    }

    struct Proc: Decodable {
        let pid: String
        let pgid: String
        let alive: Bool
    }

    struct HLS: Decodable {
        let segment_type: String
        let playlist_age_s: Int?
        let newest_segment: String
        let newest_segment_age_s: Int?
    }

    struct Stale: Decodable {
        let playlist: Bool
        let segment: Bool
    }
    
    private var lastBadPayload: String?

    
    //private var lastBadPayload: String?

    private mutating func decodeHLSStatusPayload(_ data: Data) -> (title: String, subtitle: String, detail: String, healthy: Bool) {
        // Always keep the raw body for logging + UI.
        let body: String = String(data: data, encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"

        // Parse as JSON dictionary (robust against schema drift)
        do {
            let objAny: Any = try JSONSerialization.jsonObject(with: data, options: [])
            guard let obj = objAny as? [String: Any] else {
                return ("HLS: Unknown", "non-dict JSON", body, false)
            }

            // Pretty JSON for the detail panel (avoid inference ambiguity)
            var pretty = body
            if JSONSerialization.isValidJSONObject(obj) {
                let prettyData: Data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
                if let prettyStr = String(data: prettyData, encoding: .utf8) {
                    pretty = prettyStr
                }
            }

            // Heuristic health + summary
            let ok: Bool =
                (obj["ok"] as? Bool) ??
                (obj["running"] as? Bool) ??
                (obj["healthy"] as? Bool) ??
                (obj["alive"] as? Bool) ??
                false

            let title: String =
                (obj["title"] as? String) ??
                (obj["state"] as? String) ??
                (obj["status"] as? String) ??
                (ok ? "HLS: Running" : "HLS: Not Ready")

            let subtitle: String =
                (obj["subtitle"] as? String) ??
                (obj["reason"] as? String) ??
                (obj["message"] as? String) ??
                "schema: \(obj.keys.sorted().joined(separator: ", "))"

            return (title, subtitle, pretty, ok)

        } catch {
            // Log raw payload ONCE per unique body
            if lastBadPayload != body {
                lastBadPayload = body
                print("[CameraDiagnosticsVM] ❌ JSON parse failed bytes=\(data.count) err=\(error)")
                print("[CameraDiagnosticsVM] ❌ payload=\(body)")
            }
            return ("HLS: Unknown", "JSON parse failed", body, false)
        }
    }

}

// MARK: - Config + Health

struct CameraDiagnosticsConfig: Equatable {
    let stalePlaylistSeconds: Int
    let staleSegmentSeconds: Int

    static let `default` = CameraDiagnosticsConfig(
        stalePlaylistSeconds: 6,
        staleSegmentSeconds: 6
    )
}

enum CameraHealth: Equatable {
    case live
    case stale
    case broken

    var label: String {
        switch self {
        case .live: return "LIVE"
        case .stale: return "STALE"
        case .broken: return "BROKEN"
        }
    }

    var color: Color {
        switch self {
        case .live: return .green
        case .stale: return .orange
        case .broken: return .red
        }
    }

    var allowsCapture: Bool { self == .live }
}
