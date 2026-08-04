//
//  CloudflaredInspectorSource.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  CloudflaredInspectorTransport.swift
//  SSHSwiftUIDemo
//
//  HTTPS-first inspector transport with SSH fallback.
//

import Foundation
import OSLog

enum CloudflaredInspectorSource: Equatable {
    case remoteHTTPS(URL)
    case ssh(host: String, port: Int, username: String)

    var displayName: String {
        switch self {
        case .remoteHTTPS(let url):
            return "Remote CGI · \(url.absoluteString)"
        case .ssh(let host, let port, let username):
            return "SSH · \(username)@\(host):\(port)"
        }
    }
}

struct CloudflaredInspectorFetchResult {
    let payload: CloudflaredInspectorPayload
    let rawBody: String
    let source: CloudflaredInspectorSource
}

enum CloudflaredInspectorTransportError: LocalizedError {
    case allTransportsFailed(https: String, ssh: String)
    case invalidSSHOutput(String)
    case sshCommandFailed(Int, String)

    var errorDescription: String? {
        switch self {
        case .allTransportsFailed(let https, let ssh):
            return "Remote CGI failed: \(https) | SSH failed: \(ssh)"
        case .invalidSSHOutput(let head):
            return "SSH command returned no JSON object. Output: \(head)"
        case .sshCommandFailed(let status, let stderr):
            return "SSH inspector command exited \(status): \(stderr)"
        }
    }
}

actor CloudflaredInspectorTransport {
    private let device: Device
    private let remoteBaseURL: URL
    private let httpsTransport: AuthenticatedCGITransport
    private let sshExecutor: SSHCommandExecutor

    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "CloudflaredInspectorTransport"
    )

    init(
        device: Device,
        remoteBaseURL: URL,
        session: URLSession = .shared,
        sshExecutor: SSHCommandExecutor = SSHCommandExecutor()
    ) {
        self.device = device
        self.remoteBaseURL = remoteBaseURL
        self.httpsTransport = AuthenticatedCGITransport(
            device: device,
            session: session
        )
        self.sshExecutor = sshExecutor
    }

    func fetchInspector() async throws -> CloudflaredInspectorFetchResult {
        var httpsFailure = "not attempted"

        do {
            return try await fetchInspectorOverHTTPS()
        } catch {
            httpsFailure = error.localizedDescription
            print(
                "[Cloudflared][Fallback] remote CGI failed; trying SSH. error=\(httpsFailure)"
            )
        }

        do {
            return try await fetchInspectorOverSSH()
        } catch {
            let sshFailure = error.localizedDescription

            log.error(
                "[Cloudflared][Fallback] all transports failed https=\(httpsFailure, privacy: .public) ssh=\(sshFailure, privacy: .public)"
            )

            throw CloudflaredInspectorTransportError.allTransportsFailed(
                https: httpsFailure,
                ssh: sshFailure
            )
        }
    }

    func fetchTunnelInfo() async throws -> (
        TunnelInfoResponse,
        String,
        CloudflaredInspectorSource
    ) {
        let url = remoteBaseURL.appendingPathComponent("tunnel_info.cgi")
        let response = try await httpsTransport.get(
            url: url,
            timeout: 10
        )

        let decoded = try CloudflaredInspectorDecoder.decodeTunnelInfo(
            response.data
        )

        return (
            decoded,
            response.rawBody,
            .remoteHTTPS(remoteBaseURL)
        )
    }

    private func fetchInspectorOverHTTPS() async throws
        -> CloudflaredInspectorFetchResult {
        let url = remoteBaseURL.appendingPathComponent(
            "cloudflared_inspector.cgi"
        )

        let response = try await httpsTransport.get(
            url: url,
            timeout: 12
        )

        let payload = try CloudflaredInspectorDecoder.decode(
            response.data
        )

        return CloudflaredInspectorFetchResult(
            payload: payload,
            rawBody: response.rawBody,
            source: .remoteHTTPS(remoteBaseURL)
        )
    }

    private func fetchInspectorOverSSH() async throws
        -> CloudflaredInspectorFetchResult {
        let command = """
        if sudo -n test -x /usr/lib/cgi-bin/cloudflared_inspector.cgi 2>/dev/null; then
            sudo -n /usr/lib/cgi-bin/cloudflared_inspector.cgi
        elif test -x /usr/lib/cgi-bin/cloudflared_inspector.cgi; then
            /usr/lib/cgi-bin/cloudflared_inspector.cgi
        else
            printf '{"ok":false,"error":"inspector_not_executable","detail":"Missing executable /usr/lib/cgi-bin/cloudflared_inspector.cgi","tunnels":[],"connections":[],"summary":{"tunnel_count":0,"active_connectors":0,"colos":[],"origin_ips":[]}}\\n'
            exit 126
        fi
        """

        let result = try await sshExecutor.execute(
            device: device,
            command: command,
            timeout: 15
        )

        let stdout = String(decoding: result.stdout, as: UTF8.self)
        let stderr = String(decoding: result.stderr, as: UTF8.self)

        guard result.exitStatus == 0 || result.exitStatus == 126 else {
            throw CloudflaredInspectorTransportError.sshCommandFailed(
                result.exitStatus,
                String(stderr.prefix(1_400))
            )
        }

        let jsonData = try extractJSONObject(from: stdout)
        let rawJSON = String(decoding: jsonData, as: UTF8.self)
        let payload = try CloudflaredInspectorDecoder.decode(jsonData)

        return CloudflaredInspectorFetchResult(
            payload: payload,
            rawBody: rawJSON,
            source: .ssh(
                host: normalizedHost(device.host),
                port: device.port,
                username: device.username
            )
        )
    }

    private func extractJSONObject(from output: String) throws -> Data {
        guard let start = output.firstIndex(of: "{"),
              let end = output.lastIndex(of: "}"),
              start <= end else {
            throw CloudflaredInspectorTransportError.invalidSSHOutput(
                String(output.prefix(1_400))
            )
        }

        let json = String(output[start...end])
        return Data(json.utf8)
    }

    private func normalizedHost(_ value: String) -> String {
        if let url = URL(string: value), let host = url.host {
            return host
        }

        return value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

enum CloudflaredRemoteEndpoint {
    static let baseCGIURL = URL(
        string: "https://remote.hairpi.org/cgi-bin"
    )!
}
