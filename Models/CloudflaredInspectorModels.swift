//
//  CloudflaredInspectorPayload.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  CloudflaredInspectorModels.swift
//  SSHSwiftUIDemo
//
//  Shared models for HTTPS CGI and SSH-executed CGI responses.
//

import Foundation

public struct CloudflaredInspectorPayload: Decodable, Sendable {
    public let ok: Bool
    public let timestamp: Date?
    public let error: String?
    public let detail: String?
    public let stableURL: String?
    public let tempURL: String?
    public let service: Service?
    public let endpoint: Endpoint?
    public let metrics: Metrics?
    public let tunnels: [Tunnel]
    public let connections: [Connection]
    public let summary: Summary?

    public struct Service: Decodable, Sendable {
        public let name: String?
        public let active: Bool?
        public let enabled: Bool?
        public let state: String?
        public let pid: Int?
        public let startedAt: String?
    }

    public struct Endpoint: Decodable, Sendable {
        public let url: String?
        public let reachable: Bool?
        public let httpStatus: Int?
        public let latencySeconds: Double?
    }

    public struct Metrics: Decodable, Sendable {
        public let reachable: Bool?
        public let url: String?
    }

    public struct Tunnel: Decodable, Sendable, Identifiable {
        public let id: String?
        public let name: String?
        public let createdAt: Date?
        public let status: String?

        public var stableIdentity: String {
            id ?? name ?? UUID().uuidString
        }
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
        public let edgeIps: [String]?
    }

    fileprivate static func fromLegacyArray(
        tunnels: [CloudflaredInspectorTunnelRaw]
    ) -> CloudflaredInspectorPayload {
        let connections = tunnels.flatMap { tunnel in
            (tunnel.connections ?? []).map { connection in
                Connection(
                    id: connection.id ?? UUID().uuidString,
                    coloName: connection.coloName,
                    originIp: connection.originIp,
                    openedAt: connection.openedAt
                )
            }
        }

        return CloudflaredInspectorPayload(
            ok: true,
            timestamp: nil,
            error: nil,
            detail: nil,
            stableURL: nil,
            tempURL: nil,
            service: nil,
            endpoint: nil,
            metrics: nil,
            tunnels: tunnels.map {
                Tunnel(
                    id: $0.id,
                    name: $0.name,
                    createdAt: $0.createdAt,
                    status: nil
                )
            },
            connections: connections,
            summary: Summary(
                tunnelCount: tunnels.count,
                activeConnectors: connections.count,
                colos: Array(Set(connections.compactMap(\.coloName))).sorted(),
                originIps: Array(Set(connections.compactMap(\.originIp))).sorted(),
                edgeIps: nil
            )
        )
    }
}

fileprivate struct CloudflaredInspectorTunnelRaw: Decodable {
    let id: String?
    let name: String?
    let createdAt: Date?
    let deletedAt: Date?
    let connections: [ConnectionRaw]?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case connections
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

public struct TunnelInfoResponse: Decodable, Sendable {
    public let ok: Bool?
    public let tunnelTempURL: String?
}

enum CloudflaredInspectorDecoder {
    static func decode(_ data: Data) throws -> CloudflaredInspectorPayload {
        let decoder = makeDecoder()

        do {
            return try decoder.decode(CloudflaredInspectorPayload.self, from: data)
        } catch let wrapperError {
            do {
                let legacy = try decoder.decode(
                    [CloudflaredInspectorTunnelRaw].self,
                    from: data
                )
                return CloudflaredInspectorPayload.fromLegacyArray(
                    tunnels: legacy
                )
            } catch {
                throw CloudflaredInspectorDecodeError(
                    wrapperError: wrapperError,
                    legacyError: error,
                    rawHead: String(decoding: data.prefix(1_400), as: UTF8.self)
                )
            }
        }
    }

    static func decodeTunnelInfo(_ data: Data) throws -> TunnelInfoResponse {
        try makeDecoder().decode(TunnelInfoResponse.self, from: data)
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()

            if let string = try? container.decode(String.self) {
                if let date = ISO8601DateParsers.fractional.date(from: string)
                    ?? ISO8601DateParsers.plain.date(from: string) {
                    return date
                }

                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO8601 date: \(string)"
                )
            }

            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected ISO8601 string or epoch number"
            )
        }
        return decoder
    }
}

private enum ISO8601DateParsers {
    static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

struct CloudflaredInspectorDecodeError: LocalizedError {
    let wrapperError: Error
    let legacyError: Error
    let rawHead: String

    var errorDescription: String? {
        """
        Inspector JSON decode failed.
        Wrapper: \(wrapperError.localizedDescription)
        Legacy: \(legacyError.localizedDescription)
        Body: \(rawHead)
        """
    }
}
