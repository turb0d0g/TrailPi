//
//  CameraPiDiagnostics.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//


//
//  CameraPiDiagnosticsClient.swift
//  SSHSwiftUIDemo
//
//  Read-only client for /cgi-bin/camera_diagnostics.cgi.
//  Uses the existing RemoteOrSSHCGITransport and therefore the existing
//  X-Pi-Secret handling and LAN/tunnel/SSH fallback.
//

import Foundation

struct CameraPiDiagnostics: Decodable, Sendable {
    struct CommandResult: Decodable, Sendable {
        let ok: Bool?
        let exitCode: Int?
        let stdout: String?
        let stderr: String?
        let durationMs: Double?
    }

    struct PathStatus: Decodable, Identifiable, Sendable {
        let path: String
        let exists: Bool
        let type: String?
        let size: Int?
        let modifiedAt: String?
        let ageSeconds: Double?
        let owner: String?
        let group: String?
        let mode: String?
        let target: String?

        var id: String { path }
    }

    struct Segment: Decodable, Identifiable, Sendable {
        let path: String
        let name: String
        let size: Int?
        let modifiedAt: String?
        let ageSeconds: Double?
        let sequence: Int?

        var id: String { path }
    }

    struct Playlist: Decodable, Sendable {
        let path: String
        let exists: Bool
        let size: Int?
        let modifiedAt: String?
        let ageSeconds: Double?
        let mediaSequence: Int?
        let targetDuration: Double?
        let segmentCount: Int?
        let latestSegment: String?
        let latestSegmentExists: Bool?
        let hasEndList: Bool?
        let body: String?
        let errors: [String]?
    }

    struct ProcessInfo: Decodable, Identifiable, Sendable {
        let pid: Int
        let ppid: Int?
        let user: String?
        let state: String?
        let elapsedSeconds: Int?
        let cpuPercent: Double?
        let memoryPercent: Double?
        let command: String?

        var id: Int { pid }
    }

    struct LogTail: Decodable, Identifiable, Sendable {
        let path: String
        let exists: Bool
        let size: Int?
        let modifiedAt: String?
        let ageSeconds: Double?
        let lines: [String]
        let error: String?

        var id: String { path }
    }

    struct Check: Decodable, Identifiable, Sendable {
        let id: String
        let ok: Bool
        let severity: String?
        let summary: String
        let repairHint: String?
    }

    let ok: Bool
    let schemaVersion: Int?
    let diagnosticMode: String?
    let generatedAt: String?
    let hostname: String?
    let processes: [ProcessInfo]
    let processCommands: [CommandResult]?
    let fifoAndLockPaths: [PathStatus]
    let playlist: Playlist?
    let segments: [Segment]
    let logs: [LogTail]
    let checks: [Check]
    let systemd: [String: CommandResult]?
    let apache: CommandResult?
    let disk: CommandResult?
    let durationMs: Double?
    let errors: [String]?

    var failedChecks: [Check] {
        checks.filter { !$0.ok }
    }

    var cameraProcessCount: Int {
        processes.filter {
            let value = ($0.command ?? "").lowercased()
            return value.contains("rpicam") ||
                   value.contains("libcamera") ||
                   value.contains("ffmpeg")
        }.count
    }

    var latestSegmentAge: Double? {
        segments.first?.ageSeconds
    }
}

extension CameraCGI {
    static func cameraDiagnostics(
        device: Device,
        timeout: TimeInterval = 30
    ) async throws -> CameraPiDiagnostics {
        let transport = RemoteOrSSHCGITransport(device: device)
        let started = ContinuousClock.now

        let response = try await transport.request(
            cgiName: "camera_diagnostics.cgi",
            timeout: timeout
        )

        do {
            let value = try JSONDecoder().decode(
                CameraPiDiagnostics.self,
                from: response.data
            )

            print(
                "[CameraCGI][Diagnostics][Success] " +
                "source=\(response.source.description) " +
                "checks=\(value.checks.count) " +
                "failed=\(value.failedChecks.count) " +
                "processes=\(value.processes.count) " +
                "elapsed=\(started.duration(to: .now))"
            )

            return value
        } catch {
            print(
                "[CameraCGI][Diagnostics][DecodeFailure] " +
                "source=\(response.source.description) " +
                "error=\(error.localizedDescription) " +
                "body=\(response.rawBody.prefix(4_000))"
            )

            throw CameraCGIError.malformedResponse(
                endpoint: "camera_diagnostics.cgi",
                body: String(response.rawBody.prefix(1_500))
            )
        }
    }
}
