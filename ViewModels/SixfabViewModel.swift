//
//  SixfabViewModel 2.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  SixfabViewModel.swift
//  SSHSwiftUIDemo
//
//  ViewModel for Sixfab EC-25 LTE screen.
//
//  Poll strategy:
//   - /cgi-bin/lte_status.cgi         LTE session state
//   - /cgi-bin/traffic_snapshot.cgi   default/LTE traffic + embedded route state
//   - /cgi-bin/tunnel_snapshot.cgi    authoritative cloudflared tunnel state
//   - control/test CGI endpoints remain unchanged
//
//  Traffic, LTE, and tunnel requests fail independently so one broken CGI cannot
//  blank unrelated sections of the screen.
//
//  Important:
//   - tunnel_snapshot.cgi is authenticated with X-Pi-Secret.
//   - Both manual refreshes and automatic polling use AuthenticatedCGIClient.
//   - The same TunnelSnapshot model/application path is used everywhere.
//   - iOS 16+
//

import Foundation
import SwiftUI

@MainActor
public final class SixfabViewModel: ObservableObject {

    // MARK: - Dependencies

    private let device: Device
    public let baseCGIURL: URL
    private let cgiClient: AuthenticatedCGIClient

    // MARK: - Types

    public struct URLCheckResult: Sendable {
        public let reachable: Bool
        public let status: String
        public let ms: Double?
        public let timestamp: Date
    }

    public enum ConnectionState: String, Sendable {
        case idle
        case active
        case inactive
        case connecting
        case disconnecting
        case error

        public var isActive: Bool {
            self == .active
        }

        public var summary: String {
            switch self {
            case .idle:
                return "idle"
            case .active:
                return "connected"
            case .inactive:
                return "disconnected"
            case .connecting:
                return "connecting"
            case .disconnecting:
                return "disconnecting"
            case .error:
                return "error"
            }
        }
    }

    // MARK: - Published UI state

    @Published public var lastUpdated: Date?
    @Published public var lastError: String?

    // LTE session status
    @Published public var connectionState: ConnectionState = .idle
    @Published public var isBusy = false

    @Published public var isConnecting = false
    @Published public var isDisconnecting = false
    @Published public var isTesting = false
    @Published public var isStartingTunnel = false

    @Published public var iface = "wwan0"
    @Published public var operstate = "unknown"
    @Published public var apn = "unknown"

    @Published public var sessionActive = false
    @Published public var ipv4Address: String?
    @Published public var ipv4Prefix: String?
    @Published public var ipv4Gateway: String?
    @Published public var lastKnownLTEIP: String?

    // Connectivity test
    @Published public var lastTestTarget: String?
    @Published public var lastTestSucceeded: Bool?
    @Published public var lastTestLatencyMs: Double?
    @Published public var lastTestTimestamp: Date?

    // Endpoint reachability cards
    @Published public var lanURLStatus: URLCheckResult?
    @Published public var lteURLStatus: URLCheckResult?
    @Published public var tunnelURLStatus: URLCheckResult?

    // Tunnel health
    @Published public var tunnelOK = false
    @Published public var tunnelError: String?
    @Published public var tunnelName: String?
    @Published public var tunnelCount = 0
    @Published public var tunnelConnectorCount = 0
    @Published public var tunnelStableURL: String?
    @Published public var dynamicTunnelURL: String?

    // Route sanity
    @Published public var defaultRouteLine: String?
    @Published public var defaultRouteDev: String?
    @Published public var defaultRouteVia: String?
    @Published public var routeClass = "unknown"
    @Published public var defaultRouteStatsIface: String?

    @Published public var eth0Exists = false
    @Published public var eth0Operstate = "missing"
    @Published public var eth0Up = false
    @Published public var eth0IP: String?

    @Published public var wlan0Exists = false
    @Published public var wlan0Operstate = "missing"
    @Published public var wlan0Up = false
    @Published public var wlan0IP: String?

    @Published public var wwanExists = false
    @Published public var wwanOperstate = "missing"
    @Published public var wwanUp = false
    @Published public var wwanIP: String?
    @Published public var wwanGateway: String?
    @Published public var wwanNatIP: String?
    @Published public var wwanIsDefault = false

    @Published public var tunnelEnabled = false
    @Published public var tunnelRunning = false
    @Published public var tunnelEdgeConnections = 0
    @Published public var tunnelHostnames: [String] = []
    @Published public var tunnelRouteError: String?

    // Default-route traffic
    @Published public var rxBytesPerSec: Double = 0
    @Published public var txBytesPerSec: Double = 0
    @Published public var totalRxBytes: UInt64 = 0
    @Published public var totalTxBytes: UInt64 = 0

    // LTE-only traffic
    @Published public var lteRxBytesPerSec: Double = 0
    @Published public var lteTxBytesPerSec: Double = 0
    @Published public var lteTotalRxBytes: UInt64 = 0
    @Published public var lteTotalTxBytes: UInt64 = 0

    // Rich tunnel details
    @Published public var tunnelConnectors: [TunnelConnectorUI] = []
    @Published public var tunnelRoutes: [TunnelRouteUI] = []

    // MARK: - Lifecycle tracking

    private var arcToken: ARCTracker.Token?

    // MARK: - Internals

    private var pollTask: Task<Void, Never>?
    private var pollTick = 0
    private var refreshInFlight = false

    // MARK: - Initialization

    init(
        device: Device,
        baseCGIURL: URL
    ) {
        self.device = device
        self.baseCGIURL = baseCGIURL
        self.cgiClient = AuthenticatedCGIClient(device: device)

        print("""
        [SixfabVM][Init]
          deviceID=\(device.id.uuidString)
          deviceName=\(device.name)
          host=\(device.host)
          baseCGIURL=\(baseCGIURL.absoluteString)
        """)
    }

    deinit {
        print("[DEINIT] \(String(describing: Self.self))")
        print("[SixfabViewModel] deinit -> cancel polling")

        pollTask?.cancel()
        pollTask = nil

        if let token = arcToken {
            Task {
                await ARCTracker.shared.unregister(token: token)
                print("[SixfabViewModel] ARCTracker.unregister(token) ok token.id=\(token.id)")
            }
        } else {
            print("[SixfabViewModel] deinit: no ARC token registered")
        }
    }

    // MARK: - Polling

