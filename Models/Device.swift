//
//  Device.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//
//
//  Device.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//
/*
import Foundation

struct Device: Identifiable, Hashable, Codable {
    let id: UUID

    /// User-facing device name.
    var name: String

    // Native SSH endpoint. This must be a directly reachable SSH host/IP.
    var host: String
    var port: Int
    var username: String

    // HTTP/HTTPS endpoint used by camera, CGI, metrics, fan, and LTE requests.
    var webHost: String
    var webPort: Int
    var webUsesHTTPS: Bool

    /// Device identifier used by the dedicated heartbeat API:
    ///
    /// https://heartbeat.remote.hairpi.org/api/v1/pi-heartbeat/<device>
    ///
    /// This is intentionally independent from `name`, `host`, `webHost`,
    /// and `username`.
    var heartbeatDevice: String

    var lastConnected: Date?
    var lastSeen: Date?

    init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: Int = 22,
        username: String,
        webHost: String = "",
        webPort: Int = 443,
        webUsesHTTPS: Bool = true,
        heartbeatDevice: String = "",
        lastConnected: Date? = nil,
        lastSeen: Date? = nil
    ) {
        let normalizedName = name.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        let normalizedHeartbeatDevice = heartbeatDevice
            .trimmingCharacters(in: .whitespacesAndNewlines)

        self.id = id
        self.name = normalizedName
        self.host = Self.normalizedHost(host)
        self.port = port
        self.username = username.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        self.webHost = Self.normalizedHost(
            webHost.isEmpty ? host : webHost
        )
        self.webPort = webPort
        self.webUsesHTTPS = webUsesHTTPS

        // Preserve existing call sites. New devices default to `name` until
        // an explicit heartbeat identifier is supplied.
        self.heartbeatDevice = normalizedHeartbeatDevice.isEmpty
            ? normalizedName
            : normalizedHeartbeatDevice

        self.lastConnected = lastConnected
        self.lastSeen = lastSeen
    }

    var sshEndpointDescription: String {
        "\(username)@\(host):\(port)"
    }

    var webScheme: String {
        webUsesHTTPS ? "https" : "http"
    }

    var webBaseURL: URL? {
        var components = URLComponents()
        components.scheme = webScheme
        components.host = webHost

        let defaultPort = webUsesHTTPS ? 443 : 80

        if webPort != defaultPort {
            components.port = webPort
        }

        return components.url
    }

    /// Non-optional web endpoint for subsystems whose initializer cannot fail.
    /// A Device with an empty or invalid web host is a programming/configuration
    /// error.
    var requiredWebBaseURL: URL {
        guard let url = webBaseURL else {
            preconditionFailure(
                """
                [Device] Invalid web endpoint \
                host=\(webHost) \
                port=\(webPort) \
                https=\(webUsesHTTPS)
                """
            )
        }

        return url
    }

    var cgiBaseURL: URL {
        requiredWebBaseURL.appendingPathComponent(
            "cgi-bin",
            isDirectory: true
        )
    }

    var hlsBaseURL: URL {
        requiredWebBaseURL.appendingPathComponent(
            "hls",
            isDirectory: true
        )
    }

    var lanWebBaseURL: URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host

        guard let url = components.url else {
            preconditionFailure(
                "[Device] Invalid LAN host=\(host)"
            )
        }

        return url
    }

    var lanCGIBaseURL: URL {
        lanWebBaseURL.appendingPathComponent(
            "cgi-bin",
            isDirectory: true
        )
    }

    func webURL(
        path: String,
        queryItems: [URLQueryItem] = []
    ) -> URL? {
        guard let webBaseURL,
              var components = URLComponents(
                url: webBaseURL,
                resolvingAgainstBaseURL: false
              ) else {
            return nil
        }

        components.path = path.hasPrefix("/")
            ? path
            : "/\(path)"

        components.queryItems = queryItems.isEmpty
            ? nil
            : queryItems

        return components.url
    }

    private static func normalizedHost(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !trimmed.isEmpty else {
            return ""
        }

        if let components = URLComponents(string: trimmed),
           let parsedHost = components.host {
            return parsedHost
        }

        return trimmed
            .replacingOccurrences(
                of: "https://",
                with: "",
                options: [.caseInsensitive, .anchored]
            )
            .replacingOccurrences(
                of: "http://",
                with: "",
                options: [.caseInsensitive, .anchored]
            )
            .split(
                separator: "/",
                maxSplits: 1
            )
            .first
            .map(String.init) ?? trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case host
        case port
        case username
        case webHost
        case webPort
        case webUsesHTTPS
        case heartbeatDevice
        case lastConnected
        case lastSeen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        id = try container.decodeIfPresent(
            UUID.self,
            forKey: .id
        ) ?? UUID()

        name = try container.decodeIfPresent(
            String.self,
            forKey: .name
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        host = Self.normalizedHost(
            try container.decode(
                String.self,
                forKey: .host
            )
        )

        port = try container.decodeIfPresent(
            Int.self,
            forKey: .port
        ) ?? 22

        username = try container.decodeIfPresent(
            String.self,
            forKey: .username
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Backward-compatible migration for already-saved Device JSON.
        let decodedWebHost = try container.decodeIfPresent(
            String.self,
            forKey: .webHost
        ) ?? host

        webHost = Self.normalizedHost(decodedWebHost)

        webPort = try container.decodeIfPresent(
            Int.self,
            forKey: .webPort
        ) ?? 443

        webUsesHTTPS = try container.decodeIfPresent(
            Bool.self,
            forKey: .webUsesHTTPS
        ) ?? true

        let decodedHeartbeatDevice = try container.decodeIfPresent(
            String.self,
            forKey: .heartbeatDevice
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines)

        // Existing files do not contain heartbeatDevice. Falling back to name
        // keeps decoding compatible, but affected devices must be edited once
        // if their name is currently a hostname.
        if let decodedHeartbeatDevice,
           !decodedHeartbeatDevice.isEmpty {
            heartbeatDevice = decodedHeartbeatDevice
        } else {
            heartbeatDevice = name
        }

        lastConnected = try container.decodeIfPresent(
            Date.self,
            forKey: .lastConnected
        )

        lastSeen = try container.decodeIfPresent(
            Date.self,
            forKey: .lastSeen
        )
    }
}

extension Device {
    var lteHost: String {
        host
    }
}
*/
//
//  Device.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//

