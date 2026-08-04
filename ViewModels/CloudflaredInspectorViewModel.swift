//
//  CloudflaredInspectorViewModel.swift
//  SSHSwiftUIDemo
//
//
//  CloudflaredInspectorViewModel.swift
//  SSHSwiftUIDemo
//
//  Cloudflare Tunnel Inspector (v4 - production)
//  - Primary endpoint: cloudflared_inspector.cgi  (JSON object wrapper)
//  - Optional endpoint: tunnel_info.cgi           (temp URL discovery; best-effort)
//
//  Key fixes:
//  - Decode matches the actual JSON returned (tunnels + connections + summary).
//  - No dependence on per-connection tunnel_id (server doesn’t send it).
//  - Connector count uses summary.active_connectors (fallback to connections.count).
//  - Flexible ISO8601 decoder supports microseconds.
//  - Logs real DecodingError context (path + description).
//
//  ARC fixes (2026-01-12):
//  - Removed DeinitHook retain-cycle pattern.
//  - Uses ARCTracker.registerToken(self) + unregister(token:) in deinit.
//
//  iOS 16+
//
/*
import Foundation
import OSLog
import SwiftUI

@MainActor
public final class CloudflaredInspectorViewModel: ObservableObject {

    // MARK: - Published (UI)

    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastRawBody: String = ""
    @Published public private(set) var isLoading: Bool = false

    // High level status
    @Published public private(set) var tunnelOK: Bool = false
    @Published public private(set) var tunnelError: String?

    // Selected/primary tunnel fields
    @Published public private(set) var tunnelID: String?
    @Published public private(set) var tunnelName: String?

    @Published public private(set) var tunnelStableURL: String?
    @Published public private(set) var tunnelCount: Int = 0
    @Published public private(set) var connectorCount: Int = 0

    @Published public private(set) var dynamicTempURL: String?

    // MARK: - Config

    public let baseCGIURL: URL
    public var preferredTunnelName: String?
    public var expectedStableURL: String?
    
    private let device: Device
    private let cgiClient: AuthenticatedCGIClient

    // MARK: - Internals

    private let log = Logger(subsystem: "com.SSHSwiftUIDemo", category: "CloudflaredInspectorVM")
    private var pollTask: Task<Void, Never>?

    // ARC lifecycle tracking (token-based; no retain cycle)
    private var arcToken: ARCTracker.Token?

    // Nonisolated label for deinit logs (no @MainActor reads needed)
    private let debugLabel: String

    // MARK: - Init

    init(
        device: Device,
        baseCGIURL: URL,
        preferredTunnelName: String,
        expectedStableURL: String,
        debugLabel: String
    ) {
        self.device = device
        self.baseCGIURL = baseCGIURL
        self.preferredTunnelName = preferredTunnelName
        self.expectedStableURL = expectedStableURL
        self.debugLabel = debugLabel
        self.cgiClient = AuthenticatedCGIClient(
            device: device
        )
    }

    deinit {
        print("[DEINIT] \(String(describing: Self.self))")
        pollTask?.cancel()
        pollTask = nil

        // Can't touch @MainActor state here; debugLabel is safe.
        print("[CloudflaredInspectorVM] deinit base=\(debugLabel)")

        // Unregister by token (does not capture self).
        if let token = arcToken {
            let base = debugLabel
            Task {
                await ARCTracker.shared.unregister(token: token)
                print("[CloudflaredInspectorVM] ARCTracker.unregister(token) ok base=\(base) token.id=\(token.id)")
            }
        } else {
            print("[CloudflaredInspectorVM] deinit (no arcToken yet) base=\(debugLabel)")
        }
    }

    // MARK: - Polling
    public func startPolling(interval: TimeInterval = 3.0) {
        stopPolling()
        log.debug("[CloudflaredInspectorVM] startPolling interval=\(interval, privacy: .public)s base=\(self.baseCGIURL.absoluteString, privacy: .public)")

        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refreshOnce()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    public func stopPolling() {
        if pollTask != nil { log.debug("[CloudflaredInspectorVM] stopPolling") }
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Refresh

    public func refreshOnce() async {
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }

        lastError = nil
        tunnelError = nil
        lastRawBody = ""

        // 1) cloudflared_inspector.cgi (authoritative)
        do {
            let payload = try await fetchInspector(path: "cloudflared_inspector.cgi", timeout: 12)
            applyInspector(payload)
        } catch {
            let msg = error.localizedDescription
            lastError = msg
            tunnelOK = false
            tunnelError = msg
            log.error("[CloudflaredInspectorVM] inspector fetch/decode failed: \(msg, privacy: .public)")
        }

        // 2) tunnel_info.cgi (optional)
        do {
            let info = try await getJSON(TunnelInfoResponse.self, path: "tunnel_info.cgi", timeout: 10)
            if let u = info.tunnelTempURL?.trimmingCharacters(in: .whitespacesAndNewlines),
               !u.isEmpty {
                dynamicTempURL = u
            }
        } catch {
            // best-effort; ignore
        }

        lastUpdated = Date()
    }

    // MARK: - Apply

    private func applyInspector(_ p: CloudflaredInspectorPayload) {
        tunnelOK = p.ok
        tunnelError = p.ok ? nil : (p.error?.nilIfBlank ?? "Unknown error")

        tunnelCount = p.tunnels.count

        // Choose a tunnel to display.
        // Priority:
        //  1) preferredTunnelName match
        //  2) first "active"
        //  3) first tunnel
        let selected: CloudflaredInspectorPayload.Tunnel? = {
            if let pref = preferredTunnelName?.nilIfBlank {
                if let match = p.tunnels.first(where: { ($0.name ?? "").caseInsensitiveCompare(pref) == .orderedSame }) {
                    return match
                }
            }
            if let active = p.tunnels.first(where: { ($0.status ?? "").lowercased() == "active" }) {
                return active
            }
            return p.tunnels.first
        }()

        tunnelID = selected?.id?.nilIfBlank
        tunnelName = selected?.name?.nilIfBlank

        // IMPORTANT: your server payload does NOT include per-connection tunnel_id,
        // so we cannot attribute connectors per tunnel reliably.
        // Use the summary count (best), fallback to connections.count.
        connectorCount = p.summary?.activeConnectors ?? p.connections.count

        // Stable URL: injected value if available
        if let expectedStableURL, !expectedStableURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tunnelStableURL = expectedStableURL
        } else if tunnelStableURL?.nilIfBlank == nil {
            tunnelStableURL = nil
        }

        log.debug("""
        [CloudflaredInspectorVM] ✅ applyInspector ok=\(self.tunnelOK, privacy: .public)
          selected id=\(self.tunnelID ?? "-", privacy: .public) name=\(self.tunnelName ?? "-", privacy: .public)
          tunnels=\(self.tunnelCount, privacy: .public) connectors=\(self.connectorCount, privacy: .public)
          stable=\(self.tunnelStableURL ?? "-", privacy: .public) temp=\(self.dynamicTempURL ?? "-", privacy: .public)
        """)
    }

    // MARK: - Networking

    private func getJSON<T: Decodable>(_ type: T.Type, path: String, timeout: TimeInterval) async throws -> T {
        let url = baseCGIURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData

        log.debug("[CloudflaredInspectorVM] GET \(path, privacy: .public) \(url.absoluteString, privacy: .public)")
        let (data, resp) = try await URLSession.shared.data(for: req)

        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        log.debug("[CloudflaredInspectorVM] \(path, privacy: .public) HTTP \(http.statusCode, privacy: .public) bytes=\(data.count, privacy: .public)")

        guard (200..<300).contains(http.statusCode) else {
            let errorMessage = String(data: data.prefix(700), encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"
            log.error("[CloudflaredInspectorVM] HTTP error for \(path, privacy: .public): \(http.statusCode, privacy: .public) body=\(errorMessage, privacy: .public)")
            throw URLError(.badServerResponse)
        }

        let body = String(decoding: data, as: UTF8.self)
        lastRawBody = body

        do {
            return try iso8601Decoder().decode(T.self, from: data)
        } catch {
            throw decodeAugment(error, label: path, raw: body, bytes: data.count)
        }
    }

    /// cloudflared_inspector.cgi can (historically) return either:
    ///  - JSON object wrapper (current, preferred)
    ///  - JSON array of tunnels (legacy)
    private func fetchInspector(path: String, timeout: TimeInterval) async throws -> CloudflaredInspectorPayload {
        let url = baseCGIURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData

        log.debug("[CloudflaredInspectorVM] GET \(path, privacy: .public) \(url.absoluteString, privacy: .public)")
        let (data, resp) = try await URLSession.shared.data(for: req)

        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        log.debug("[CloudflaredInspectorVM] \(path, privacy: .public) HTTP \(http.statusCode, privacy: .public) bytes=\(data.count, privacy: .public)")

        guard (200..<300).contains(http.statusCode) else {
            let errorMessage = String(data: data.prefix(700), encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"
            log.error("[CloudflaredInspectorVM] HTTP error for \(path, privacy: .public): \(http.statusCode, privacy: .public) body=\(errorMessage, privacy: .public)")
            throw URLError(.badServerResponse)
        }

        let body = String(decoding: data, as: UTF8.self)
        lastRawBody = body

        let decoder = iso8601Decoder()

        // 1) Preferred: wrapper object
        do {
            return try decoder.decode(CloudflaredInspectorPayload.self, from: data)
        } catch {
            // 2) Fallback: legacy array
            do {
                let tunnels = try decoder.decode([CloudflaredInspectorTunnelRaw].self, from: data)
                return CloudflaredInspectorPayload.fromLegacyArray(tunnels: tunnels)
            } catch {
                throw decodeAugment(error, label: path, raw: body, bytes: data.count)
            }
        }
    }

    // MARK: - Decode diagnostics

    private func decodeAugment(_ error: Error, label: String, raw: String, bytes: Int) -> Error {
        let head = String(raw.prefix(1400))

        if let e = error as? DecodingError {
            let (kind, path, desc) = describeDecodingError(e)
            log.error("[CloudflaredInspectorVM] decode failed (\(label, privacy: .public)) kind=\(kind, privacy: .public) path=\(path, privacy: .public) desc=\(desc, privacy: .public) bytes=\(bytes, privacy: .public)\nRAW_HEAD:\n\(head, privacy: .public)")
            return error
        }

        log.error("[CloudflaredInspectorVM] decode failed (\(label, privacy: .public)) err=\(String(describing: error), privacy: .public) bytes=\(bytes, privacy: .public)\nRAW_HEAD:\n\(head, privacy: .public)")
        return error
    }

    private func describeDecodingError(_ e: DecodingError) -> (kind: String, path: String, desc: String) {
        func path(_ ctx: DecodingError.Context) -> String {
            ctx.codingPath.map(\.stringValue).joined(separator: ".")
        }

        switch e {
        case .typeMismatch(_, let ctx): return ("typeMismatch", path(ctx), ctx.debugDescription)
        case .valueNotFound(_, let ctx): return ("valueNotFound", path(ctx), ctx.debugDescription)
        case .keyNotFound(let k, let ctx): return ("keyNotFound(\(k.stringValue))", path(ctx), ctx.debugDescription)
        case .dataCorrupted(let ctx): return ("dataCorrupted", path(ctx), ctx.debugDescription)
        @unknown default: return ("unknown", "", "\(e)")
        }
    }

    // MARK: - ISO8601 decoder

    private enum ISO8601Cache {
        static let fractional: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            f.timeZone = TimeZone(secondsFromGMT: 0)
            return f
        }()

        static let plain: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            f.timeZone = TimeZone(secondsFromGMT: 0)
            return f
        }()
    }

    private func iso8601Decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()

            if let s = try? c.decode(String.self) {
                if let dt = ISO8601Cache.fractional.date(from: s) { return dt }
                if let dt = ISO8601Cache.plain.date(from: s) { return dt }
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid ISO8601 date string: \(s)")
            }

            if let seconds = try? c.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }

            if let secondsInt = try? c.decode(Int.self) {
                return Date(timeIntervalSince1970: TimeInterval(secondsInt))
            }

            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid date type (expected ISO8601 string or epoch number)")
        }
        return d
    }
}

// MARK: - Models (match cloudflared_inspector.cgi wrapper JSON)

public struct CloudflaredInspectorPayload: Decodable, Sendable {
    public let ok: Bool
    public let timestamp: Date?
    public let error: String?

    public let tunnels: [Tunnel]
    public let connections: [Connection]
    public let summary: Summary?

    public struct Tunnel: Decodable, Sendable, Identifiable {
        public let id: String?
        public let name: String?
        public let createdAt: Date?
        public let status: String?
    }

    public struct Connection: Decodable, Sendable, Identifiable {
        public let id: String
        public let coloName: String?
        public let originIp: String?
        public let openedAt: Date?
    }

    public struct Summary: Decodable, Sendable {
        public let tunnelCount: Int
        public let activeConnectors: Int
        public let colos: [String]
        public let originIps: [String]
    }

    static fileprivate func fromLegacyArray(tunnels: [CloudflaredInspectorTunnelRaw]) -> CloudflaredInspectorPayload {
        var conns: [Connection] = []
        for t in tunnels {
            for c in (t.connections ?? []) {
                let cid = c.id ?? UUID().uuidString
                conns.append(Connection(
                    id: cid,
                    coloName: c.coloName,
                    originIp: c.originIp,
                    openedAt: c.openedAt
                ))
            }
        }

        let activeConnectors = conns.count
        let colos = Array(Set(conns.compactMap { $0.coloName })).sorted()
        let origins = Array(Set(conns.compactMap { $0.originIp })).sorted()

        return CloudflaredInspectorPayload(
            ok: true,
            timestamp: nil,
            error: nil,
            tunnels: tunnels.map {
                Tunnel(id: $0.id, name: $0.name, createdAt: $0.createdAt, status: nil)
            },
            connections: conns,
            summary: Summary(
                tunnelCount: tunnels.count,
                activeConnectors: activeConnectors,
                colos: colos,
                originIps: origins
            )
        )
    }
}

private struct CloudflaredInspectorTunnelRaw: Decodable {
    let id: String?
    let name: String?
    let createdAt: Date?
    let deletedAt: Date?
    let connections: [ConnectionRaw]?

    enum CodingKeys: String, CodingKey {
        case id, name, connections
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
    }

    struct ConnectionRaw: Decodable {
        let coloName: String?
        let id: String?
        let isPendingReconnect: Bool?
        let originIp: String?
        let openedAt: Date?

        enum CodingKeys: String, CodingKey {
            case coloName = "colo_name"
            case id
            case isPendingReconnect = "is_pending_reconnect"
            case originIp = "origin_ip"
            case openedAt = "opened_at"
        }
    }
}

// MARK: - Optional legacy model you referenced elsewhere

public struct CloudflaredInspectorResponse: Decodable, Sendable {
    public let ok: Bool
    public let timestamp: Date
    public let tunnels: [CloudflaredTunnelSummary]
    public let connections: [CloudflaredInspectorPayload.Connection]
    public let summary: CloudflaredInspectorPayload.Summary
}

public struct CloudflaredTunnelSummary: Decodable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let createdAt: Date?
    public let status: String
}

// MARK: - Helpers

private extension Optional where Wrapped == String {
    var nilIfBlank: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

private extension String {
    var nilIfBlank: String? {
        let s = trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
*/
//
//  CloudflaredInspectorViewModel.swift
//  SSHSwiftUIDemo
//
//  Remote HTTPS CGI first; existing SSH device configuration as fallback.
//

