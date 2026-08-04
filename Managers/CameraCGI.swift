//
//  CameraCGI.swift
//  SSHSwiftUIDemo
//
//  Lightweight client for Pi-side CGI endpoints controlling libcamera/HLS.
//  Uses async/await with robust logging and short, bounded timeouts.
//
//  Updated: 2025-12-24
//

//
//  CameraCGI.swift
//  SSHSwiftUIDemo
//
//  Pi-side CGI client for libcamera/HLS control.
//  LAN and configured tunnel endpoints are generated dynamically from Device.
//

//
//  CameraCGI.swift
//  SSHSwiftUIDemo
//
//  Production HLS CGI client.
//  Handles slow CGI completion, `start_in_progress`, transport timeouts after
//  partial responses, and validates the actual HLS playlist before reporting success.
//

//
//  CameraCGI.swift
//  SSHSwiftUIDemo
//
//  Authenticated camera CGI transport.
//
//  Keychain convention:
//      account = "x-pi-secret@<normalized-host>"
//
//  Examples:
//      x-pi-secret@remote.hairpi.org
//      x-pi-secret@192.168.1.148
//
//  The secret is sent only in the X-Pi-Secret request header and is never logged.
//  iOS 16+
//

//
//  CameraCGI.swift
//  SSHSwiftUIDemo
//
//  Authenticated remote CGI with SSH fallback for camera operations.
//

import Foundation
import UIKit

enum CameraCGIError: LocalizedError {
    case malformedResponse(endpoint: String, body: String)
    case server(endpoint: String, message: String)
    case invalidImage(bytes: Int)
    case invalidRecordingName(String)
    case emptyRecording(String)

    var errorDescription: String? {
        switch self {
        case .malformedResponse(let endpoint, let body):
            return "\(endpoint) returned malformed JSON: \(body)"
        case .server(let endpoint, let message):
            return "\(endpoint): \(message)"
        case .invalidImage(let bytes):
            return "Snapshot response was not a valid image (\(bytes) bytes)."
        case .invalidRecordingName(let value):
            return "Invalid recording filename: \(value)"
        case .emptyRecording(let value):
            return "Downloaded recording is empty: \(value)"
        }
    }
}

struct CameraActionResponse: Decodable, Sendable {
    let ok: Bool?
    let status: String?
    let error: String?
    let message: String?
    let detail: String?
    let url: String?
    let file: String?
    let base: String?
    let bytes: Int?
    let stopped: Bool?

    private enum CodingKeys: String, CodingKey {
        case ok
        case status
        case error
        case message
        case detail
        case url
        case file
        case bytes
        case stopped
        case base
        case filename
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        file =
            try c.decodeIfPresent(String.self, forKey: .file)
            ?? c.decodeIfPresent(String.self, forKey: .filename)
        base = try c.decodeIfPresent(String.self, forKey: .base)
        bytes = try c.decodeIfPresent(Int.self, forKey: .bytes)
        stopped = try c.decodeIfPresent(Bool.self, forKey: .stopped)
    }
    
    var serverSucceeded: Bool {
        if ok == false { return false }
        if status?.lowercased() == "error" { return false }
        return true
    }

    var failureMessage: String {
        error ?? message ?? detail ?? "Unknown camera server error"
    }
}

struct CameraRecordingResult: Sendable {
    let fileName: String
    let relativeURL: String?
    let bytes: Int?
    let transportDescription: String
}

enum CameraPreset: String, Codable, CaseIterable, Sendable {
    case day
    case night

    var title: String {
        rawValue.capitalized
    }

    var toggled: CameraPreset {
        self == .day ? .night : .day
    }
}

struct CameraHardwareState: Decodable, Sendable {
    let ok: Bool
    let preset: CameraPreset
    let brightPiIR: Bool
    let brightPiIntensity: Int
    let diagnostics: CameraHardwareDiagnostics

    private enum CodingKeys: String, CodingKey {
        case ok
        case preset
        case diagnostics
        case brightPiIR = "brightpi_ir"
        case brightPiIntensity = "brightpi_intensity"
    }
}

struct CameraHardwareDiagnostics: Decodable, Sendable {
    let timestamp: String
    let presetFile: String
    let i2cDevice: String
    let i2cBusPresent: Bool
    let brightPiDetected: Bool
    let ledRegister: Int?
    let gain: Int?
    let infraredChannelsOn: [Int]
    let whiteChannelsOn: [Int]
    let dimValues: [Int]
    let errors: [String]

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case gain
        case errors
        case presetFile = "preset_file"
        case i2cDevice = "i2c_device"
        case i2cBusPresent = "i2c_bus_present"
        case brightPiDetected = "brightpi_detected"
        case ledRegister = "led_register"
        case infraredChannelsOn = "infrared_channels_on"
        case whiteChannelsOn = "white_channels_on"
        case dimValues = "dim_values"
    }
}

