//
//  CloudflaredCGI.swift
//  SSHSwiftUIDemo
//
//  Existing cloudflared metrics client, corrected to authenticate remotely.
//

import Foundation
import OSLog

public enum CloudflaredCGIError: LocalizedError {
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .decodeFailed(let head):
            return "Cloudflared metrics decode failed. Body: \(head)"
        }
    }
}

public struct CloudflaredCGI {
    private let transport: AuthenticatedCGITransport
    public let baseCGIURL: URL

    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "CloudflaredCGI"
    )

    init(
        device: Device,
        baseCGIURL: URL = CloudflaredRemoteEndpoint.baseCGIURL,
        session: URLSession = .shared
    ) {
        self.baseCGIURL = baseCGIURL
        self.transport = AuthenticatedCGITransport(
            device: device,
            session: session
        )
    }

    public func fetchMetrics() async throws -> (
        CloudflaredMetricsResponse,
        String
    ) {
        let url = baseCGIURL.appendingPathComponent(
            "cloudflared_metrics.cgi"
        )

        let response = try await transport.get(
            url: url,
            timeout: 8
        )

        do {
            let decoded = try JSONDecoder().decode(
                CloudflaredMetricsResponse.self,
                from: response.data
            )
            return (decoded, response.rawBody)
        } catch {
            let head = String(response.rawBody.prefix(1_400))
            log.error(
                "[CloudflaredCGI] decode failed: \(error.localizedDescription, privacy: .public) body=\(head, privacy: .public)"
            )
            throw CloudflaredCGIError.decodeFailed(head)
        }
    }
}
