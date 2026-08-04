//
//  RPIInfoSnapshot.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/17/26.
//


import Combine
import Foundation

// MARK: - API Models

struct RPIInfoSnapshot: Decodable, Sendable {
    let success: Bool
    let schemaVersion: Int
    let generatedAt: String
    let error: String?
    let general: [RPIInfoField]
    let cpu: RPIInfoCPU
    let ram: [RPIInfoField]
    let fileSystems: [RPIInfoFileSystem]
    let network: [RPIInfoNetworkInterface]
}

struct RPIInfoField: Decodable, Hashable, Sendable {
    let label: String
    let value: String
}

struct RPIInfoCPU: Decodable, Sendable {
    let details: [RPIInfoField]
    let vulnerabilities: [RPIInfoField]
    let temperatureC: Double?
}

struct RPIInfoFileSystem: Decodable, Hashable, Sendable {
    let name: String
    let fields: [RPIInfoField]
}

struct RPIInfoNetworkInterface: Decodable, Hashable, Sendable {
    let name: String
    let fields: [RPIInfoField]
}

// MARK: - Transport

protocol RPIInfoFetching {
    func fetch(from endpoint: URL) async throws -> RPIInfoSnapshot
}

enum RPIInfoClientError: LocalizedError {
    case invalidResponse
    case httpStatus(code: Int, bodyPreview: String)
    case emptyResponse
    case server(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The Raspberry Pi returned a non-HTTP response."
        case .httpStatus(let code, let bodyPreview):
            if bodyPreview.isEmpty {
                return "The Raspberry Pi returned HTTP \(code)."
            }
            return "The Raspberry Pi returned HTTP \(code): \(bodyPreview)"
        case .emptyResponse:
            return "The Raspberry Pi returned an empty response."
        case .server(let message):
            return message
        case .decoding(let message):
            return "The Raspberry Pi info response could not be decoded: \(message)"
        }
    }
}

struct URLSessionRPIInfoClient: RPIInfoFetching {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(from endpoint: URL) async throws -> RPIInfoSnapshot {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        print("[RPIInfo][HTTP] GET \(endpoint.absoluteString)")
        let startedAt = Date()

        let (data, response) = try await session.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            print("[RPIInfo][HTTP][ERROR] non-HTTP response")
            throw RPIInfoClientError.invalidResponse
        }

        let elapsed = Date().timeIntervalSince(startedAt)
        let elapsedText = String(format: "%.3f", elapsed)

        print(
            "[RPIInfo][HTTP] status=\(http.statusCode) bytes=\(data.count) " +
            "elapsed=\(elapsedText)s"
        )

        guard (200..<300).contains(http.statusCode) else {
            let preview = Self.bodyPreview(from: data)
            print("[RPIInfo][HTTP][ERROR] status=\(http.statusCode) body=\(preview)")
            throw RPIInfoClientError.httpStatus(
                code: http.statusCode,
                bodyPreview: preview
            )
        }

        guard !data.isEmpty else {
            print("[RPIInfo][HTTP][ERROR] empty response")
            throw RPIInfoClientError.emptyResponse
        }