struct CameraPresetResponse: Decodable, Sendable {
    let ok: Bool
    let preset: CameraPreset
}

struct BrightPiResponse: Decodable, Sendable {
    let ok: Bool
    let brightPiIR: Bool
    let brightPiIntensity: Int

    private enum CodingKeys: String, CodingKey {
        case ok
        case brightPiIR = "brightpi_ir"
        case brightPiIntensity = "brightpi_intensity"
    }
}

struct CameraCGI {
    static let remoteCGIBaseURL = CloudflaredRemoteEndpoint.baseCGIURL

    static func hardwareState(
        device: Device,
        timeout: TimeInterval = 10
    ) async throws -> CameraHardwareState {
        let response = try await hardwareRequest(
            device: device,
            cgi: "camera_hardware_state.cgi",
            method: "GET",
            timeout: timeout
        )

        return try decodeHardwareResponse(
            CameraHardwareState.self,
            endpoint: "camera_hardware_state.cgi",
            response: response
        )
    }

    static func setPreset(
        _ preset: CameraPreset,
        device: Device,
        timeout: TimeInterval = 10
    ) async throws -> CameraPreset {
        print(
            "[CameraCGI][Preset][Begin] " +
            "device=\(device.name) " +
            "host=\(device.host) " +
            "requested=\(preset.rawValue)"
        )

        let response = try await hardwareRequest(
            device: device,
            cgi: "camera_preset.cgi",
            method: "POST",
            form: [
                "preset": preset.rawValue
            ],
            timeout: timeout
        )

        let decoded = try decodeHardwareResponse(
            CameraPresetResponse.self,
            endpoint: "camera_preset.cgi",
            response: response
        )

        guard decoded.ok else {
            throw CameraCGIError.server(
                endpoint: "camera_preset.cgi",
                message: "The Pi did not confirm the preset change."
            )
        }

        print(
            "[CameraCGI][Preset][Success] " +
            "device=\(device.name) " +
            "confirmed=\(decoded.preset.rawValue)"
        )

        return decoded.preset
    }

    static func setBrightPiIR(
        enabled: Bool,
        intensity: Int,
        device: Device,
        timeout: TimeInterval = 10
    ) async throws -> BrightPiResponse {
        let clampedIntensity = min(max(intensity, 0), 100)

        print(
            "[CameraCGI][BrightPi][Begin] " +
            "device=\(device.name) " +
            "host=\(device.host) " +
            "enabled=\(enabled) " +
            "intensity=\(clampedIntensity)"
        )

        let response = try await hardwareRequest(
            device: device,
            cgi: "brightpi_ir.cgi",
            method: "POST",
            form: [
                "state": enabled ? "on" : "off",
                "intensity": String(clampedIntensity)
            ],
            timeout: timeout
        )

        let decoded = try decodeHardwareResponse(
            BrightPiResponse.self,
            endpoint: "brightpi_ir.cgi",
            response: response
        )

        guard decoded.ok else {
            throw CameraCGIError.server(
                endpoint: "brightpi_ir.cgi",
                message: "The Pi did not confirm the Bright Pi change."
            )
        }

        print(
            "[CameraCGI][BrightPi][Success] " +
            "device=\(device.name) " +
            "enabled=\(decoded.brightPiIR) " +
            "intensity=\(decoded.brightPiIntensity)"
        )

        return decoded
    }
    
    static func startStream(
        device: Device,
        timeout: TimeInterval = 24
    ) async throws -> CameraActionResponse {
        try await jsonRequest(
            device: device,
            cgi: "start_hls_stream.cgi",
            timeout: timeout
        ).value
    }

    static func stopStream(
        device: Device,
        timeout: TimeInterval = 12
    ) async throws {
        _ = try await jsonRequest(
            device: device,
            cgi: "stop_hls_stream.cgi",
            timeout: timeout
        )
    }