    public func startPolling(interval: TimeInterval = 2.0) {
        stopPolling()

        print("""
        [SixfabViewModel][Polling][START]
          interval=\(interval)
          base=\(baseCGIURL.absoluteString)
        """)

        pollTask = Task { [weak self] in
            guard let self else {
                return
            }

            while !Task.isCancelled {
                await self.refreshOnce()

                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    break
                }
            }

            print("[SixfabViewModel][Polling][EXIT]")
        }
    }

    public func stopPolling() {
        if pollTask != nil {
            print("[SixfabViewModel][Polling][STOP]")
        }

        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Manual refresh

    public func refreshRoutes() async {
        print("[SixfabViewModel][Routes][START]")

        do {
            let snapshot = try await getJSON(
                TrafficSnapshotResponse.self,
                path: "traffic_snapshot.cgi",
                timeout: 10
            )

            applyTrafficSnapshot(snapshot)
            lastUpdated = Date()

            print("[SixfabViewModel][Routes][SUCCESS]")
        } catch {
            lastError = error.localizedDescription

            print("""
            [SixfabViewModel][Routes][ERROR]
              error=\(String(reflecting: error))
            """)
        }
    }

    /// Authoritative tunnel refresh.
    ///
    /// This must remain authenticated. The automatic poll uses the same path.
    public func refreshTunnelHealth() async {
        let path = "tunnel_snapshot.cgi"
        let url = baseCGIURL.appendingPathComponent(
            path,
            isDirectory: false
        )

        print("""
        [SixfabViewModel][Tunnel][Manual][START]
          url=\(url.absoluteString)
          authenticated=true
        """)

        do {
            let snapshot = try await getJSON(
                TunnelSnapshot.self,
                path: path,
                timeout: 12,
                authenticated: true
            )

            applyTunnelSnapshot(
                snapshot,
                source: "manual"
            )

            lastUpdated = Date()

            print("""
            [SixfabViewModel][Tunnel][Manual][SUCCESS]
              ok=\(tunnelOK)
              tunnelName=\(tunnelName ?? "<nil>")
              tunnelCount=\(tunnelCount)
              connectorCount=\(tunnelConnectorCount)
              edgeCount=\(tunnelEdgeConnections)
              stableURL=\(tunnelStableURL ?? "<nil>")
              tempURL=\(dynamicTunnelURL ?? "<nil>")
            """)
        } catch {
            applyTunnelFetchFailure(
                error,
                source: "manual"
            )

            lastError = "tunnel_snapshot: \(error.localizedDescription)"

            print("""
            [SixfabViewModel][Tunnel][Manual][ERROR]
              url=\(url.absoluteString)
              error=\(String(reflecting: error))
            """)
        }
    }

    public func startTunnel() async {
        print("[SixfabViewModel][Tunnel][Start][START]")

        guard !isStartingTunnel else {
            print("[SixfabViewModel][Tunnel][Start] skipped: already running")
            return
        }

        isStartingTunnel = true
        defer {
            isStartingTunnel = false
        }

        do {
            let response = try await getJSON(
                SimpleOKResponse.self,
                path: "tunnel_start.cgi",
                timeout: 20
            )

            if response.ok == true {
                print("[SixfabViewModel][Tunnel][Start][SUCCESS]")
                lastError = nil
            } else {
                let message = response.error ?? "tunnel_start.cgi returned ok=false"
                lastError = message
                print("[SixfabViewModel][Tunnel][Start][FAILED] \(message)")
            }

            await refreshTunnelHealth()
        } catch {
            lastError = error.localizedDescription

            print("""
            [SixfabViewModel][Tunnel][Start][ERROR]
              error=\(String(reflecting: error))
            """)
        }
    }

    // MARK: - One-shot refresh

    public func refreshOnce() async {
        guard !refreshInFlight else {
            print("[SixfabViewModel][Refresh] skipped: request already in flight")
            return
        }

        refreshInFlight = true
        isBusy = true

        defer {
            isBusy = false
            refreshInFlight = false
        }

        pollTick &+= 1
        let tick = pollTick

        print("[SixfabViewModel][Refresh][START] tick=\(tick)")

        async let lteResult: Result<LTEStatusResponse, Error> = fetchResult(
            LTEStatusResponse.self,
            path: "lte_status.cgi",
            timeout: 10
        )

        async let trafficResult: Result<TrafficSnapshotResponse, Error> = fetchResult(
            TrafficSnapshotResponse.self,
            path: "traffic_snapshot.cgi",
            timeout: 10
        )

        // Critical fix: the periodic tunnel request must carry X-Pi-Secret.
        async let tunnelResult: Result<TunnelSnapshot, Error> = fetchResult(
            TunnelSnapshot.self,
            path: "tunnel_snapshot.cgi",
            timeout: 12,
            authenticated: true
        )

        let (lte, traffic, tunnel) = await (
            lteResult,
            trafficResult,
            tunnelResult
        )

        var errors: [String] = []

        switch lte {
        case .success(let response):
            applyLTEStatus(response)

        case .failure(let error):
            errors.append("lte_status: \(error.localizedDescription)")

            print("""
            [SixfabViewModel][Refresh][LTE][ERROR]
              tick=\(tick)
              error=\(String(reflecting: error))
            """)
        }

        switch traffic {
        case .success(let response):
            applyTrafficSnapshot(response)

        case .failure(let error):
            errors.append("traffic_snapshot: \(error.localizedDescription)")

            print("""
            [SixfabViewModel][Refresh][Traffic][ERROR]
              tick=\(tick)
              error=\(String(reflecting: error))
            """)
        }

        switch tunnel {
        case .success(let response):
            applyTunnelSnapshot(
                response,
                source: "poll"
            )

        case .failure(let error):
            applyTunnelFetchFailure(
                error,
                source: "poll"
            )

            errors.append(
                "tunnel_snapshot: \(error.localizedDescription)"
            )
        }

        lastError = errors.isEmpty
            ? nil
            : errors.joined(separator: " | ")

        lastUpdated = Date()

        print("""
        [SixfabViewModel][Refresh][END]
          tick=\(tick)
          errors=\(errors.count)
        """)
    }

    // MARK: - LTE session controls

    public func connect() async {
        print("[SixfabViewModel][LTE][Connect][START]")

        guard !isConnecting else {
            print("[SixfabViewModel][LTE][Connect] skipped: already connecting")
            return
        }

        isConnecting = true
        connectionState = .connecting

        defer {
            isConnecting = false
        }

        do {
            let response = try await getJSON(
                SimpleOKResponse.self,
                path: "lte_connect.cgi",
                timeout: 30
            )

            if response.ok == true {
                print("[SixfabViewModel][LTE][Connect][SUCCESS]")
            } else {
                let message = response.error ?? "lte_connect.cgi returned ok=false"
                lastError = message
                print("[SixfabViewModel][LTE][Connect][FAILED] \(message)")
            }

            await refreshOnce()
        } catch {
            lastError = error.localizedDescription
            connectionState = .error

            print("""
            [SixfabViewModel][LTE][Connect][ERROR]
              error=\(String(reflecting: error))
            """)
        }
    }

    public func disconnect() async {
        print("[SixfabViewModel][LTE][Disconnect][START]")

        guard !isDisconnecting else {
            print("[SixfabViewModel][LTE][Disconnect] skipped: already disconnecting")
            return
        }

        isDisconnecting = true
        connectionState = .disconnecting

        defer {
            isDisconnecting = false
        }

        do {
            let response = try await getJSON(
                SimpleOKResponse.self,
                path: "lte_disconnect.cgi",
                timeout: 30
            )

            if response.ok == true {
                print("[SixfabViewModel][LTE][Disconnect][SUCCESS]")
            } else {
                let message = response.error ?? "lte_disconnect.cgi returned ok=false"
                lastError = message
                print("[SixfabViewModel][LTE][Disconnect][FAILED] \(message)")
            }

            await refreshOnce()
        } catch {
            lastError = error.localizedDescription
            connectionState = .error

            print("""
            [SixfabViewModel][LTE][Disconnect][ERROR]
              error=\(String(reflecting: error))
            """)
        }
    }

    // MARK: - LTE connectivity test

    public func testConnectivity(
        target: String = "https://api.ipify.org"
    ) async {
        print("[SixfabViewModel][LTE][Test][START] target=\(target)")

        guard sessionActive else {
            print("[SixfabViewModel][LTE][Test] skipped: session inactive")
            return
        }

        guard !isTesting else {
            print("[SixfabViewModel][LTE][Test] skipped: already testing")
            return
        }

        isTesting = true

        defer {
            isTesting = false
        }

        do {
            var components = URLComponents(
                url: baseCGIURL.appendingPathComponent(
                    "lte_test.cgi",
                    isDirectory: false
                ),
                resolvingAgainstBaseURL: false
            )

            components?.queryItems = [
                URLQueryItem(
                    name: "target",
                    value: target
                )
            ]

            guard let url = components?.url else {
                throw URLError(.badURL)
            }

            var request = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                timeoutInterval: 20
            )

            request.httpMethod = "GET"
            request.setValue(
                "application/json",
                forHTTPHeaderField: "Accept"
            )

            let startedAt = ProcessInfo.processInfo.systemUptime
            let (data, response) = try await URLSession.shared.data(
                for: request
            )

            let elapsedMilliseconds =
                (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000

            guard let httpResponse = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            print("""
            [SixfabViewModel][LTE][Test][RESPONSE]
              url=\(url.absoluteString)
              status=\(httpResponse.statusCode)
              bytes=\(data.count)
              elapsedMs=\(String(format: "%.1f", elapsedMilliseconds))
            """)

            guard (200 ..< 300).contains(httpResponse.statusCode) else {
                throw SixfabNetworkingError.httpFailure(
                    path: "lte_test.cgi",
                    url: url,
                    statusCode: httpResponse.statusCode,
                    responseBody: String(
                        decoding: data.prefix(1_024),
                        as: UTF8.self
                    )
                )
            }

            guard !data.isEmpty else {
                throw SixfabNetworkingError.emptyResponse(
                    path: "lte_test.cgi",
                    url: url
                )
            }

            let decoded = try iso8601Decoder().decode(
                LTETestResponse.self,
                from: data
            )

            lastTestTarget = decoded.target ?? target
            lastTestSucceeded = decoded.ok ?? false
            lastTestLatencyMs =
                decoded.latencyMs ?? elapsedMilliseconds
            lastTestTimestamp = Date()

            print("""
            [SixfabViewModel][LTE][Test][SUCCESS]
              target=\(lastTestTarget ?? target)
              ok=\(lastTestSucceeded ?? false)
              latencyMs=\(lastTestLatencyMs ?? -1)
            """)
        } catch {
            lastTestTarget = target
            lastTestSucceeded = false
            lastTestLatencyMs = nil
            lastTestTimestamp = Date()
            lastError = error.localizedDescription

            print("""
            [SixfabViewModel][LTE][Test][ERROR]
              target=\(target)
              error=\(String(reflecting: error))
            """)
        }
    }

    // MARK: - Endpoint reachability

    public func updateLANStatus(url: String) async {
        print("[SixfabViewModel][Endpoint][LAN][START]")
        lanURLStatus = await checkURL(
            urlString: url,
            label: "LAN"
        )
    }

    public func updateLTEStatus(url: String) async {
        print("[SixfabViewModel][Endpoint][LTE][START]")
        lteURLStatus = await checkURL(
            urlString: url,
            label: "LTE"
        )
    }

    public func updateTunnelStatus(url: String) async {
        print("[SixfabViewModel][Endpoint][Tunnel][START]")
        tunnelURLStatus = await checkURL(
            urlString: url,
            label: "TUNNEL"
        )
    }

    private func checkURL(
        urlString: String,
        label: String
    ) async -> URLCheckResult {
        let timestamp = Date()

        guard let url = URL(string: urlString) else {
            return URLCheckResult(
                reachable: false,
                status: "Bad URL",
                ms: nil,
                timestamp: timestamp
            )
        }

        do {
            var request = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                timeoutInterval: 6
            )

            request.httpMethod = "GET"

            let startedAt = ProcessInfo.processInfo.systemUptime
            let (_, response) = try await URLSession.shared.data(
                for: request
            )

            let elapsedMilliseconds =
                (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000

            guard let httpResponse = response as? HTTPURLResponse else {
                return URLCheckResult(
                    reachable: true,
                    status: "Non-HTTP response",
                    ms: elapsedMilliseconds,
                    timestamp: timestamp
                )
            }

            let reachable =
                (200 ..< 300).contains(httpResponse.statusCode)

            let result = URLCheckResult(
                reachable: reachable,
                status: "HTTP \(httpResponse.statusCode) \(String(format: "%.0fms", elapsedMilliseconds))",
                ms: elapsedMilliseconds,
                timestamp: timestamp
            )

            print("""
            [SixfabViewModel][Endpoint][\(label)][RESPONSE]
              url=\(url.absoluteString)
              status=\(httpResponse.statusCode)
              reachable=\(reachable)
              elapsedMs=\(String(format: "%.1f", elapsedMilliseconds))
            """)

            return result
        } catch {
            print("""
            [SixfabViewModel][Endpoint][\(label)][ERROR]
              url=\(url.absoluteString)
              error=\(String(reflecting: error))
            """)

            return URLCheckResult(
                reachable: false,
                status: error.localizedDescription,
                ms: nil,
                timestamp: timestamp
            )
        }
    }

    // MARK: - Apply LTE response

    private func applyLTEStatus(
        _ response: LTEStatusResponse
    ) {
        iface = response.iface ?? iface
        operstate = response.operstate ?? "unknown"
        apn = response.apn ?? apn

        ipv4Address = response.ipv4
        ipv4Prefix = response.prefix
        ipv4Gateway = response.gw

        if let ip = response.ipv4?.nilIfEmpty {
            lastKnownLTEIP = ip
        }

        let hasIP = response.ipv4?.nilIfEmpty != nil

        // Keep compatibility with the current CGI, while treating an IP as
        // the stronger indication of a live data session.
        sessionActive = hasIP || (response.ok ?? false)
        connectionState = sessionActive
            ? .active
            : .inactive

        print("""
        [SixfabViewModel][LTE][Apply]
          iface=\(iface)
          operstate=\(operstate)
          apn=\(apn)
          ipv4=\(ipv4Address ?? "<nil>")
          gateway=\(ipv4Gateway ?? "<nil>")
          active=\(sessionActive)
        """)
    }

    // MARK: - Apply traffic snapshot

    private func applyTrafficSnapshot(
        _ snapshot: TrafficSnapshotResponse
    ) {
        if let defaultRoute = snapshot.defaultRoute {
            rxBytesPerSec =
                defaultRoute.rxBytesPerSec ?? rxBytesPerSec
            txBytesPerSec =
                defaultRoute.txBytesPerSec ?? txBytesPerSec
            totalRxBytes =
                defaultRoute.rxBytes ?? totalRxBytes
            totalTxBytes =
                defaultRoute.txBytes ?? totalTxBytes

            let interface =
                defaultRoute.iface
                ?? snapshot.defaultRouteIface
                ?? "unknown"

            print("""
            [SixfabViewModel][Traffic][Default]
              iface=\(interface)
              rxBytesPerSec=\(rxBytesPerSec)
              txBytesPerSec=\(txBytesPerSec)
              rxBytes=\(totalRxBytes)
              txBytes=\(totalTxBytes)
            """)
        }

        if let lte = snapshot.lte {
            lteRxBytesPerSec =
                lte.rxBytesPerSec ?? lteRxBytesPerSec
            lteTxBytesPerSec =
                lte.txBytesPerSec ?? lteTxBytesPerSec
            lteTotalRxBytes =
                lte.rxBytes ?? lteTotalRxBytes
            lteTotalTxBytes =
                lte.txBytes ?? lteTotalTxBytes

            print("""
            [SixfabViewModel][Traffic][LTE]
              rxBytesPerSec=\(lteRxBytesPerSec)
              txBytesPerSec=\(lteTxBytesPerSec)
              rxBytes=\(lteTotalRxBytes)
              txBytes=\(lteTotalTxBytes)
            """)
        }

        if let route = snapshot.route {
            defaultRouteLine = route.defaultRouteLine
            defaultRouteDev = route.defaultRouteIface
            defaultRouteVia = route.defaultRouteVia
            defaultRouteStatsIface =
                route.defaultRouteStatsIface
            routeClass =
                route.routeClass ?? routeClass

            eth0Exists =
                route.lan?.eth0?.exists ?? eth0Exists
            eth0Operstate =
                route.lan?.eth0?.operstate ?? eth0Operstate
            eth0Up =
                route.lan?.eth0?.up ?? eth0Up
            eth0IP =
                route.lan?.eth0?.ipOrNil

            wlan0Exists =
                route.lan?.wlan0?.exists ?? wlan0Exists
            wlan0Operstate =
                route.lan?.wlan0?.operstate ?? wlan0Operstate
            wlan0Up =
                route.lan?.wlan0?.up ?? wlan0Up
            wlan0IP =
                route.lan?.wlan0?.ipOrNil

            wwanExists =
                route.wwan?.exists ?? wwanExists
            wwanOperstate =
                route.wwan?.operstate ?? wwanOperstate
            wwanUp =
                route.wwan?.up ?? wwanUp
            wwanIP =
                route.wwan?.ipOrNil
            wwanGateway =
                route.wwan?.gatewayOrNil
            wwanNatIP =
                route.wwan?.natIPOrNil
            wwanIsDefault =
                route.wwan?.isDefaultRoute ?? wwanIsDefault

            if ipv4Address?.nilIfEmpty == nil,
               let ip = wwanIP?.nilIfEmpty {
                ipv4Address = ip
                lastKnownLTEIP = ip

                print("""
                [SixfabViewModel][IP Summary]
                  promotedIPv4FromRoute=\(ip)
                """)
            }

            if ipv4Gateway?.nilIfEmpty == nil,
               let gateway = wwanGateway?.nilIfEmpty {
                ipv4Gateway = gateway

                print("""
                [SixfabViewModel][IP Summary]
                  promotedGatewayFromRoute=\(gateway)
                """)
            }

            if operstate.nilIfEmpty == nil
                || operstate == "unknown",
               let routeOperstate = wwanOperstate.nilIfEmpty {
                operstate = routeOperstate

                print("""
                [SixfabViewModel][IP Summary]
                  promotedOperstateFromRoute=\(routeOperstate)
                """)
            }

            if wwanUp,
               let ip = wwanIP?.nilIfEmpty {
                if !sessionActive {
                    print("""
                    [SixfabViewModel][LTE]
                      promotedSessionActive=true
                      reason=wwanUp+hasIP
                      ip=\(ip)
                    """)
                }

                sessionActive = true
                connectionState = .active
            }

            tunnelEnabled =
                route.tunnel?.enabled ?? tunnelEnabled
            tunnelRunning =
                route.tunnel?.running ?? tunnelRunning
            tunnelEdgeConnections =
                route.tunnel?.edgeConnections
                ?? tunnelEdgeConnections

            if let hostnames = route.tunnel?.hostnames,
               !hostnames.isEmpty {
                tunnelHostnames = hostnames
            }

            tunnelRouteError =
                route.tunnel?.error?.nilIfEmpty

            // This is only lightweight route state. The authenticated direct
            // snapshot fetched afterward remains authoritative.
            tunnelOK =
                tunnelEnabled
                && tunnelRunning
                && tunnelEdgeConnections > 0

            if tunnelStableURL?.nilIfEmpty == nil,
               let primary = tunnelHostnames.first(
                   where: { $0.nilIfEmpty != nil }
               ) {
                tunnelStableURL =
                    primary.hasPrefix("http")
                    ? primary
                    : "https://\(primary)"
            }
        }

        // Compatibility fallback for older traffic_snapshot.cgi builds.
        if let embedded = snapshot.tunnelSnapshot {
            applyTunnelSnapshot(
                embedded,
                source: "traffic_snapshot embedded fallback"
            )
        } else if snapshot.tunnelSnapshotOK == false {
            print("""
            [SixfabViewModel][Tunnel]
              embeddedSnapshotAvailable=false
            """)
        }
    }

    // MARK: - Apply authoritative tunnel snapshot

    private func applyTunnelSnapshot(
        _ snapshot: TunnelSnapshot,
        source: String
    ) {
        let normalizedError =
            snapshot.error?.nilIfEmpty

        tunnelEnabled =
            snapshot.enabled ?? tunnelEnabled
        tunnelRunning =
            snapshot.running ?? tunnelRunning

        tunnelCount =
            snapshot.tunnelCount
            ?? inferredTunnelCount(from: snapshot)

        tunnelConnectorCount =
            snapshot.connectorCount
            ?? snapshot.connectors?.count
            ?? 0

        tunnelEdgeConnections =
            snapshot.edgeConnections
            ?? snapshot.connectors?.reduce(0) {
                $0 + ($1.edges?.count ?? 0)
            }
            ?? 0

        let decodedHostnames =
            normalizedHostnames(from: snapshot)

        if !decodedHostnames.isEmpty {
            tunnelHostnames = decodedHostnames
        }

        tunnelName =
            snapshot.tunnelIdent?.nilIfEmpty
            ?? snapshot.info?.name?.nilIfEmpty
            ?? tunnelName

        if tunnelName == nil {
            tunnelName =
                snapshot.tunnelID?.nilIfEmpty
                ?? snapshot.info?.id?.nilIfEmpty
        }

        tunnelStableURL = firstUsableURL(
            snapshot.stableURL,
            snapshot.stableURLs?.first,
            snapshot.routes?.compactMap(\.hostname).first,
            decodedHostnames.first,
            tunnelStableURL
        )

        dynamicTunnelURL = firstUsableURL(
            snapshot.tempURL,
            dynamicTunnelURL
        )

        tunnelConnectors =
            (snapshot.connectors ?? [])
            .enumerated()
            .map { index, connector in
                let connectorID =
                    connector.id?.nilIfEmpty
                    ?? "connector-\(index)"

                let edges =
                    (connector.edges ?? [])
                    .enumerated()
                    .map { edgeIndex, edge in
                        TunnelEdgeUI(
                            id: edge.id?.nilIfEmpty
                                ?? "\(connectorID)-edge-\(edgeIndex)",
                            colo: edge.colo?.nilIfEmpty,
                            originIP: edge.originIP?.nilIfEmpty,
                            openedAt: edge.openedAt?.nilIfEmpty,
                            isPendingReconnect:
                                edge.isPendingReconnect ?? false
                        )
                    }

                return TunnelConnectorUI(
                    id: connectorID,
                    created: connector.created?.nilIfEmpty,
                    arch: connector.arch?.nilIfEmpty,
                    version: connector.version?.nilIfEmpty,
                    originIP: connector.originIP?.nilIfEmpty,
                    edges: edges
                )
            }

        tunnelRoutes =
            (snapshot.routes ?? [])
            .enumerated()
            .compactMap { index, route in
                guard let hostname =
                    route.hostname?.nilIfEmpty
                else {
                    return nil
                }

                return TunnelRouteUI(
                    id: "\(hostname)-\(index)",
                    hostname: hostname,
                    tunnelID: route.tunnelID?.nilIfEmpty,
                    tunnelName: route.tunnelName?.nilIfEmpty
                )
            }

        let scriptOK =
            snapshot.ok ?? true
        let hasLiveEdge =
            tunnelEdgeConnections > 0
        let hasConnector =
            tunnelConnectorCount > 0

        tunnelOK =
            scriptOK
            && normalizedError == nil
            && tunnelRunning
            && hasConnector
            && hasLiveEdge

        if let normalizedError {
            tunnelError = normalizedError
        } else if !scriptOK {
            tunnelError =
                "tunnel_snapshot reported ok=false"
        } else if !tunnelRunning {
            tunnelError =
                "cloudflared is not running"
        } else if !hasConnector {
            tunnelError =
                "cloudflared reported no connectors"
        } else if !hasLiveEdge {
            tunnelError =
                "cloudflared reported no live edge connections"
        } else {
            tunnelError = nil
        }

        tunnelRouteError = tunnelError

        print("""
        [SixfabViewModel][Tunnel][Apply]
          source=\(source)
          ok=\(tunnelOK)
          enabled=\(tunnelEnabled)
          running=\(tunnelRunning)
          tunnels=\(tunnelCount)
          connectors=\(tunnelConnectorCount)
          edges=\(tunnelEdgeConnections)
          stable=\(tunnelStableURL ?? "<nil>")
          error=\(tunnelError ?? "<nil>")
        """)
    }

    private func applyTunnelFetchFailure(
        _ error: Error,
        source: String
    ) {
        let message =
            "tunnel_snapshot request failed: \(error.localizedDescription)"

        tunnelError = message
        tunnelRouteError = message
        tunnelOK = false

        print("""
        [SixfabViewModel][Tunnel][Fetch][ERROR]
          source=\(source)
          error=\(String(reflecting: error))
        """)
    }

    private func inferredTunnelCount(
        from snapshot: TunnelSnapshot
    ) -> Int {
        if snapshot.tunnelID?.nilIfEmpty != nil
            || snapshot.info?.id?.nilIfEmpty != nil {
            return 1
        }

        return snapshot.connectors?.isEmpty == false
            ? 1
            : 0
    }

    private func normalizedHostnames(
        from snapshot: TunnelSnapshot
    ) -> [String] {
        var values: [String] = []

        values.append(
            contentsOf: snapshot.hostnames ?? []
        )

        values.append(
            contentsOf:
                snapshot.routes?.compactMap(\.hostname)
                ?? []
        )

        var seen = Set<String>()

        return values.compactMap { value in
            guard let normalized = value.nilIfEmpty else {
                return nil
            }

            let hostname: String

            if let url = URL(string: normalized),
               let host = url.host {
                hostname = host
            } else {
                hostname = normalized
            }

            return seen.insert(hostname).inserted
                ? hostname
                : nil
        }
    }

    private func firstUsableURL(
        _ candidates: String?...
    ) -> String? {
        for candidate in candidates {
            guard let value = candidate?.nilIfEmpty else {
                continue
            }

            if value.hasPrefix("http://")
                || value.hasPrefix("https://") {
                return value
            }

            return "https://\(value)"
        }

        return nil
    }

    // MARK: - Networking

    private func fetchResult<T: Decodable & Sendable>(
        _ type: T.Type,
        path: String,
        timeout: TimeInterval,
        authenticated: Bool = false
    ) async -> Result<T, Error> {
        do {
            let response = try await getJSON(
                type,
                path: path,
                timeout: timeout,
                authenticated: authenticated
            )

            return .success(response)
        } catch {
            return .failure(error)
        }
    }

    private func getJSON<T: Decodable>(
        _ type: T.Type,
        path: String,
        timeout: TimeInterval,
        authenticated: Bool = false
    ) async throws -> T {
        let url = baseCGIURL.appendingPathComponent(
            path,
            isDirectory: false
        )

        print("""
        [SixfabViewModel][HTTP][START]
          path=\(path)
          url=\(url.absoluteString)
          authenticated=\(authenticated)
          responseType=\(String(reflecting: T.self))
          timeout=\(timeout)
        """)

        if authenticated {
            do {
                let decoded = try await cgiClient.get(
                    type,
                    from: url,
                    decoder: Self.makeDecoder(),
                    timeout: timeout
                )

                print("""
                [SixfabViewModel][HTTP][SUCCESS]
                  path=\(path)
                  authenticated=true
                  responseType=\(String(reflecting: T.self))
                """)

                return decoded
            } catch {
                print("""
                [SixfabViewModel][HTTP][ERROR]
                  path=\(path)
                  url=\(url.absoluteString)
                  authenticated=true
                  responseType=\(String(reflecting: T.self))
                  error=\(String(reflecting: error))
                """)

                throw error
            }
        }

        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: timeout
        )

        request.httpMethod = "GET"
        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )
        request.setValue(
            "no-cache",
            forHTTPHeaderField: "Cache-Control"
        )

        let startedAt =
            ProcessInfo.processInfo.systemUptime

        let data: Data
        let response: URLResponse

        do {
            (data, response) =
                try await URLSession.shared.data(
                    for: request
                )
        } catch {
            let elapsedMilliseconds =
                (ProcessInfo.processInfo.systemUptime - startedAt)
                * 1_000

            print("""
            [SixfabViewModel][HTTP][TRANSPORT-ERROR]
              path=\(path)
              url=\(url.absoluteString)
              authenticated=false
              elapsedMs=\(String(format: "%.1f", elapsedMilliseconds))
              error=\(String(reflecting: error))
            """)

            throw error
        }

        let elapsedMilliseconds =
            (ProcessInfo.processInfo.systemUptime - startedAt)
            * 1_000

        guard let httpResponse =
            response as? HTTPURLResponse
        else {
            print("""
            [SixfabViewModel][HTTP][INVALID-RESPONSE]
              path=\(path)
              url=\(url.absoluteString)
              authenticated=false
              elapsedMs=\(String(format: "%.1f", elapsedMilliseconds))
              error=non-http-response
            """)

            throw URLError(.badServerResponse)
        }

        let bodyPreview = String(
            decoding: data.prefix(1_024),
            as: UTF8.self
        )

        print("""
        [SixfabViewModel][HTTP][RESPONSE]
          path=\(path)
          url=\(url.absoluteString)
          authenticated=false
          status=\(httpResponse.statusCode)
          bytes=\(data.count)
          elapsedMs=\(String(format: "%.1f", elapsedMilliseconds))
          bodyPreview=\(bodyPreview)
        """)

        guard (200 ..< 300).contains(
            httpResponse.statusCode
        ) else {
            throw SixfabNetworkingError.httpFailure(
                path: path,
                url: url,
                statusCode: httpResponse.statusCode,
                responseBody: bodyPreview
            )
        }

        guard !data.isEmpty else {
            throw SixfabNetworkingError.emptyResponse(
                path: path,
                url: url
            )
        }

        do {
            let decoded = try Self.makeDecoder().decode(
                T.self,
                from: data
            )

            print("""
            [SixfabViewModel][HTTP][DECODE-SUCCESS]
              path=\(path)
              responseType=\(String(reflecting: T.self))
            """)

            return decoded
        } catch {
            let bodyHead = String(
                decoding: data.prefix(4_096),
                as: UTF8.self
            )

            print("""
            [SixfabViewModel][HTTP][DECODE-ERROR]
              path=\(path)
              responseType=\(String(reflecting: T.self))
              bytes=\(data.count)
              error=\(String(reflecting: error))
              body=\(bodyHead)
            """)

            throw SixfabNetworkingError.decodeFailure(
                path: path,
                url: url,
                underlying: error,
                responseBody: bodyHead
            )
        }
    }

    private func iso8601Decoder() -> JSONDecoder {
        Self.makeDecoder()
    }

    // MARK: - Shared decoding

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .custom { decoder in
            let container =
                try decoder.singleValueContainer()

            if let string =
                try? container.decode(String.self) {
                if let date = try? Date.ISO8601FormatStyle(
                    includingFractionalSeconds: true
                ).parse(string) {
                    return date
                }

                if let date = try? Date.ISO8601FormatStyle(
                    includingFractionalSeconds: false
                ).parse(string) {
                    return date
                }

                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription:
                        "Invalid ISO-8601 date: \(string)"
                )
            }

            if let seconds =
                try? container.decode(Double.self) {
                return Date(
                    timeIntervalSince1970: seconds
                )
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription:
                    "Expected ISO-8601 string or Unix timestamp"
            )
        }

        return decoder
    }
}

