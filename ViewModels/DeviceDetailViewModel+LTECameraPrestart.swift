//
//  DeviceDetailViewModel+LTECameraPrestart.swift
//  SSHSwiftUIDemo
//
//  Created by You on 11/02/25.
//

//
//  DeviceDetailViewModel+LTECameraPrestart.swift
//  SSHSwiftUIDemo
//
//  Created by You on 11/02/25.
//

import Foundation
import OSLog

// File-private helpers used by the prestart flow.
fileprivate enum _LTECandidate: String { case lte, lan, tunnel }

fileprivate struct _LTEEndpoint {
    let candidate: _LTECandidate
    /// Host string accepted by CameraCGI.startStream(host:). Can include ":port".
    let hostForCGI: String
    /// Base URL used for HTTP probing.
    let probeURL: URL
}

extension DeviceDetailViewModel {

    /// Prepare everything needed before navigating to LTECameraView.
    /// - Builds a `RemoteCameraConfig` from the current Device.
    /// - Optionally pings/starts HLS on the target.
    /// - Returns the config to pass into LTECameraView.
    @MainActor
    func makeLTECameraConfig() async -> RemoteCameraConfig {
        let log = Logger(subsystem: "com.SSHSwiftUIDemo", category: "LTEPrestart")

        // --- FIX for line 41: do NOT optional-bind a non-optional String ---
        // Prefer LTE host if available, otherwise LAN host.
        let selectedHost = device.lteHost ?? device.host
        log.debug("[LTEPrestart] selectedHost=\(selectedHost, privacy: .public) (lte=\(self.device.lteHost ?? "<nil>"))")

        // SSH creds for tunnel
        let username = device.username

        // Pull password from keychain if available. Adjust to your KeychainService API.
        let password: String
        do {
            // If your KeychainService is an enum with static funcs, replace the next line with your real API:
            // password = try KeychainService.password(forHost: selectedHost, username: username)
            // If it’s an instance type but non-initializable in your project, keep a safe fallback:
            password = try fetchPassword(host: selectedHost, username: username)
            log.debug("[LTEPrestart] keychain lookup ok for \(username)@\(selectedHost, privacy: .public)")
        } catch {
            log.error("[LTEPrestart] keychain lookup failed: \(String(describing: error), privacy: .public)")
            password = "" // fallback; LTECameraView may still work if the tunnel isn’t needed
        }

        // Optional: try to warm up HLS on the chosen host.
        // --- FIX for line 74: this is a throwing async call; use try/catch or try? ---
        do {
            try await CameraCGI.startStream(device: device)
            log.debug("[LTEPrestart] HLS start ok @ \(selectedHost, privacy: .public)")
        } catch {
            log.error("[LTEPrestart] HLS start failed @ \(selectedHost, privacy: .public): \(String(describing: error), privacy: .public)")
        }

        // Build RemoteCameraConfig expected by LTECameraView (no SSH port-forwarding)
        let cfg = RemoteCameraConfig(device: device)
        // Optional: debug all endpoints once
        cfg.logAllEndpoints()

        return cfg
    }

    // MARK: - Private helpers

    /// Swap this to your actual KeychainService API.
    /// If your KeychainService is static-only, replace the body accordingly.
    private func fetchPassword(host: String, username: String) throws -> String {
        // Example static API variants you might have:
        // return try KeychainService.password(forHost: host, username: username)
        // return try KeychainService.read(account: "\(username)@\(host)")
        // If none exist yet, throw to hit the fallback above:
        struct NoKeychain: Error {}
        throw NoKeychain()
    }
}

extension DeviceDetailViewModel {

    /// Pre-start the HLS camera stream by resolving the preferred route (LTE → LAN → Tunnel),
    /// then navigate to the LTE camera screen via the provided router.
    /*
     @MainActor
    func openLTECameraPrestarting(router: NavigationRouter) async {
        let log = Logger(subsystem: "com.SSHSwiftUIDemo", category: "LTECamera.Prestart")
        let device = self.device

        // Build ordered candidates: LTE → LAN → Tunnel (per your requested order).
        var endpoints: [_LTEEndpoint] = []

        let lte = device.lteHost
        if !lte.isEmpty {
            endpoints.append(_LTEEndpoint(
                candidate: .lte,
                hostForCGI: lte,
                probeURL: URL(string: "http://\(lte)/")!
            ))
        }

        // LAN (default HTTP :80)
        endpoints.append(_LTEEndpoint(
            candidate: .lan,
            hostForCGI: device.host,
            probeURL: URL(string: "http://\(device.host)/")!
        ))

        // Tunnel (localhost + tunnelPort)
        if device.tunnelPort > 0 {
            let hostPort = "127.0.0.1:\(device.tunnelPort)"
            endpoints.append(_LTEEndpoint(
                candidate: .tunnel,
                hostForCGI: hostPort,
                probeURL: URL(string: "http://\(hostPort)/")!
            ))
        }

        //log.debug("[LTEPrestart] candidates=\(endpoints.map { $0.candidate.rawValue }.joined(separator: \", \"))")

        // Resolve by fast probe (2xx/3xx → success). If none respond, fall back to the first candidate.
        let resolved = await _resolveByProbe(endpoints: endpoints, log: log) ?? endpoints.first!

        log.info("[LTEPrestart] resolved route=\(resolved.candidate.rawValue, privacy: .public) host=\(resolved.hostForCGI, privacy: .public)")

        // Pre-start stream via CGI on the selected endpoint.
        do {
            try await CameraCGI.startStream(host: resolved.hostForCGI)
        } catch {
            //logger.error("[LTEPrestart] startStream error: \(String(describing: error), privacy: .public)")
            print("[LTEPrestart] startStream error: \(String(describing: error))")
        }
        
        // Navigate to LTE camera screen (NavigationRouter builds the RouteConfig in App).
        router.goToLTECamera(device)
    }
*/
    // MARK: - Probe helpers

    private func _resolveByProbe(endpoints: [_LTEEndpoint], log: Logger) async -> _LTEEndpoint? {
        await withTaskGroup(of: (_LTEEndpoint, Bool).self) { group in
            for ep in endpoints {
                group.addTask {
                    let ok = await Self._httpPing(url: ep.probeURL, timeout: 2.5, log: log)
                    return (ep, ok)
                }
            }

            var winner: _LTEEndpoint?
            for await (ep, ok) in group {
                if ok, winner == nil { winner = ep }
            }
            return winner
        }
    }

    private static func _httpPing(url: URL, timeout: TimeInterval, log: Logger) async -> Bool {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        let t0 = Date()
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            guard let http = resp as? HTTPURLResponse else {
                log.debug("[LTEPrestart] \(url.absoluteString, privacy: .public) → non-HTTP in \(ms)ms")
                return false
            }
            let ok = (200..<400).contains(http.statusCode)
            log.debug("[LTEPrestart] \(url.absoluteString, privacy: .public) → \(http.statusCode) in \(ms)ms ok=\(ok)")
            return ok
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log.debug("[LTEPrestart] \(url.absoluteString, privacy: .public) error=\(error.localizedDescription, privacy: .public) in \(ms)ms")
            return false
        }
    }
}