    static func snapshot(
        device: Device,
        timeout: TimeInterval = 20
    ) async throws -> UIImage {
        let transport = RemoteOrSSHCGITransport(device: device)
        let started = ContinuousClock.now

        let response = try await transport.request(
            cgiName: "snapshot_hls.cgi",
            timeout: timeout,
            acceptBinary: true
        )

        guard let image = UIImage(data: response.data) else {
            let body = String(
                decoding: response.data.prefix(1_200),
                as: UTF8.self
            )

            print(
                "[CameraCGI][Snapshot][DecodeFailure] source=\(response.source.description) bytes=\(response.data.count) body=\(body)"
            )

            throw CameraCGIError.invalidImage(
                bytes: response.data.count
            )
        }

        print(
            "[CameraCGI][Snapshot][Success] source=\(response.source.description) bytes=\(response.data.count) elapsed=\(started.duration(to: .now))"
        )

        return image
    }

    static func startRecording(
        device: Device,
        timeout: TimeInterval = 15
    ) async throws -> CameraActionResponse {
        let result = try await jsonRequest(
            device: device,
            cgi: "start_hls_record.cgi",
            timeout: timeout
        )

        print(
            "[CameraCGI][RecordStart] source=\(result.response.source.description) status=\(result.value.status ?? "nil") base=\(result.value.base ?? "nil") file=\(result.value.file ?? "nil")"
        )

        return result.value
    }

    static func stopRecording(
        device: Device,
        timeout: TimeInterval = 18
    ) async throws -> CameraRecordingResult {
        let result = try await jsonRequest(
            device: device,
            cgi: "stop_hls_record.cgi",
            timeout: timeout
        )

        guard let fileName = result.value.file,
              isSafeFileName(fileName) else {
            throw CameraCGIError.malformedResponse(
                endpoint: "stop_hls_record.cgi",
                body: result.response.rawBody
            )
        }

        print(
            "[CameraCGI][RecordStop] source=\(result.response.source.description) file=\(fileName) url=\(result.value.url ?? "nil") bytes=\(result.value.bytes.map(String.init) ?? "nil")"
        )

        return CameraRecordingResult(
            fileName: fileName,
            relativeURL: result.value.url,
            bytes: result.value.bytes,
            transportDescription: result.response.source.description
        )
    }