// MARK: - Response models

private struct SimpleOKResponse: Codable, Sendable {
    let ok: Bool?
    let error: String?
}

private struct LTETestResponse: Codable, Sendable {
    let ok: Bool?
    let target: String?
    let latencyMs: Double?

    private enum CodingKeys: String, CodingKey {
        case ok
        case target
        case latencyMs = "latency_ms"
    }
}

// MARK: - Tunnel UI models

public struct TunnelConnectorUI: Identifiable, Sendable {
    public let id: String
    public let created: String?
    public let arch: String?
    public let version: String?
    public let originIP: String?
    public let edges: [TunnelEdgeUI]
}

public struct TunnelEdgeUI: Identifiable, Sendable {
    public let id: String
    public let colo: String?
    public let originIP: String?
    public let openedAt: String?
    public let isPendingReconnect: Bool
}

public struct TunnelRouteUI: Identifiable, Sendable {
    public let id: String
    public let hostname: String
    public let tunnelID: String?
    public let tunnelName: String?
}

// MARK: - traffic_snapshot.cgi

private struct TrafficSnapshotResponse: Decodable, Sendable {
    let ok: Bool?
    let timestamp: Date?

    let defaultRouteIface: String?
    let defaultRoute: TrafficInterfaceBlock?
    let lte: TrafficInterfaceBlock?
    let route: EmbeddedRouteStatus?