import Foundation
import OSLog
import SwiftUI

@MainActor
public final class CloudflaredInspectorViewModel: ObservableObject {
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastRawBody = ""
    @Published public private(set) var isLoading = false

    @Published public private(set) var tunnelOK = false
    @Published public private(set) var tunnelError: String?
    @Published public private(set) var tunnelID: String?
    @Published public private(set) var tunnelName: String?
    @Published public private(set) var tunnelStableURL: String?
    @Published public private(set) var tunnelCount = 0
    @Published public private(set) var connectorCount = 0
    @Published public private(set) var dynamicTempURL: String?
    @Published public private(set) var activeSource = "Not connected"

    public let remoteBaseCGIURL: URL
    public var preferredTunnelName: String?
    public var expectedStableURL: String?

    private let transport: CloudflaredInspectorTransport
    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "CloudflaredInspectorVM"
    )
    private var pollTask: Task<Void, Never>?
    private let debugLabel: String

    init(
        device: Device,
        remoteBaseCGIURL: URL = CloudflaredRemoteEndpoint.baseCGIURL,
        preferredTunnelName: String = "remote.hairpi.org",
        expectedStableURL: String = "https://remote.hairpi.org",
        debugLabel: String
    ) {
        self.remoteBaseCGIURL = remoteBaseCGIURL
        self.preferredTunnelName = preferredTunnelName
        self.expectedStableURL = expectedStableURL
        self.debugLabel = debugLabel
        self.transport = CloudflaredInspectorTransport(
            device: device,
            remoteBaseURL: remoteBaseCGIURL
        )

        print("""
        [CloudflaredInspectorVM][Init]
          label=\(debugLabel)
          remoteBaseCGIURL=\(remoteBaseCGIURL.absoluteString)
          sshHost=\(device.host)
          sshPort=\(device.port)
          sshUsername=\(device.username)
          preferredTunnelName=\(preferredTunnelName)
        """)
    }

    deinit {
        pollTask?.cancel()
        print("[CloudflaredInspectorVM][Deinit] label=\(debugLabel)")
    }

    public func startPolling(interval: TimeInterval = 3) {
        stopPolling()

        pollTask = Task { [weak self] in
            guard let self else { return }

            print(
                "[CloudflaredInspectorVM][Polling] started interval=\(interval)"
            )

            while !Task.isCancelled {
                await self.refreshOnce()

                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(interval * 1_000_000_000)
                    )
                } catch {
                    break
                }
            }

            print("[CloudflaredInspectorVM][Polling] stopped")
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refreshOnce() async {
        guard !isLoading else {
            print(
                "[CloudflaredInspectorVM][Refresh] skipped: already loading"
            )
            return
        }

        isLoading = true
        defer {
            isLoading = false
            lastUpdated = Date()
        }

        lastError = nil
        tunnelError = nil

        do {
            let result = try await transport.fetchInspector()
            lastRawBody = result.rawBody
            activeSource = result.source.displayName
            apply(result.payload)

            print("""
            [CloudflaredInspectorVM][Refresh] success
              source=\(activeSource)
              ok=\(tunnelOK)
              tunnelCount=\(tunnelCount)
              connectorCount=\(connectorCount)
              tunnelName=\(tunnelName ?? "<none>")
            """)
        } catch {
            let message = error.localizedDescription
            lastError = message
            tunnelError = message
            tunnelOK = false
            activeSource = "Remote CGI and SSH failed"

            log.error(
                "[CloudflaredInspectorVM] refresh failed: \(message, privacy: .public)"
            )
        }

        do {
            let (info, raw, source) = try await transport.fetchTunnelInfo()
            if lastRawBody.isEmpty {
                lastRawBody = raw
            }

            let value = info.tunnelTempURL?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            dynamicTempURL = value?.isEmpty == false ? value : nil

            print(
                "[CloudflaredInspectorVM][TunnelInfo] source=\(source.displayName) tempURL=\(dynamicTempURL ?? "<none>")"
            )
        } catch {
            // tunnel_info.cgi is optional. The inspector payload remains valid.
            print(
                "[CloudflaredInspectorVM][TunnelInfo] optional request failed: \(error.localizedDescription)"
            )
        }
    }

    private func apply(_ payload: CloudflaredInspectorPayload) {
        tunnelOK = payload.ok
        tunnelError = payload.ok
            ? nil
            : payload.detail?.nilIfBlank
                ?? payload.error?.nilIfBlank
                ?? "Unknown cloudflared inspector error"

        tunnelCount = payload.summary?.tunnelCount
            ?? payload.tunnels.count

        connectorCount = payload.summary?.activeConnectors
            ?? payload.connections.count

        let selectedTunnel: CloudflaredInspectorPayload.Tunnel? = {
            if let preferred = preferredTunnelName?.nilIfBlank,
               let match = payload.tunnels.first(where: {
                   ($0.name ?? "").caseInsensitiveCompare(preferred)
                       == .orderedSame
               }) {
                return match
            }

            if let active = payload.tunnels.first(where: {
                ($0.status ?? "").caseInsensitiveCompare("active")
                    == .orderedSame
            }) {
                return active
            }

            return payload.tunnels.first
        }()

        tunnelID = selectedTunnel?.id?.nilIfBlank
        tunnelName = selectedTunnel?.name?.nilIfBlank

        tunnelStableURL = payload.stableURL?.nilIfBlank
            ?? expectedStableURL?.nilIfBlank

        dynamicTempURL = payload.tempURL?.nilIfBlank
            ?? dynamicTempURL
    }
}

private extension Optional where Wrapped == String {
    var nilIfBlank: String? {
        guard let value = self?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