import Foundation

struct Device: Identifiable, Hashable, Codable {
    let id: UUID

    /// User-facing device name.
    var name: String

    // Native SSH endpoint. This must be a directly reachable SSH host/IP.
    var host: String
    var port: Int
    var username: String

    // HTTP/HTTPS endpoint used by camera, CGI, metrics, fan, and LTE requests.
    var webHost: String
    var webPort: Int
    var webUsesHTTPS: Bool

    /// Dedicated heartbeat API identifier.
    var heartbeatDevice: String

    /// Dialable MSISDN assigned to the EC25 SIM.
    ///
    /// This is optional so existing saved Device JSON remains compatible.
    var smsPhoneNumber: String?

    var lastConnected: Date?
    var lastSeen: Date?

    init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: Int = 22,
        username: String,
        webHost: String = "",
        webPort: Int = 443,
        webUsesHTTPS: Bool = true,
        heartbeatDevice: String = "",
        smsPhoneNumber: String? = nil,
        lastConnected: Date? = nil,
        lastSeen: Date? = nil
    ) {
        let normalizedName = name.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        let normalizedHeartbeatDevice = heartbeatDevice
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let normalizedSMSPhoneNumber = Self.normalizedPhoneNumber(
            smsPhoneNumber
        )

        self.id = id
        self.name = normalizedName
        self.host = Self.normalizedHost(host)
        self.port = port
        self.username = username.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        self.webHost = Self.normalizedHost(
            webHost.isEmpty ? host : webHost
        )
        self.webPort = webPort
        self.webUsesHTTPS = webUsesHTTPS

        self.heartbeatDevice = normalizedHeartbeatDevice.isEmpty
            ? normalizedName
            : normalizedHeartbeatDevice

        self.smsPhoneNumber = normalizedSMSPhoneNumber
        self.lastConnected = lastConnected
        self.lastSeen = lastSeen

        print(
            "[Device] init " +
            "id=\(id) " +
            "name=\(self.name) " +
            "ssh=\(self.host):\(self.port) " +
            "web=\(self.webScheme)://\(self.webHost):\(self.webPort) " +
            "heartbeat=\(self.heartbeatDevice) " +
            "sms=\(Self.redactedPhoneNumber(self.smsPhoneNumber))"
        )
    }

    var sshEndpointDescription: String {
        "\(username)@\(host):\(port)"
    }

    var webScheme: String {
        webUsesHTTPS ? "https" : "http"
    }

    var webBaseURL: URL? {
        var components = URLComponents()
        components.scheme = webScheme
        components.host = webHost

        let defaultPort = webUsesHTTPS ? 443 : 80

        if webPort != defaultPort {
            components.port = webPort
        }

        return components.url
    }

    var requiredWebBaseURL: URL {
        guard let url = webBaseURL else {
            preconditionFailure(
                """
                [Device] Invalid web endpoint \
                host=\(webHost) \
                port=\(webPort) \
                https=\(webUsesHTTPS)
                """
            )
        }

        return url
    }

    var cgiBaseURL: URL {
        requiredWebBaseURL.appendingPathComponent(
            "cgi-bin",
            isDirectory: true
        )
    }

    var hlsBaseURL: URL {
        requiredWebBaseURL.appendingPathComponent(
            "hls",
            isDirectory: true
        )
    }

    var lanWebBaseURL: URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host

        guard let url = components.url else {
            preconditionFailure(
                "[Device] Invalid LAN host=\(host)"
            )
        }

        return url
    }

    var lanCGIBaseURL: URL {
        lanWebBaseURL.appendingPathComponent(
            "cgi-bin",
            isDirectory: true
        )
    }

    func webURL(
        path: String,
        queryItems: [URLQueryItem] = []
    ) -> URL? {
        guard let webBaseURL,
              var components = URLComponents(
                url: webBaseURL,
                resolvingAgainstBaseURL: false
              ) else {
            print(
                "[Device][WARN] webURL failed " +
                "device=\(name) path=\(path)"
            )
            return nil
        }

        components.path = path.hasPrefix("/")
            ? path
            : "/\(path)"

        components.queryItems = queryItems.isEmpty
            ? nil
            : queryItems

        let url = components.url

        print(
            "[Device] webURL " +
            "device=\(name) path=\(path) " +
            "resolved=\(url?.absoluteString ?? "nil")"
        )

        return url
    }

    private static func normalizedHost(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !trimmed.isEmpty else {
            return ""
        }

        if let components = URLComponents(string: trimmed),
           let parsedHost = components.host {
            return parsedHost
        }

        return trimmed
            .replacingOccurrences(
                of: "https://",
                with: "",
                options: [.caseInsensitive, .anchored]
            )
            .replacingOccurrences(
                of: "http://",
                with: "",
                options: [.caseInsensitive, .anchored]
            )
            .split(separator: "/", maxSplits: 1)
            .first
            .map(String.init) ?? trimmed
    }

    private static func normalizedPhoneNumber(
        _ rawValue: String?
    ) -> String? {
        guard let rawValue else {
            return nil
        }

        let allowed = CharacterSet(
            charactersIn: "+0123456789"
        )

        let normalized = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()

        guard !normalized.isEmpty else {
            return nil
        }

        let digits = normalized.filter(\.isNumber)

        if digits.count == 10 {
            return "+1\(digits)"
        }

        if digits.count == 11,
           digits.first == "1" {
            return "+\(digits)"
        }

        return normalized.hasPrefix("+")
            ? normalized
            : "+\(digits)"
    }

    private static func redactedPhoneNumber(
        _ value: String?
    ) -> String {
        guard let value else {
            return "not-configured"
        }

        let digits = value.filter(\.isNumber)

        guard digits.count >= 4 else {
            return "***"
        }

        return "***\(digits.suffix(4))"
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case host
        case port
        case username
        case webHost
        case webPort
        case webUsesHTTPS
        case heartbeatDevice
        case smsPhoneNumber
        case lastConnected
        case lastSeen
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        id = try container.decodeIfPresent(
            UUID.self,
            forKey: .id
        ) ?? UUID()

        name = try container.decodeIfPresent(
            String.self,
            forKey: .name
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        host = Self.normalizedHost(
            try container.decode(
                String.self,
                forKey: .host
            )
        )

        port = try container.decodeIfPresent(
            Int.self,
            forKey: .port
        ) ?? 22

        username = try container.decodeIfPresent(
            String.self,
            forKey: .username
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let decodedWebHost = try container.decodeIfPresent(
            String.self,
            forKey: .webHost
        ) ?? host

        webHost = Self.normalizedHost(decodedWebHost)

        webPort = try container.decodeIfPresent(
            Int.self,
            forKey: .webPort
        ) ?? 443

        webUsesHTTPS = try container.decodeIfPresent(
            Bool.self,
            forKey: .webUsesHTTPS
        ) ?? true

        let decodedHeartbeatDevice = try container.decodeIfPresent(
            String.self,
            forKey: .heartbeatDevice
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines)

        if let decodedHeartbeatDevice,
           !decodedHeartbeatDevice.isEmpty {
            heartbeatDevice = decodedHeartbeatDevice
        } else {
            heartbeatDevice = name
        }

        smsPhoneNumber = Self.normalizedPhoneNumber(
            try container.decodeIfPresent(
                String.self,
                forKey: .smsPhoneNumber
            )
        )

        lastConnected = try container.decodeIfPresent(
            Date.self,
            forKey: .lastConnected
        )

        lastSeen = try container.decodeIfPresent(
            Date.self,
            forKey: .lastSeen
        )

        print(
            "[Device] decoded " +
            "id=\(id) name=\(name) " +
            "sms=\(Self.redactedPhoneNumber(smsPhoneNumber))"
        )
    }
}

extension Device {
    var lteHost: String {
        host
    }
}

