//
//  AuthenticatedCGITransportError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  AuthenticatedCGITransport.swift
//  SSHSwiftUIDemo
//
//  Authenticated HTTPS CGI transport.
//

import Foundation
import OSLog

enum AuthenticatedCGITransportError: LocalizedError {
    case invalidResponse(URL)
    case missingPiSecret([String])
    case httpStatus(Int, URL, String)
    case emptyBody(URL)

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let url):
            return "Non-HTTP response from \(url.absoluteString)"
        case .missingPiSecret(let accounts):
            return "No Pi secret found. Checked: \(accounts.joined(separator: ", "))"
        case .httpStatus(let code, let url, let body):
            return "HTTP \(code) from \(url.absoluteString). Body: \(body)"
        case .emptyBody(let url):
            return "Empty response from \(url.absoluteString)"
        }
    }
}

struct AuthenticatedCGIResponse {
    let data: Data
    let rawBody: String
    let response: HTTPURLResponse
    let elapsed: TimeInterval
}

struct AuthenticatedCGITransport {
    let device: Device
    let session: URLSession

    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "AuthenticatedCGITransport"
    )

    init(device: Device, session: URLSession = .shared) {
        self.device = device
        self.session = session
    }

    func get(
        url: URL,
        timeout: TimeInterval
    ) async throws -> AuthenticatedCGIResponse {
        let requestID = UUID().uuidString
        let accounts = piSecretAccounts()
        let secret = try loadPiSecret(accounts: accounts)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue(secret, forHTTPHeaderField: "x-pi-secret")

        let started = Date()

        print("""
        [Cloudflared][HTTPS][Request]
          id=\(requestID)
          url=\(url.absoluteString)
          timeout=\(timeout)
          secretAccountCandidates=\(accounts.joined(separator: ","))
          secretLength=\(secret.count)
        """)

        do {
            let (data, response) = try await session.data(for: request)
            let elapsed = Date().timeIntervalSince(started)

            guard let http = response as? HTTPURLResponse else {
                throw AuthenticatedCGITransportError.invalidResponse(url)
            }

            let raw = String(decoding: data, as: UTF8.self)
            let head = String(raw.prefix(1_400))

            print("""
            [Cloudflared][HTTPS][Response]
              id=\(requestID)
              status=\(http.statusCode)
              elapsed=\(String(format: "%.3f", elapsed))s
              bytes=\(data.count)
              contentType=\(http.value(forHTTPHeaderField: "Content-Type") ?? "<missing>")
              finalURL=\(http.url?.absoluteString ?? url.absoluteString)
              bodyHead=\(head)
            """)

            guard (200..<300).contains(http.statusCode) else {
                throw AuthenticatedCGITransportError.httpStatus(
                    http.statusCode,
                    url,
                    head
                )
            }

            guard !data.isEmpty else {
                throw AuthenticatedCGITransportError.emptyBody(url)
            }

            return AuthenticatedCGIResponse(
                data: data,
                rawBody: raw,
                response: http,
                elapsed: elapsed
            )
        } catch {
            let elapsed = Date().timeIntervalSince(started)
            log.error(
                "[Cloudflared][HTTPS] id=\(requestID, privacy: .public) failed after \(elapsed, privacy: .public)s: \(error.localizedDescription, privacy: .public)"
            )
            throw error
        }
    }

    private func loadPiSecret(accounts: [String]) throws -> String {
        for account in accounts {
            do {
                if let value = try KeychainService.password(account: account)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty {
                    print(
                        "[Cloudflared][HTTPS][Keychain] resolved Pi secret account=\(account)"
                    )
                    return value
                }
            } catch {
                print(
                    "[Cloudflared][HTTPS][Keychain] failed account=\(account) error=\(error.localizedDescription)"
                )
            }
        }

        throw AuthenticatedCGITransportError.missingPiSecret(accounts)
    }

    private func piSecretAccounts() -> [String] {
        let remoteHost = "remote.hairpi.org"
        let deviceHost = normalizedHost(device.host)

        var accounts = [
            "x-pi-secret@\(remoteHost)",
            "pi-secret@\(remoteHost)",
            "x-pi-secret@\(deviceHost)",
            "pi-secret@\(deviceHost)"
        ]

        var seen = Set<String>()
        accounts = accounts.filter { seen.insert($0).inserted }
        return accounts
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