    static func downloadRecording(
        device: Device,
        result: CameraRecordingResult,
        timeout: TimeInterval = 90
    ) async throws -> URL {
        guard isSafeFileName(result.fileName) else {
            throw CameraCGIError.invalidRecordingName(
                result.fileName
            )
        }

        let transport = RemoteOrSSHCGITransport(device: device)
        let response = try await transport.request(
            cgiName: "download_hls_record.cgi",
            queryItems: [
                URLQueryItem(
                    name: "file",
                    value: result.fileName
                )
            ],
            timeout: timeout,
            acceptBinary: true
        )

        guard !response.data.isEmpty else {
            throw CameraCGIError.emptyRecording(
                result.fileName
            )
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")

        try response.data.write(
            to: destination,
            options: Data.WritingOptions.atomic
        )

        let size = try destination.resourceValues(
            forKeys: [.fileSizeKey]
        ).fileSize ?? 0

        guard size > 0 else {
            try? FileManager.default.removeItem(
                at: destination
            )
            throw CameraCGIError.emptyRecording(
                result.fileName
            )
        }

        print(
            "[CameraCGI][RecordDownload][Success] source=\(response.source.description) file=\(result.fileName) bytes=\(size) temporaryURL=\(destination.path)"
        )

        return destination
    }

    static func candidateHLSURLs(
        for device: Device
    ) -> [URL] {
        var candidates: [URL] = []
        var seen = Set<String>()

        func appendCandidate(_ url: URL?) {
            guard let url else {
                return
            }

            let key = url.absoluteString

            guard seen.insert(key).inserted else {
                return
            }

            candidates.append(url)

            print(
                "[CameraCGI][HLSCandidate] " +
                "index=\(candidates.count - 1) " +
                "url=\(url.absoluteString)"
            )
        }

        let normalizedHost = normalizeHost(device.host)

        /*
         Prefer the device's directly reachable LAN address first.

         This avoids selecting the Cloudflare HLS URL merely because the
         playlist endpoint returns HTTP 200. On the local network, the LAN
         stream has lower latency and avoids tunnel/proxy HLS behavior.
         */
        if !normalizedHost.isEmpty {
            var localComponents = URLComponents()

            localComponents.scheme = "http"
            localComponents.host = normalizedHost
            localComponents.path = "/hls/stream.m3u8"

            appendCandidate(localComponents.url)
        }

        /*
         Add the tunnel-backed HLS URL as the fallback.

         remoteCGIBaseURL is expected to resemble:

             https://remote.hairpi.org/cgi-bin/

         Removing the final CGI path component produces:

             https://remote.hairpi.org/

         The HLS path is then appended without carrying `/cgi-bin`.
         */
        var remoteRoot = remoteCGIBaseURL

        if remoteRoot.lastPathComponent.lowercased() == "cgi-bin" {
            remoteRoot.deleteLastPathComponent()
        }

        appendCandidate(
            remoteRoot
                .appendingPathComponent("hls", isDirectory: true)
                .appendingPathComponent("stream.m3u8", isDirectory: false)
        )

        print(
            "[CameraCGI][HLSCandidates] " +
            "device=\(device.name) " +
            "host=\(device.host) " +
            "count=\(candidates.count) " +
            "ordered=\(candidates.map(\.absoluteString))"
        )

        return candidates
    }

    private static func hardwareRequest(
        device: Device,
        cgi: String,
        method: String,
        form: [String: String]? = nil,
        timeout: TimeInterval
    ) async throws -> RemoteOrSSHResponse {
        let transport = RemoteOrSSHCGITransport(device: device)
        let started = ContinuousClock.now

        let queryItems: [URLQueryItem]

        if method == "POST", let form {
            /*
             RemoteOrSSHCGITransport currently exposes queryItems but not a
             request-body API. The CGI scripts below are therefore updated to
             accept authenticated query parameters as well as form-encoded POST.

             This remains completely independent from HLS and camera processes.
             */
            queryItems = form
                .sorted { $0.key < $1.key }
                .map {
                    URLQueryItem(
                        name: $0.key,
                        value: $0.value
                    )
                }
        } else {
            queryItems = []
        }

        let response = try await transport.request(
            cgiName: cgi,
            queryItems: queryItems,
            timeout: timeout
        )

        print(
            "[CameraCGI][Hardware][Response] " +
            "endpoint=\(cgi) " +
            "source=\(response.source.description) " +
            "bytes=\(response.data.count) " +
            "elapsed=\(started.duration(to: .now))"
        )

        return response
    }

    private static func decodeHardwareResponse<T: Decodable>(
        _ type: T.Type,
        endpoint: String,
        response: RemoteOrSSHResponse
    ) throws -> T {
        do {
            return try JSONDecoder().decode(
                type,
                from: response.data
            )
        } catch {
            print(
                "[CameraCGI][Hardware][DecodeFailure] " +
                "endpoint=\(endpoint) " +
                "source=\(response.source.description) " +
                "error=\(error.localizedDescription) " +
                "body=\(response.rawBody.prefix(2_000))"
            )

            throw CameraCGIError.malformedResponse(
                endpoint: endpoint,
                body: String(response.rawBody.prefix(1_200))
            )
        }
    }
    
    private static func jsonRequest(
        device: Device,
        cgi: String,
        timeout: TimeInterval
    ) async throws -> (
        value: CameraActionResponse,
        response: RemoteOrSSHResponse
    ) {
        let transport = RemoteOrSSHCGITransport(
            device: device
        )
        let started = ContinuousClock.now

        let response = try await transport.request(
            cgiName: cgi,
            timeout: timeout
        )

        let value: CameraActionResponse
        do {
            value = try JSONDecoder().decode(
                CameraActionResponse.self,
                from: response.data
            )
        } catch {
            print(
                "[CameraCGI][JSON][DecodeFailure] endpoint=\(cgi) source=\(response.source.description) error=\(error.localizedDescription) body=\(response.rawBody.prefix(2_000))"
            )

            throw CameraCGIError.malformedResponse(
                endpoint: cgi,
                body: String(response.rawBody.prefix(1_200))
            )
        }

        guard value.serverSucceeded else {
            throw CameraCGIError.server(
                endpoint: cgi,
                message: value.failureMessage
            )
        }

        print(
            "[CameraCGI][JSON][Success] endpoint=\(cgi) source=\(response.source.description) elapsed=\(started.duration(to: .now)) body=\(response.rawBody.prefix(1_400))"
        )

        return (value, response)
    }

    private static func isSafeFileName(
        _ value: String
    ) -> Bool {
        !value.isEmpty &&
        value == (value as NSString).lastPathComponent &&
        !value.contains("/") &&
        !value.contains("\\") &&
        value.lowercased().hasSuffix(".mp4")
    }

    private static func normalizeHost(
        _ value: String
    ) -> String {
        if let parsed = URL(string: value),
           let host = parsed.host {
            return host
        }

        return value
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .trimmingCharacters(
                in: CharacterSet(charactersIn: "/")
            )
    }
}

