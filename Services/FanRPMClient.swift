//
//  FanRPMClient.swift
//  SSHSwiftUIDemo
//
//  Keeps the existing get_fan_rpm.cgi API and adds a merged fan_status.cgi
//  request that carries RPM plus nested Witty Pi power telemetry.
//

import Foundation
import OSLog

actor FanRPMClient {
    private let logger = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "FanRPMClient"
    )
    private let baseURL: URL
    private let http: PollingHTTPClient

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.http = PollingHTTPClient(
            category: "FanRPMClient",
            config: .init(timeout: 3.0, cacheBuster: false)
        )
        logger.debug(
            "[FanRPMClient] init baseURL=\(baseURL.absoluteString, privacy: .public)"
        )
    }

    struct RPMResponse: Decodable, Sendable, Equatable {
        let ok: Bool
        let rpm: Int
        let rpmRaw: Int?
        let fanStalled: Bool?
        let health: String?
        let lastEdgeAgeSec: Double?
        let timestamp: String?

        enum CodingKeys: String, CodingKey {
            case ok, rpm, health, timestamp
            case rpmRaw = "rpm_raw"
            case fanStalled = "fan_stalled"
            case lastEdgeAgeSec = "last_edge_age_sec"
        }
    }

    struct MergedResponse: Decodable, Sendable, Equatable {
        let ok: Bool
        let rpm: Int
        let timestamp: String?
        let source: String?
        let powerSource: PiPowerSourceStatus?
    }

    /// Existing endpoint retained for any call sites that need its stall fields.
    func fetch() async throws -> RPMResponse {
        let url = try urlForCGI("get_fan_rpm.cgi")
        logger.debug(
            "[FanRPMClient] â¢ GET legacy \(url.absoluteString, privacy: .public)"
        )

        let decoded: RPMResponse = try await http.getJSON(
            RPMResponse.self,
            url: url,
            endpoint: "get_fan_rpm"
        )

        logger.debug(
            "[FanRPMClient] â  legacy ok=\(decoded.ok, privacy: .public) rpm=\(decoded.rpm, privacy: .public)"
        )
        return decoded
    }

    /// Reads RPM and power-source telemetry from the merged endpoint in one call.
    func fetchMerged() async throws -> MergedResponse {
        let url = try urlForCGI("fan_status.cgi")
        logger.debug(
            "[FanRPMClient] â¢ GET merged \(url.absoluteString, privacy: .public)"
        )

        let decoded: MergedResponse = try await http.getJSON(
            MergedResponse.self,
            url: url,
            endpoint: "fan_status_merged"
        )

        let powerName =
            decoded.powerSource?.effectiveDisplayName ?? "missing"

        logger.debug(
            "[FanRPMClient] â  merged ok=\(decoded.ok, privacy: .public) rpm=\(decoded.rpm, privacy: .public) power=\(powerName, privacy: .public)"
        )
        return decoded
    }

    private func urlForCGI(_ script: String) throws -> URL {
        guard var components = URLComponents(
            url: baseURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw URLError(.badURL)
        }

        let clean = script.hasPrefix("/")
            ? String(script.dropFirst())
            : script

        components.path = "/cgi-bin/\(clean)"
        components.queryItems = [
            URLQueryItem(
                name: "_ts",
                value: String(Int(Date().timeIntervalSince1970 * 1_000))
            )
        ]

        guard let url = components.url else {
            throw URLError(.badURL)
        }
        return url
    }
}
