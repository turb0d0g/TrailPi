//
//  RemoteOrSSHSource.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  RemoteOrSSHCGITransport.swift
//  SSHSwiftUIDemo
//
//  Generic authenticated HTTPS CGI first, SSH CGI execution fallback.
//

import Foundation

enum RemoteOrSSHSource: Equatable {
    case remote(URL)
    case ssh(String)

    var description: String {
        switch self {
        case .remote(let url):
            return "Remote CGI · \(url.absoluteString)"
        case .ssh(let value):
            return "SSH · \(value)"
        }
    }
}

struct RemoteOrSSHResponse {
    let data: Data
    let rawBody: String
    let source: RemoteOrSSHSource
    let httpResponse: HTTPURLResponse?
}

enum RemoteOrSSHCGITransportError: LocalizedError {
    case bothFailed(remote: String, ssh: String)
    case sshExit(Int, String)
    case invalidCGIOutput(String)

    var errorDescription: String? {
        switch self {
        case .bothFailed(let remote, let ssh):
            return "Remote CGI failed: \(remote) | SSH failed: \(ssh)"
        case .sshExit(let status, let stderr):
            return "SSH CGI exited \(status): \(stderr)"
        case .invalidCGIOutput(let head):
            return "SSH CGI output did not contain a valid body: \(head)"
        }
    }
}

actor RemoteOrSSHCGITransport {
    let device: Device
    let remoteBaseURL: URL

    private let https: AuthenticatedCGITransport
    private let ssh = SSHCommandExecutor()

    init(
        device: Device,
        remoteBaseURL: URL =
            CloudflaredRemoteEndpoint.baseCGIURL
    ) {
        self.device = device
        self.remoteBaseURL = remoteBaseURL
        self.https = AuthenticatedCGITransport(
            device: device
        )
    }

    func request(
        cgiName: String,
        queryItems: [URLQueryItem] = [],
        timeout: TimeInterval,
        acceptBinary: Bool = false
    ) async throws -> RemoteOrSSHResponse {
        var remoteFailure = "not attempted"

        do {
            var components = URLComponents(
                url: remoteBaseURL.appendingPathComponent(
                    cgiName
                ),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = queryItems.isEmpty
                ? nil
                : queryItems

            let response = try await https.get(
                url: components.url!,
                timeout: timeout
            )

            return RemoteOrSSHResponse(
                data: response.data,
                rawBody: response.rawBody,
                source: .remote(remoteBaseURL),
                httpResponse: response.response
            )
        } catch {
            remoteFailure = error.localizedDescription
            print(
                "[RemoteOrSSHCGI] remote failed endpoint=\(cgiName) error=\(remoteFailure); trying SSH"
            )
        }

        do {
            let command = makeSSHCommand(
                cgiName: cgiName,
                queryItems: queryItems
            )

            let result = try await ssh.execute(
                device: device,
                command: command,
                timeout: timeout + 5
            )

            guard result.exitStatus == 0 else {
                throw RemoteOrSSHCGITransportError.sshExit(
                    result.exitStatus,
                    String(
                        decoding: result.stderr.prefix(1400),
                        as: UTF8.self
                    )
                )
            }

            let body = try extractCGIBody(
                result.stdout,
                acceptBinary: acceptBinary
            )

            return RemoteOrSSHResponse(
                data: body,
                rawBody: acceptBinary
                    ? "<binary \(body.count) bytes>"
                    : String(decoding: body, as: UTF8.self),
                source: .ssh(
                    "\(device.username)@\(device.host):\(device.port)"
                ),
                httpResponse: nil
            )
        } catch {
            throw RemoteOrSSHCGITransportError.bothFailed(
                remote: remoteFailure,
                ssh: error.localizedDescription
            )
        }
    }

    private func makeSSHCommand(
        cgiName: String,
        queryItems: [URLQueryItem]
    ) -> String {
        let path = "/usr/lib/cgi-bin/\(shellQuote(cgiName))"
        let query = queryItems
            .map {
                "\($0.name)=\($0.value ?? "")"
            }
            .joined(separator: "&")

        let environment = query.isEmpty
            ? ""
            : "QUERY_STRING=\(shellQuote(query)) REQUEST_METHOD=GET "

        return """
        if sudo -n test -x \(path) 2>/dev/null; then
            \(environment)sudo -n \(path)
        elif test -x \(path); then
            \(environment)\(path)
        else
            printf 'Content-Type: application/json\\r\\n\\r\\n{"ok":false,"error":"cgi_not_executable","cgi":"\(cgiName)"}\\n'
            exit 126
        fi
        """
    }

    private func extractCGIBody(
        _ data: Data,
        acceptBinary: Bool
    ) throws -> Data {
        let crlf = Data([13, 10, 13, 10])
        let lf = Data([10, 10])

        if let range = data.range(of: crlf) {
            return Data(data[range.upperBound...])
        }

        if let range = data.range(of: lf) {
            return Data(data[range.upperBound...])
        }

        if acceptBinary, !data.isEmpty {
            return data
        }

        let text = String(decoding: data, as: UTF8.self)
        if let start = text.firstIndex(of: "{"),
           let end = text.lastIndex(of: "}") {
            return Data(text[start...end].utf8)
        }

        throw RemoteOrSSHCGITransportError.invalidCGIOutput(
            String(text.prefix(1400))
        )
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(
            of: "'",
            with: "'\"'\"'"
        ) + "'"
    }
}