    let tunnelSnapshotOK: Bool?
    let tunnelSnapshot: TunnelSnapshot?

    private enum CodingKeys: String, CodingKey {
        case ok
        case timestamp
        case defaultRouteIface = "default_route_iface"
        case defaultRoute = "default_route"
        case lte
        case route
        case tunnelSnapshotOK = "tunnel_snapshot_ok"
        case tunnelSnapshot = "tunnel_snapshot"
    }
}

private struct TrafficInterfaceBlock: Decodable, Sendable {
    let ok: Bool?
    let iface: String?
    let operstate: String?
    let carrier: Int?
    let timestamp: Date?
    let firstRun: Bool?
    let deltaSeconds: Double?
    let rxBytes: UInt64?
    let txBytes: UInt64?
    let rxBytesPerSec: Double?
    let txBytesPerSec: Double?

    private enum CodingKeys: String, CodingKey {
        case ok
        case iface
        case operstate
        case carrier
        case timestamp
        case firstRun = "first_run"
        case deltaSeconds = "delta_seconds"
        case rxBytes = "rx_bytes"
        case txBytes = "tx_bytes"
        case rxBytesPerSec = "rx_bytes_per_sec"
        case txBytesPerSec = "tx_bytes_per_sec"
    }
}

// MARK: - Embedded route status

