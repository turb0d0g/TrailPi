//
//  CameraStreamViewModel.swift
//  SSHSwiftUIDemo
//

//
//  CameraStreamViewModel.swift
//  SSHSwiftUIDemo
//

//
//  CameraStreamViewModel.swift
//  SSHSwiftUIDemo
//

//
//  CameraStreamViewModel.swift
//  SSHSwiftUIDemo
//

import Foundation
import AVFoundation
import SwiftUI
import UIKit
import OSLog
import Photos

@MainActor
final class CameraStreamViewModel: NSObject, ObservableObject {

    // MARK: - Types

    struct StatusMessage: Equatable {
        enum Level {
            case info
            case success
            case warning
            case error
        }

        let text: String
        let level: Level
    }

    enum Mode {
        case photo
        case video
    }

    private struct StopResponse: Decodable {
        let ok: Bool
        let file: String?
        let url: String?
        let error: String?
    }

    private enum ViewModelError: LocalizedError {
        case noHLSCandidates
        case jpegEncodingFailed
        case invalidStopResponse(String)
        case missingRecordingURL
        case invalidRecordingURL(String)
        case recordingDownloadHTTP(Int)

        var errorDescription: String? {
            switch self {
            case .noHLSCandidates:
                return "No HLS playlist endpoint is configured."
            case .jpegEncodingFailed:
                return "The captured image could not be encoded as JPEG."
            case .invalidStopResponse(let detail):
                return "The recording stop response was invalid: \(detail)"
            case .missingRecordingURL:
                return "The recording stop response did not include a file or URL."
            case .invalidRecordingURL(let value):
                return "The recording URL is invalid: \(value)"
            case .recordingDownloadHTTP(let statusCode):
                return "Recording download failed with HTTP \(statusCode)."
            }
        }
    }

    // MARK: - Public

    let device: Device

    var host: String { device.host }

    private var arcToken: ARCTracker.Token?

    @Published private(set) var player: AVPlayer?
    @Published private(set) var hlsURL: URL?
    @Published private(set) var activeCGIURL: URL?

    @Published var mode: Mode = .photo
    @Published var isRecording = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var status: StatusMessage?
    @Published private(set) var snapshotInFlight = false

    // MARK: - Private state

    private var itemStatusObserver: NSKeyValueObservation?
    private var timeObserver: Any?

    private var recordingStart: Date?
    private var recordingTicker: Task<Void, Never>?
    private var statusClearTask: Task<Void, Never>?

    private var appearTask: Task<Void, Never>?
    private var applyTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var startRecordTask: Task<Void, Never>?
    private var stopRecordTask: Task<Void, Never>?
    private var recordingOperationInFlight = false

    private let appearGate = LatestOnlyGate()
    private let applyGate = LatestOnlyGate()

    private let backpressure = Backpressure.heavy
    private let log = Logger(subsystem: "SSHSwiftUIDemo", category: "CameraStreamVM")

    // MARK: - Init

    init(device: Device) {
        self.device = device
        super.init()

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.arcToken = await ARCTracker.shared.registerToken(
                self,
                note: String(reflecting: type(of: self)),
                expectedLifetime: .transient
            )
        }