        do {
            let snapshot = try JSONDecoder().decode(RPIInfoSnapshot.self, from: data)
            guard snapshot.success else {
                let message = snapshot.error ?? "The Raspberry Pi reported an unknown error."
                print("[RPIInfo][HTTP][ERROR] CGI success=false message=\(message)")
                throw RPIInfoClientError.server(message)
            }

            print(
                "[RPIInfo][HTTP] decoded schema=\(snapshot.schemaVersion) " +
                "general=\(snapshot.general.count) cpu=\(snapshot.cpu.details.count) " +
                "vulnerabilities=\(snapshot.cpu.vulnerabilities.count) " +
                "filesystems=\(snapshot.fileSystems.count) interfaces=\(snapshot.network.count)"
            )
            return snapshot
        } catch let error as RPIInfoClientError {
            throw error
        } catch {
            let preview = Self.bodyPreview(from: data)
            print("[RPIInfo][HTTP][ERROR] decode=\(error) body=\(preview)")
            throw RPIInfoClientError.decoding(error.localizedDescription)
        }
    }

    private static func bodyPreview(from data: Data) -> String {
        let text = String(decoding: data.prefix(512), as: UTF8.self)
        return text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - View Model

@MainActor
final class RPIInfoViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var snapshot: RPIInfoSnapshot?
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var lastRefresh: Date?

    let device: Device
    let endpoint: URL

    private let client: any RPIInfoFetching
    private var requestGeneration = 0

    init(
        device: Device,
        client: any RPIInfoFetching = URLSessionRPIInfoClient()
    ) {
        self.device = device
        self.client = client

        var components = URLComponents()
        components.scheme = "http"
        components.host = device.host
        components.path = "/cgi-bin/rpi_info.cgi"

        guard let url = components.url else {
            preconditionFailure("Unable to construct Raspberry Pi info URL for host: \(device.host)")
        }

        self.endpoint = url
        print("[RPIInfo][VM] init device=\(device.id) endpoint=\(url.absoluteString)")
    }

    var isLoading: Bool {
        state == .loading
    }

    var errorMessage: String? {
        guard case .failed(let message) = state else { return nil }
        return message
    }

    var cpuFields: [RPIInfoField] {
        guard let snapshot else { return [] }

        var fields = snapshot.cpu.details
        if let temperatureC = snapshot.cpu.temperatureC {
            fields.append(
                RPIInfoField(
                    label: "CPU Temperature",
                    value: String(format: "%.2f Â°C", temperatureC)
                )
            )
        }
        return fields
    }

    var shareText: String {
        guard let snapshot else {
            return "Raspberry Pi Info â \(device.name.isEmpty ? device.host : device.name)"
        }

        var lines: [String] = []
        lines.append("Raspberry Pi Info")
        lines.append("Device: \(device.name.isEmpty ? device.host : device.name)")
        lines.append("Endpoint: \(endpoint.absoluteString)")
        lines.append("Generated: \(snapshot.generatedAt)")

        appendSection("GENERAL INFO", fields: snapshot.general, to: &lines)
        appendSection("CPU", fields: cpuFields, to: &lines)
        appendSection("CPU VULNERABILITIES", fields: snapshot.cpu.vulnerabilities, to: &lines)
        appendSection("RAM", fields: snapshot.ram, to: &lines)

        for fileSystem in snapshot.fileSystems {
            appendSection("FILE SYSTEM â \(fileSystem.name)", fields: fileSystem.fields, to: &lines)
        }

        for interface in snapshot.network {
            appendSection("NETWORK â \(interface.name)", fields: interface.fields, to: &lines)
        }

        return lines.joined(separator: "\n")
    }

    func loadIfNeeded() async {
        guard snapshot == nil, !isLoading else { return }
        await refresh()
    }

    func refresh() async {
        requestGeneration += 1
        let generation = requestGeneration

        state = .loading
        print("[RPIInfo][VM] refresh begin generation=\(generation)")

        do {
            let newSnapshot = try await client.fetch(from: endpoint)
            try Task.checkCancellation()

            guard generation == requestGeneration else {
                print("[RPIInfo][VM] discarded stale response generation=\(generation)")
                return
            }

            snapshot = newSnapshot
            lastRefresh = Date()
            state = .loaded
            print("[RPIInfo][VM] refresh success generation=\(generation)")
        } catch is CancellationError {
            print("[RPIInfo][VM] refresh cancelled generation=\(generation)")
        } catch {
            guard generation == requestGeneration else { return }

            let message = error.localizedDescription
            state = .failed(message)
            print("[RPIInfo][VM][ERROR] refresh failed generation=\(generation) error=\(error)")
        }
    }

    private func appendSection(
        _ title: String,
        fields: [RPIInfoField],
        to lines: inout [String]
    ) {
        guard !fields.isEmpty else { return }
        lines.append("")
        lines.append(title)
        for field in fields {
            lines.append("\(field.label): \(field.value)")
        }
    }
}