private struct EmbeddedRouteStatus: Decodable, Sendable {
    let ok: Bool?
    let timestamp: Date?

    let defaultRouteLine: String?
    let defaultRouteIface: String?
    let defaultRouteVia: String?
    let defaultRouteStatsIface: String?
    let routeClass: String?

    let lan: LAN?
    let wwan: WWAN?
    let tunnel: TunnelLight?

    private enum CodingKeys: String, CodingKey {
        case ok
        case timestamp
        case defaultRouteLine = "default_route_line"
        case defaultRouteIface = "default_route_iface"
        case defaultRouteVia = "default_route_via"
        case defaultRouteStatsIface =
            "default_route_stats_iface"
        case routeClass = "route_class"
        case lan
        case wwan
        case tunnel
    }

    struct LAN: Decodable, Sendable {
        let eth0: Interface?
        let wlan0: Interface?
    }

    struct Interface: Decodable, Sendable {
        let exists: Bool?
        let state: String?
        let operstate: String?
        let up: Bool?
        let ip: String?

        var ipOrNil: String? {
            ip?.nilIfEmpty
        }
    }

    struct WWAN: Decodable, Sendable {
        let iface: String?
        let exists: Bool?
        let state: String?
        let operstate: String?
        let up: Bool?
        let ipAddress: String?
        let gateway: String?
        let natIP: String?
        let isDefaultRoute: Bool?