        log.debug(
            "[CameraStreamVM] init deviceID=\(device.id.uuidString, privacy: .public) lanHost=\(device.host, privacy: .public) webHost=\(device.webHost, privacy: .public)"
        )
    }

    convenience init(host: String) {
        self.init(
            device: Device(
                name: host,
                host: host,
                port: 22,
                username: "",
                webHost: host,
                webPort: 80,
                webUsesHTTPS: false
            )
        )
    }

    deinit {
        let token = arcToken
        let cameraHost = Self.cameraOriginString(for: device)

        print("[DEINIT] CameraStreamViewModel host=\(device.host)")
        print("[CameraStreamVM] deinit -> cancel tasks + best-effort stop stream")

        appearTask?.cancel()
        applyTask?.cancel()
        snapshotTask?.cancel()
        startRecordTask?.cancel()
        stopRecordTask?.cancel()
        recordingTicker?.cancel()
        statusClearTask?.cancel()

        if let token {
            Task {
                await ARCTracker.shared.unregister(token: token)
            }
        }

        Task.detached {
            let stopped = await CameraCGI.stopStream(host: cameraHost)
            print("[CameraStreamVM][DEINIT] stopStream host=\(cameraHost) success=\(stopped)")
        }
    }

    // MARK: - Lifecycle

    func appear(config: CameraStreamConfig) async {
        appearTask?.cancel()
        appearTask = Task { [weak self] in
            guard let self else { return }
            await self.appearGate.runLatest("camera.appear") {
                await self.appearLatest(config: config)
            }
        }
        await appearTask?.value
    }

    private func appearLatest(config: CameraStreamConfig) async {
        postStatus("Starting streamâ¦", level: .info, autoClear: 1.2)

        do {
            let response = try await CameraCGI.startStreamChecked(
                host: cameraOriginString,
                timeout: 12
            )
            activeCGIURL = response.url

            let playlist = try hlsPlaylistURL()
            try Task.checkCancellation()

            hlsURL = playlist
            resetPlayerPipeline(reason: "appearLatest.prepare")
            preparePlayer(playlistURL: playlist, config: config)

            log.info(
                "[CameraStreamVM] stream ready cgi=\(response.url.absoluteString, privacy: .public) hls=\(playlist.absoluteString, privacy: .public) cfg=\(String(describing: config), privacy: .public)"
            )
        } catch is CancellationError {
            log.debug("[CameraStreamVM] appear cancelled")
        } catch {
            postStatus("Stream start failed: \(error.localizedDescription)", level: .error, autoClear: 3.0)
            log.error("[CameraStreamVM] appear failed error=\(String(describing: error), privacy: .public)")
        }
    }

    func applyStreamConfig(_ config: CameraStreamConfig) async {
        applyTask?.cancel()
        applyTask = Task { [weak self] in
            guard let self else { return }
            await self.applyGate.runLatest("camera.applyConfig") {
                await self.applyLatest(config)
            }
        }
        await applyTask?.value
    }

    private func applyLatest(_ config: CameraStreamConfig) async {
        log.info(
            "[CameraStreamVM] applyStreamConfig prores=\(config.proRes) dyn=\(config.dynamicRange.rawValue, privacy: .public) res=\(config.resolution.rawValue, privacy: .public) fps=\(config.fps)"
        )
        postStatus("Restarting streamâ¦", level: .info, autoClear: 1.2)

        do {
            let response = try await CameraCGI.startStreamChecked(
                host: cameraOriginString,
                timeout: 12
            )
            activeCGIURL = response.url

            let playlist = try hlsPlaylistURL()
            try Task.checkCancellation()

            hlsURL = playlist
            resetPlayerPipeline(reason: "applyLatest.prepare")
            preparePlayer(playlistURL: playlist, config: config)
            postStatus("Stream restarted", level: .success, autoClear: 1.5)

            log.info(
                "[CameraStreamVM] apply succeeded cgi=\(response.url.absoluteString, privacy: .public) hls=\(playlist.absoluteString, privacy: .public)"
            )
        } catch is CancellationError {
            log.debug("[CameraStreamVM] apply cancelled")
        } catch {
            postStatus("Apply failed: \(error.localizedDescription)", level: .error, autoClear: 2.8)
            log.error("[CameraStreamVM] apply failed error=\(String(describing: error), privacy: .public)")
        }
    }

    func disappear() {
        appearTask?.cancel()
        appearTask = nil
        applyTask?.cancel()
        applyTask = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        startRecordTask?.cancel()
        startRecordTask = nil
        statusClearTask?.cancel()
        statusClearTask = nil

        let shouldFinalizeRecording = isRecording
        if shouldFinalizeRecording {
            log.info("[CameraStreamVM][DISAPPEAR] active recording detected; finalizing before stream shutdown")
            stopRecording()
        } else {
            recordingTicker?.cancel()
            recordingTicker = nil
            recordingStart = nil
            recordingElapsed = 0
        }

        hlsURL = nil
        activeCGIURL = nil
        tearDownPlayerState(reason: "disappear")

        let cameraHost = cameraOriginString
        Task.detached {
            if shouldFinalizeRecording {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            let stopped = await CameraCGI.stopStream(host: cameraHost)
            print("[CameraStreamVM][DISAPPEAR] stopStream host=\(cameraHost) success=\(stopped)")
        }
    }

    // MARK: - Actions

    func setMode(_ newMode: Mode) {
        mode = newMode
        postStatus(newMode == .photo ? "Photo mode" : "Video mode", level: .info, autoClear: 1.4)
    }

    func shutter() {
        switch mode {
        case .photo:
            takeSnapshot()
        case .video:
            isRecording ? stopRecording() : startRecording()
        }
    }

    // MARK: - Snapshot

    private func takeSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            guard let self else { return }
            await self.snapshotLatest()
        }
    }

    private func snapshotLatest() async {
        snapshotInFlight = true
        defer { snapshotInFlight = false }

        log.debug("[CameraStreamVM] snapshot start")

        do {
            let image = try await backpressure.withPermit("CameraStreamVM.snapshot") {
                try await CameraCGI.snapshotChecked(host: self.cameraOriginString)
            }

            activeCGIURL = cameraEndpointURL(path: "/cgi-bin/snapshot_hls.cgi")

            let data = try await backpressure.withPermit("CameraStreamVM.snapshot.encode") {
                guard let data = image.jpegData(compressionQuality: 0.95) else {
                    throw ViewModelError.jpegEncodingFailed
                }
                return data
            }

            let filename = MediaSaver.uniqueImageFilename()
            _ = try await MediaSaver.saveJPEGToDocumentsAndPhotos(data, filename: filename)

            postStatus("Saved: \(filename)", level: .success, autoClear: 2.2)
            log.info(
                "[CameraStreamVM] snapshot saved filename=\(filename, privacy: .public) endpoint=\(self.activeCGIURL?.absoluteString ?? "unknown", privacy: .public) bytes=\(data.count, privacy: .public)"
            )
        } catch is CancellationError {
            log.debug("[CameraStreamVM] snapshot cancelled (latest-wins)")
        } catch {
            postStatus("Snapshot failed: \(error.localizedDescription)", level: .error, autoClear: 2.8)
            log.error("[CameraStreamVM] snapshot error=\(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Recording

    private func startRecording() {
        guard !isRecording, !recordingOperationInFlight else {
            log.debug("[CameraStreamVM] startRecording ignored recording=\(self.isRecording) operationInFlight=\(self.recordingOperationInFlight)")
            return
        }

        recordingOperationInFlight = true
        startRecordTask?.cancel()
        startRecordTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.recordingOperationInFlight = false
                self.startRecordTask = nil
            }

            do {
                let response = try await CameraCGI.startRecordChecked(
                    host: self.cameraOriginString,
                    timeout: 12
                )
                try Task.checkCancellation()

                self.activeCGIURL = response.url
                self.isRecording = true
                self.recordingStart = Date()
                self.recordingElapsed = 0
                self.postStatus("Recording…", level: .info, autoClear: nil)
                self.startRecordingTicker()

                self.log.info(
                    "[CameraStreamVM] recording started endpoint=\(response.url.absoluteString, privacy: .public)"
                )
            } catch is CancellationError {
                self.log.debug("[CameraStreamVM] startRecord cancelled")
            } catch {
                self.postStatus("Start recording failed: \(error.localizedDescription)", level: .error, autoClear: 3.0)
                self.log.error("[CameraStreamVM] startRecord failed error=\(String(describing: error), privacy: .public)")
            }
        }
    }

    private func startRecordingTicker() {
        recordingTicker?.cancel()
        recordingTicker = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }

                if let start = self.recordingStart {
                    self.recordingElapsed = Date().timeIntervalSince(start)
                }
            }
        }
    }

    private func stopRecording() {
        guard isRecording, !recordingOperationInFlight, stopRecordTask == nil else {
            log.debug("[CameraStreamVM] stopRecording ignored recording=\(self.isRecording) operationInFlight=\(self.recordingOperationInFlight) taskActive=\(self.stopRecordTask != nil)")
            return
        }

        recordingOperationInFlight = true
        stopRecordTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.recordingOperationInFlight = false
                self.stopRecordTask = nil
            }
            await self.stopRecordingLatest()
        }
    }

    private func stopRecordingLatest() async {
        do {
            let total = recordingElapsed
            postStatus("Finalizing…", level: .info, autoClear: nil)

            let recording = try await backpressure.withPermit("CameraStreamVM.stopOnServer") {
                try await self.stopOnServerAndGetURL()
            }

            let stageID = String(UUID().uuidString.prefix(6))
            log.debug(
                "[CameraStreamVM] [\(stageID, privacy: .public)] download url=\(recording.url.absoluteString, privacy: .public)"
            )

            let request = try authenticatedRecordingRequest(url: recording.url)
            let (tempURL, response) = try await backpressure.withPermit("CameraStreamVM.download") {
                try await URLSession.shared.download(for: request)
            }

            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                throw ViewModelError.recordingDownloadHTTP(http.statusCode)
            }

            let serverName = recording.filename ?? recording.url.lastPathComponent
            let finalName = safeRecordingFilename(serverName)
            let stageURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent(finalName, isDirectory: false)

            try? FileManager.default.removeItem(at: stageURL)
            try FileManager.default.moveItem(at: tempURL, to: stageURL)

            log.info(
                "[CameraStreamVM] [\(stageID, privacy: .public)] download complete path=\(stageURL.path, privacy: .public)"
            )

            _ = try await backpressure.withPermit("CameraStreamVM.saveVideo") {
                try await MediaSaver.saveVideoFileToDocumentsAndPhotos(from: stageURL, filename: finalName)
            }

            finishRecordingState()
            postStatus("Recording saved: \(finalName) (\(format(total)))", level: .success, autoClear: 2.6)
            log.info(
                "[CameraStreamVM] recording saved filename=\(finalName, privacy: .public) duration=\(total, privacy: .public)"
            )
        } catch is CancellationError {
            log.debug("[CameraStreamVM] stopRecording cancelled (latest-wins)")
        } catch {
            finishRecordingState()
            postStatus("Stop/save failed: \(error.localizedDescription)", level: .error, autoClear: 3.0)
            log.error("[CameraStreamVM] stopRecording error=\(String(describing: error), privacy: .public)")
        }
    }

    private func finishRecordingState() {
        isRecording = false
        recordingTicker?.cancel()
        recordingTicker = nil
        recordingStart = nil
        recordingElapsed = 0
    }

    private func stopOnServerAndGetURL() async throws -> (url: URL, filename: String?) {
        guard let endpoint = cameraEndpointURL(path: "/cgi-bin/stop_hls_record.cgi") else {
            throw ViewModelError.invalidRecordingURL(device.host)
        }

        activeCGIURL = endpoint

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("close", forHTTPHeaderField: "Connection")

        if let endpointHost = endpoint.host?.lowercased(), !endpointHost.isEmpty {
            let account = KeychainService.piSecretAccount(forHost: endpointHost)
            if let secret = try KeychainService.password(account: account), !secret.isEmpty {
                request.setValue(secret, forHTTPHeaderField: "X-Pi-Secret")
                log.debug(
                    "[CameraStreamVM][STOP-AUTH] host=\(endpointHost, privacy: .public) account=\(account, privacy: .public) headerApplied=true secretLength=\(secret.utf8.count)"
                )
            } else {
                log.warning(
                    "[CameraStreamVM][STOP-AUTH] host=\(endpointHost, privacy: .public) account=\(account, privacy: .public) headerApplied=false"
                )
            }
        }

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw CameraCGIError.httpStatus(
                endpoint: "stop_hls_record",
                url: endpoint,
                statusCode: http.statusCode,
                responsePreview: String(decoding: data.prefix(2_048), as: UTF8.self)
            )
        }

        let parsed = try parseStopResponse(data)

        guard parsed.ok else {
            throw ViewModelError.invalidStopResponse(parsed.error ?? "stop failed")
        }

        let origin = try originURL(for: endpoint)

        if let rawURL = parsed.url?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty {
            let resolved = try resolveRecordingURL(rawURL, relativeTo: origin)
            return (resolved, resolved.lastPathComponent.isEmpty ? nil : resolved.lastPathComponent)
        }

        if let file = parsed.file?.trimmingCharacters(in: .whitespacesAndNewlines), !file.isEmpty {
            let encoded = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file
            guard let url = URL(string: "hls/recordings/\(encoded)", relativeTo: origin)?.absoluteURL else {
                throw ViewModelError.invalidRecordingURL(file)
            }
            return (url, file)
        }

        throw ViewModelError.missingRecordingURL
    }

    // MARK: - URL construction

    private var cameraOriginString: String {
        Self.cameraOriginString(for: device)
    }

    nonisolated private static func cameraOriginString(for device: Device) -> String {
    //private static func cameraOriginString(for device: Device) -> String {
        let rawHost = device.webHost.isEmpty ? device.host : device.webHost
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.contains("://") {
            return trimmed
        }

        let scheme = device.webUsesHTTPS ? "https" : "http"
        let defaultPort = device.webUsesHTTPS ? 443 : 80
        let portSuffix = device.webPort == defaultPort ? "" : ":\(device.webPort)"
        return "\(scheme)://\(trimmed)\(portSuffix)"
    }

    private func hlsPlaylistURL() throws -> URL {
        guard let url = cameraEndpointURL(path: "/hls/stream.m3u8") else {
            throw ViewModelError.noHLSCandidates
        }
        return url
    }

    private func cameraEndpointURL(path: String) -> URL? {
        let rawHost = device.webHost.isEmpty ? device.host : device.webHost
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.contains("://") {
            guard var components = URLComponents(string: trimmed) else {
                return nil
            }
            components.path = path
            components.query = nil
            components.fragment = nil
            return components.url
        }

        var components = URLComponents()
        components.scheme = device.webUsesHTTPS ? "https" : "http"
        components.host = trimmed

        let defaultPort = device.webUsesHTTPS ? 443 : 80
        if device.webPort != defaultPort {
            components.port = device.webPort
        }

        components.path = path
        return components.url
    }

    private func originURL(for endpoint: URL) throws -> URL {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw ViewModelError.invalidRecordingURL(endpoint.absoluteString)
        }

        components.path = "/"
        components.query = nil
        components.fragment = nil

        guard let origin = components.url else {
            throw ViewModelError.invalidRecordingURL(endpoint.absoluteString)
        }
        return origin
    }

    private func resolveRecordingURL(_ rawValue: String, relativeTo origin: URL) throws -> URL {
        if let absolute = URL(string: rawValue), absolute.scheme != nil {
            return absolute
        }

        guard let relative = URL(string: rawValue, relativeTo: origin)?.absoluteURL else {
            throw ViewModelError.invalidRecordingURL(rawValue)
        }
        return relative
    }

    private func safeRecordingFilename(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastComponent = URL(fileURLWithPath: trimmed).lastPathComponent
        let cleaned = lastComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let base = cleaned.isEmpty
            ? "HairPi-Recording-\(Int(Date().timeIntervalSince1970))"
            : cleaned

        return URL(fileURLWithPath: base).pathExtension.isEmpty
            ? "\(base).mp4"
            : base
    }

    private func authenticatedRecordingRequest(url: URL) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        if let host = url.host?.lowercased(), !host.isEmpty {
            let account = KeychainService.piSecretAccount(forHost: host)
            if let secret = try KeychainService.password(account: account), !secret.isEmpty {
                request.setValue(secret, forHTTPHeaderField: "X-Pi-Secret")
                log.debug(
                    "[CameraStreamVM][DOWNLOAD-AUTH] host=\(host, privacy: .public) account=\(account, privacy: .public) headerApplied=true secretLength=\(secret.utf8.count)"
                )
            } else {
                log.debug(
                    "[CameraStreamVM][DOWNLOAD-AUTH] host=\(host, privacy: .public) account=\(account, privacy: .public) headerApplied=false"
                )
            }
        }

        return request
    }

    private func parseStopResponse(_ data: Data) throws -> StopResponse {
        if let decoded = try? JSONDecoder().decode(StopResponse.self, from: data) {
            return decoded
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw ViewModelError.invalidStopResponse("non-UTF-8 response")
        }

        print("[CameraStreamVM][STOP] raw body:\n\(text)")

        func capture(_ pattern: String, in source: String) -> String? {
            guard let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.dotMatchesLineSeparators]
            ) else {
                return nil
            }

            let nsSource = source as NSString
            guard let match = regex.firstMatch(
                in: source,
                range: NSRange(location: 0, length: nsSource.length)
            ), match.numberOfRanges >= 2 else {
                return nil
            }

            var value = nsSource.substring(with: match.range(at: 1))
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value.removeFirst()
                value.removeLast()
            }
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let filePattern = #"\"file\"\s*:\s*(\"[^\"]+\"|[^,\}\s]+)"#
        let urlPattern = #"\"url\"\s*:\s*(\"[^\"]+\"|[^,\}\s]+)"#
        let errorPattern = #"\"error\"\s*:\s*(\"[^\"]+\"|[^,\}\s]+)"#

        let file = capture(filePattern, in: text)
        let url = capture(urlPattern, in: text)
        let error = capture(errorPattern, in: text)

        if file != nil || url != nil {
            return StopResponse(ok: true, file: file, url: url, error: error)
        }

        throw ViewModelError.invalidStopResponse(String(text.prefix(240)))
    }

    // MARK: - Player

    private func preparePlayer(playlistURL: URL, config: CameraStreamConfig) {
        let item = AVPlayerItem(url: playlistURL)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = false

        itemStatusObserver?.invalidate()
        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard let self else { return }

            Task { @MainActor in
                switch item.status {
                case .readyToPlay:
                    self.log.info("[CameraStreamVM] ready -> play()")
                    self.player?.play()
                    self.postStatus("HLS online", level: .success, autoClear: 2.0)

                case .failed:
                    let message = item.error?.localizedDescription ?? "Unknown AV error"
                    self.log.error("[CameraStreamVM] item failed message=\(message, privacy: .public)")
                    self.postStatus("Playback failed: \(message)", level: .error, autoClear: 3.0)

                case .unknown:
                    self.log.debug("[CameraStreamVM] item status unknown")

                @unknown default:
                    self.log.debug("[CameraStreamVM] item status unknown default")
                }
            }
        }

        let interval = CMTime(seconds: 1.0, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.isRecording, let start = self.recordingStart {
                self.recordingElapsed = Date().timeIntervalSince(start)
            }
        }

        player = newPlayer
        log.info(
            "[CameraStreamVM] player prepared url=\(playlistURL.absoluteString, privacy: .public) cfg=\(String(describing: config), privacy: .public)"
        )
    }

    private func resetPlayerPipeline(reason: String) {
        tearDownPlayerState(reason: reason)
        log.info("[CameraStreamVM] resetPlayerPipeline reason=\(reason, privacy: .public)")
    }

    private func tearDownPlayerState(reason: String) {
        if let player {
            player.pause()

            if let token = timeObserver {
                player.removeTimeObserver(token)
                timeObserver = nil
            }

            player.replaceCurrentItem(with: nil)
        }

        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        player = nil

        log.info("[CameraStreamVM] tearDownPlayerState reason=\(reason, privacy: .public)")
    }

    // MARK: - Status

    private func postStatus(
        _ text: String,
        level: StatusMessage.Level,
        autoClear seconds: TimeInterval?
    ) {
        status = StatusMessage(text: text, level: level)
        statusClearTask?.cancel()

        guard let seconds else {
            statusClearTask = nil
            return
        }

        statusClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }

    private func format(_ time: TimeInterval) -> String {
        let total = Int(time)
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

public actor LatestOnlyGate {

    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "Backpressure"
    )

    private var running = false
    private var pending = false

    public init() {}

    public func runLatest(
        _ tag: String,
        _ work: @Sendable () async -> Void
    ) async {
        if running {
            pending = true
            log.debug("[LatestOnlyGate] tag=\(tag, privacy: .public) state=pending")
            return
        }

        running = true
        defer {
            running = false
            log.debug("[LatestOnlyGate] tag=\(tag, privacy: .public) state=idle")
        }

        repeat {
            pending = false
            log.debug("[LatestOnlyGate] tag=\(tag, privacy: .public) state=running")
            await work()
        } while pending
    }
}
