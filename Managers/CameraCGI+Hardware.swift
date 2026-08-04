//
//  CameraCGI+Hardware.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//

//
//  CameraCGI+Hardware.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//
//  Hardware controls are isolated from snapshot, recording,
//  MP4 download, HLS startup, and HLS playback.
//

import Foundation

enum CameraHardwareCGIError: LocalizedError, Sendable {
    case endpointsNotConfigured

    var errorDescription: String? {
        switch self {
        case .endpointsNotConfigured:
            return """
            Camera hardware CGI endpoints are not configured. \
            Snapshot, recording, video download, and HLS streaming \
            remain unaffected.
            """
        }
    }
}

extension CameraCGI {
    static func hardwareState(
        host: String
    ) async throws -> CameraHardwareState {
        print(
            "[CameraCGI][Hardware][ERROR] " +
            "hardwareState unavailable host=\(host) reason=endpoints-not-configured"
        )

        throw CameraHardwareCGIError.endpointsNotConfigured
    }

    static func setPreset(
        host: String,
        preset: CameraPreset
    ) async throws -> CameraHardwareState {
        print(
            "[CameraCGI][Hardware][ERROR] " +
            "setPreset unavailable host=\(host) " +
            "preset=\(preset.rawValue) reason=endpoints-not-configured"
        )

        throw CameraHardwareCGIError.endpointsNotConfigured
    }

    static func setBrightPiIR(
        enabled: Bool,
        intensity: Int,
        host: String
    ) async throws -> CameraHardwareState {
        print(
            "[CameraCGI][Hardware][ERROR] " +
            "setBrightPiIR unavailable host=\(host) " +
            "enabled=\(enabled) intensity=\(intensity) " +
            "reason=endpoints-not-configured"
        )

        throw CameraHardwareCGIError.endpointsNotConfigured
    }
}