        private enum CodingKeys: String, CodingKey {
            case iface
            case exists
            case state
            case operstate
            case up
            case ipAddress = "ipaddr"
            case gateway
            case natIP = "nat_ip"
            case isDefaultRoute = "is_default_route"
        }

        var ipOrNil: String? {
            ipAddress?.nilIfEmpty
        }

        var gatewayOrNil: String? {
            gateway?.nilIfEmpty
        }

        var natIPOrNil: String? {
            natIP?.nilIfEmpty
        }
    }

    struct TunnelLight: Decodable, Sendable {
        let enabled: Bool?
        let running: Bool?
        let id: String?
        let name: String?
        let edgeConnections: Int?
        let hostnames: [String]?
        let error: String?

        private enum CodingKeys: String, CodingKey {
            case enabled
            case running
            case id
            case name
            case edgeConnections = "edge_connections"
            case hostnames
            case error
        }
    }
}

// MARK: - tunnel_snapshot.cgi

private struct TunnelSnapshot: Decodable, Sendable {
    let iface: String?
    let timestamp: Date?

    let rxBytes: UInt64?
    let txBytes: UInt64?
    let rxBps: UInt64?
    let txBps: UInt64?

    let ok: Bool?
    let host: String?
    let tunnelIdent: String?
    let tunnelID: String?

    let enabled: Bool?
    let running: Bool?

    let tunnelCount: Int?
    let connectorCount: Int?
    let edgeConnections: Int?

    let hostnames: [String]?
    let stableURLs: [String]?
    let stableURL: String?
    let tempURL: String?

    let error: String?

    let connectors: [Connector]?
    let routes: [Route]?
    let info: Info?

    private enum CodingKeys: String, CodingKey {
        case ok
        case iface
        case timestamp
        case host
        case tunnelIdent = "tunnel_ident"
        case tunnelID = "tunnel_id"
        case enabled
        case running
        case tunnelCount = "tunnel_count"
        case connectorCount = "connector_count"
        case edgeConnections = "edge_connections"
        case hostnames
        case stableURLs = "stable_urls"
        case stableURL = "stable_url"
        case tempURL = "temp_url"
        case routes
        case connectors
        case info
        case error

        case rxBytes = "rx_bytes"
        case txBytes = "tx_bytes"
        case rxBps = "rx_bps"
        case txBps = "tx_bps"

        case rxBytesAlternate = "rx"
        case txBytesAlternate = "tx"
        case rxBytesTotalAlternate = "rx_total"
        case txBytesTotalAlternate = "tx_total"
        case rxBpsAlternate = "rx_rate"
        case txBpsAlternate = "tx_rate"
    }

    init(from decoder: Decoder) throws {
        let container =
            try decoder.container(
                keyedBy: CodingKeys.self
            )

        ok =
            try? container.decodeIfPresent(
                Bool.self,
                forKey: .ok
            )

        host =
            try? container.decodeIfPresent(
                String.self,
                forKey: .host
            )

        tunnelIdent =
            try? container.decodeIfPresent(
                String.self,
                forKey: .tunnelIdent
            )

        tunnelID =
            try? container.decodeIfPresent(
                String.self,
                forKey: .tunnelID
            )

        enabled =
            try? container.decodeIfPresent(
                Bool.self,
                forKey: .enabled
            )

        running =
            try? container.decodeIfPresent(
                Bool.self,
                forKey: .running
            )

        tunnelCount =
            try? container.decodeIfPresent(
                Int.self,
                forKey: .tunnelCount
            )

        connectorCount =
            try? container.decodeIfPresent(
                Int.self,
                forKey: .connectorCount
            )

        edgeConnections =
            try? container.decodeIfPresent(
                Int.self,
                forKey: .edgeConnections
            )

        hostnames =
            try? container.decodeIfPresent(
                [String].self,
                forKey: .hostnames
            )

        stableURLs =
            try? container.decodeIfPresent(
                [String].self,
                forKey: .stableURLs
            )

        stableURL =
            try? container.decodeIfPresent(
                String.self,
                forKey: .stableURL
            )

        tempURL =
            try? container.decodeIfPresent(
                String.self,
                forKey: .tempURL
            )

        routes =
            try? container.decodeIfPresent(
                [Route].self,
                forKey: .routes
            )

        connectors =
            try? container.decodeIfPresent(
                [Connector].self,
                forKey: .connectors
            )

        info =
            try? container.decodeIfPresent(
                Info.self,
                forKey: .info
            )

        error =
            try? container.decodeIfPresent(
                String.self,
                forKey: .error
            )

        iface =
            try? container.decodeIfPresent(
                String.self,
                forKey: .iface
            )

        timestamp =
            try? container.decodeIfPresent(
                Date.self,
                forKey: .timestamp
            )

        rxBytes =
            (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .rxBytes
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .rxBytesAlternate
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .rxBytesTotalAlternate
            ))

        txBytes =
            (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .txBytes
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .txBytesAlternate
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .txBytesTotalAlternate
            ))

        rxBps =
            (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .rxBps
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .rxBpsAlternate
            ))

        txBps =
            (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .txBps
            ))
            ?? (try? container.decodeIfPresent(
                UInt64.self,
                forKey: .txBpsAlternate
            ))
    }

    struct Info: Decodable, Sendable {
        let id: String?
        let name: String?
    }

    struct Connector: Decodable, Sendable {
        let id: String?
        let created: String?
        let arch: String?
        let version: String?
        let originIP: String?
        let edges: [Edge]?

        private enum CodingKeys: String, CodingKey {
            case id
            case created
            case arch
            case version
            case originIP = "origin_ip"
            case edges
        }
    }

    struct Edge: Decodable, Sendable {
        let id: String?
        let colo: String?
        let originIP: String?
        let openedAt: String?
        let isPendingReconnect: Bool?

        private enum CodingKeys: String, CodingKey {
            case id
            case colo
            case originIP = "origin_ip"
            case openedAt = "opened_at"
            case isPendingReconnect =
                "is_pending_reconnect"
        }
    }

    struct Route: Decodable, Sendable {
        let hostname: String?
        let tunnelID: String?
        let tunnelName: String?

        private enum CodingKeys: String, CodingKey {
            case hostname
            case tunnelID = "tunnel_id"
            case tunnelName = "tunnel_name"
        }
    }
}

// MARK: - Networking errors

private enum SixfabNetworkingError: LocalizedError {
    case emptyResponse(
        path: String,
        url: URL
    )

    case httpFailure(
        path: String,
        url: URL,
        statusCode: Int,
        responseBody: String
    )

    case decodeFailure(
        path: String,
        url: URL,
        underlying: Error,
        responseBody: String
    )

    var errorDescription: String? {
        switch self {
        case .emptyResponse(let path, let url):
            return """
            Empty HTTP response for \(path) at \(url.absoluteString)
            """

        case .httpFailure(
            let path,
            let url,
            let statusCode,
            let responseBody
        ):
            let body =
                responseBody.nilIfEmpty
                ?? "(empty response body)"

            return """
            HTTP \(statusCode) for \(path) at \(url.absoluteString): \(body)
            """

        case .decodeFailure(
            let path,
            let url,
            let underlying,
            _
        ):
            return """
            Failed to decode \(path) at \(url.absoluteString): \(underlying.localizedDescription)
            """
        }
    }
}

// MARK: - Byte formatting

public enum ByteFormat {
    public static func bytes(
        _ value: UInt64?
    ) -> String {
        guard let value else {
            return "â"
        }

        let units = [
            "B",
            "KB",
            "MB",
            "GB",
            "TB"
        ]

        var index = 0
        var number = Double(value)

        while number >= 1_024,
              index < units.count - 1 {
            number /= 1_024
            index += 1
        }

        if index == 0 {
            return "\(UInt64(number)) \(units[index])"
        }

        return String(
            format: "%.2f %@",
            number,
            units[index]
        )
    }

    public static func bps(
        _ value: UInt64?
    ) -> String {
        guard let value else {
            return "â"
        }

        return "\(bytes(value))/s"
    }
}

// MARK: - Small helpers

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        return trimmed.isEmpty
            ? nil
            : trimmed
    }
}
