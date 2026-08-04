//
//  StreamViewModel.swift
//  hlsDemo
//
//  Created by Jesse Herring on 7/11/25.
//

import Foundation
import AVKit
import Combine
import Photos
import Alamofire
import UIKit

// MARK: - HTTPS-first scheme picker (skip probe for raw IPs, cache result)
final class EndpointSchemePicker {
    static let shared = EndpointSchemePicker()
    private init() {}
    private var cache: [String: String] = [:] // host -> "https" | "http"

    private func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") { return true } // crude IPv6 check
        let parts = host.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0) != nil && (0...255).contains(Int($0)!) }) { return true }
        return false
    }

    /// Returns "https" if a quick HEAD succeeds (for hostnames); IPs return "http" immediately.
    func scheme(for host: String, defaultPort: Int? = 443, timeout: TimeInterval = 1.5) async -> String {
        if let s = cache[host] { return s }
        if isIPAddress(host) { cache[host] = "http"; return "http" }

        var comps = URLComponents()
        comps.scheme = "https"; comps.host = host; comps.port = defaultPort; comps.path = "/"
        guard let url = comps.url else { cache[host] = "http"; return "http" }

        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"; req.timeoutInterval = timeout

        do { _ = try await URLSession.shared.data(for: req); cache[host] = "https"; return "https" }
        catch { cache[host] = "http"; return "http" }
    }
}

@MainActor
final class StreamViewModel: ObservableObject {
    // MARK: - Published UI State
    @Published var player: AVPlayer?
    @Published var isLoading = true
    @Published var errorMessage: String?
    @Published var flashVisible = false
    @Published var isRecording = false
    @Published var recordingStart: Date?
    @Published var toast: String?

    // Video auto-save progress/cancel
    @Published var videoSaveProgress: Double? // 0...1 while downloading

    // MARK: - Core Config (updated after HTTPS probe)
    private(set) var baseURL: URL
    private(set) var streamURL: URL
    private(set) var snapshotURL: URL

    // CGI paths
    private let startRecordPath = "/cgi-bin/start_record_hls.cgi"
    private let stopRecordPath  = "/cgi-bin/stop_record_hls.cgi"
    private let statusPath      = "/cgi-bin/record_status.cgi" // fallback when stop lacks `path`
    private let startHlsStreamPath = "/cgi-bin/start_hls_stream.cgi"
    private let stopHlsStreamPath  = "/cgi-bin/stop_hls_stream.cgi"

    // MARK: - Internals
    private var cancellables = Set<AnyCancellable>()
    private var recordOpInFlight = false
    private var activeVideoDownload: DownloadRequest?

    private static let jsonDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    // Hardened Alamofire session (TLS 1.2–1.3, waitsForConnectivity, optional pinning)
    private var af: Session {
        if let host = baseURL.host, baseURL.scheme == "https" {
            return NetworkClient.session(for: host, pinning: .pinnedCertificates) // or .publicKeys / .none
        }
        return NetworkClient.shared.session
    }

    // MARK: - Init with HTTPS probe
    convenience init(host: String = "192.168.1.148") {
        self.init(baseURL: URL(string: "http://\(host)")!,
                  streamPath: "/hls/stream.m3u8",
                  snapshotPath: "/cgi-bin/snapshot_hls.cgi",
                  probeHost: host)
    }

    init(baseURL: URL,
         streamPath: String = "/hls/stream.m3u8",
         snapshotPath: String = "/cgi-bin/snapshot_hls.cgi",
         probeHost: String? = nil) {

        self.baseURL = baseURL
        self.streamURL = URL(string: streamPath, relativeTo: baseURL)!.absoluteURL
        self.snapshotURL = URL(string: snapshotPath, relativeTo: baseURL)!.absoluteURL

        if let host = probeHost {
            Task { @MainActor in
                let scheme = await EndpointSchemePicker.shared.scheme(for: host)
                let probedBase = URL(string: "\(scheme)://\(host)")!
                self.baseURL = probedBase
                self.streamURL = URL(string: streamPath, relativeTo: probedBase)!.absoluteURL
                self.snapshotURL = URL(string: snapshotPath, relativeTo: probedBase)!.absoluteURL

                if scheme == "http" {
                    AlertCenter.shared.present(
                        title: "Using Insecure Connection",
                        message: "This camera doesn’t support HTTPS. Streaming over HTTP on your local network."
                    )
                }
                self.startStream()
            }
        }
    }

    // MARK: - Stream (AVPlayer)
    func startStream() {
        isLoading = true
        errorMessage = nil

        let item = AVPlayerItem(url: streamURL)
        player = AVPlayer(playerItem: item)

        item.publisher(for: \.status)
            .sink { [weak self] status in
                guard let self else { return }
                self.isLoading = false
                switch status {
                case .readyToPlay:
                    self.player?.play()
                case .failed:
                    self.errorMessage = item.error?.localizedDescription ?? "Failed to load stream."
                    self.player = nil
                default: break
                }
            }
            .store(in: &cancellables)
    }

    func stopStream() {
        player?.pause()
        player = nil
    }

    func retryStream() {
        stopStream()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startStream() }
    }

    // MARK: - Snapshot DTO
    private struct SnapshotJSON: Decodable {
        let ok: Bool
        let url: String?        // common key
        let path: String?       // some backends use "path"
        let error: String?
        let timestamp: Int?
        var imagePath: String? { url ?? path } // unified accessor
    }

    // MARK: - Snapshot flow
    func takeSnapshot() {
        isLoading = true
        errorMessage = nil
        flashVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.flashVisible = false }

        af.request(snapshotURL, method: .get, requestModifier: { req in
            req.timeoutInterval = 15
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/json", forHTTPHeaderField: "Accept")
        })
        .responseData(queue: .main) { response in
            self.isLoading = false

            let status = response.response?.statusCode ?? -1
            let contentType = (response.response?.allHeaderFields["Content-Type"] as? String) ?? "n/a"
            let length = response.data?.count ?? -1
            print("[Snapshot] ⬅️ status=\(status) content-type=\(contentType) bytes=\(length) error=\(String(describing: response.error))")

            if let err = response.error, response.response == nil {
                self.errorMessage = err.localizedDescription
                AlertCenter.shared.present(title: "Snapshot Failed", message: err.localizedDescription)
                return
            }
            guard let data = response.data, !data.isEmpty else {
                self.errorMessage = "Snapshot endpoint returned no body."
                AlertCenter.shared.present(title: "Snapshot Failed", message: "No response body from server.")
                return
            }

            if contentType.contains("application/json") {
                if let dto = try? JSONDecoder().decode(SnapshotJSON.self, from: data) {
                    if (200..<300).contains(status) {
                        guard dto.ok, let path = dto.imagePath else {
                            let msg = dto.error ?? "Unknown server error."
                            self.errorMessage = msg
                            AlertCenter.shared.present(title: "Snapshot Failed", message: msg)
                            return
                        }
                        let imageURL = self.resolveURL(path)
                        print("[Snapshot] resolved imageURL=\(imageURL.absoluteString)")
                        self.fetchImageWithRetry(imageURL) { result in
                            switch result {
                            case .success(let imgData):
                                guard !imgData.isEmpty else {
                                    self.errorMessage = "Snapshot image empty."
                                    AlertCenter.shared.present(title: "Snapshot Failed", message: "Snapshot image was empty.")
                                    return
                                }
                                self.savePhotoData(imgData)
                            case .failure(let e):
                                self.errorMessage = e.localizedDescription
                                AlertCenter.shared.present(title: "Snapshot Failed", message: e.localizedDescription)
                            }
                        }
                    } else {
                        if status == 404 || status == 409 {
                            print("[Snapshot] non-200 (\(status)) — quick retry")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.takeSnapshot() }
                            return
                        }
                        let msg = dto.error ?? "Server returned HTTP \(status)."
                        self.errorMessage = msg
                        AlertCenter.shared.present(title: "Snapshot Failed", message: msg)
                    }
                    return
                }
                let body = String(data: data, encoding: .utf8) ?? "<non-utf8>"
                self.errorMessage = "Server error \(status). Body: \(body)"
                AlertCenter.shared.present(title: "Snapshot Failed", message: "Server error \(status).")
                return
            }

            if (200..<300).contains(status) {
                self.savePhotoData(data)
            } else {
                let body = String(data: data, encoding: .utf8) ?? "<non-utf8>"
                let msg = "Server error \(status). \(body.prefix(200))"
                self.errorMessage = msg
                AlertCenter.shared.present(title: "Snapshot Failed", message: "Server error \(status).")
            }
        }
    }

    private func resolveURL(_ path: String) -> URL {
        if let abs = URL(string: path), abs.scheme != nil { return abs }
        if let url = URL(string: path, relativeTo: baseURL)?.absoluteURL { return url }

        var comps = URLComponents()
        comps.scheme = baseURL.scheme; comps.host = baseURL.host; comps.port = baseURL.port
        if let rel = URLComponents(string: path) {
            let p = rel.path.isEmpty ? "/" : rel.path
            comps.path = p.hasPrefix("/") ? p : "/" + p
            comps.query = rel.query; comps.fragment = rel.fragment
        } else {
            comps.path = path.hasPrefix("/") ? path : "/" + path
        }
        return comps.url ?? baseURL
    }

    private func fetchImageWithRetry(_ url: URL,
                                     attempts: Int = 3,
                                     delay: TimeInterval = 0.25,
                                     completion: @escaping (Result<Data, Error>) -> Void) {
        func go(_ n: Int) {
            af.request(url, requestModifier: { req in
                req.timeoutInterval = 10
                req.cachePolicy = .reloadIgnoringLocalCacheData
            })
            .validate(statusCode: 200..<300)
            .responseData(queue: .main) { resp in
                if let err = resp.error {
                    let code = resp.response?.statusCode ?? -1
                    if code == 404, n < attempts {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { go(n + 1) }
                    } else { completion(.failure(err)) }
                    return
                }
                guard let data = resp.data, !data.isEmpty else {
                    if n < attempts {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { go(n + 1) }
                    } else {
                        completion(.failure(NSError(domain: "Snapshot", code: -1,
                                                    userInfo: [NSLocalizedDescriptionKey: "Empty image body."])))
                    }
                    return
                }
                completion(.success(data))
            }
        }
        go(1)
    }

    // MARK: - Photos save (image)
    private func savePhotoData(_ data: Data) {
        ensurePhotoAddPermission {
            PHPhotoLibrary.shared().performChanges({
                let opts = PHAssetResourceCreationOptions()
                let req  = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: data, options: opts)
            }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        print("[Snapshot] ✅ Saved to Photos (\(data.count) bytes)")
                        self.toast = "Saved to Photos ✓"
                    } else {
                        let msg = error?.localizedDescription ?? "Failed to save photo."
                        self.errorMessage = msg
                        AlertCenter.shared.present(title: "Snapshot Failed", message: msg)
                    }
                }
            }
        }
    }

    // MARK: - Shared Photos permission (used by photo & video saves)
    // Replace your existing ensurePhotoAddPermission with this version
    private func ensurePhotoAddPermission(_ onReady: @escaping () -> Void) {
        if #available(iOS 14, *) {
            let st = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            switch st {
            case .authorized, .limited:
                onReady()
            case .notDetermined:
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { s in
                    DispatchQueue.main.async {
                        if s == .authorized || s == .limited {
                            onReady()
                        } else {
                            AlertCenter.shared.present(
                                title: "Permission Needed",
                                message: "Allow Photos access to save snapshots and recordings."
                            )
                        }
                    }
                }
            default:
                AlertCenter.shared.present(
                    title: "Permission Needed",
                    message: "Allow Photos access to save snapshots and recordings."
                )
            }
        } else {
            let st = PHPhotoLibrary.authorizationStatus()
            switch st {
            case .authorized, .limited:
                onReady()
            case .notDetermined:
                PHPhotoLibrary.requestAuthorization { s in
                    DispatchQueue.main.async {
                        if s == .authorized || s == .limited {
                            onReady()
                        } else {
                            AlertCenter.shared.present(
                                title: "Permission Needed",
                                message: "Allow Photos access to save snapshots and recordings."
                            )
                        }
                    }
                }
            default:
                AlertCenter.shared.present(
                    title: "Permission Needed",
                    message: "Allow Photos access to save snapshots and recordings."
                )
            }
        }
    }

    // MARK: - Recording DTOs
    struct CGIResponse: Decodable {
        let ok: Bool
        let message: String?
        let error: String?
        let path: String?
        let timestamp: Int?
        let is_recording: Bool?
    }

    enum CGIError: LocalizedError {
        case invalidURL(String)
        case http(code: Int, body: String?)
        case emptyBody
        case decodeFailed(String)
        case server(String)
        case cancelled
        var errorDescription: String? {
            switch self {
            case .invalidURL(let u):   return "Invalid URL: \(u)"
            case .http(let c, let b):  return "HTTP \(c)\(b.map { ": \($0)" } ?? "")"
            case .emptyBody:           return "Empty response body"
            case .decodeFailed(let m): return "Decode failed: \(m)"
            case .server(let m):       return "Server error: \(m)"
            case .cancelled:           return "Request cancelled"
            }
        }
    }

    // MARK: - Recording (Start/Stop) public API
    func startHLSRecording() { Task { await _startHLSRecording() } }
    func stopHLSRecording()  { Task { await _stopHLSRecording() } }
    func start_hls_recording() { startHLSRecording() }
    func stop_hls_recording()  { stopHLSRecording()  }

    private func _startHLSRecording() async {
        guard !recordOpInFlight else { print("[Record] ⏳ start ignored (op in flight)"); return }
        recordOpInFlight = true
        defer { recordOpInFlight = false }

        errorMessage = nil
        print("[Record] ▶️ start: calling \(startRecordPath)")

        do {
            let (dto, http) = try await callCGI(path: startRecordPath, attempts: 3, retryableStatus: [500,502,503,504])
            if (200..<300).contains(http.statusCode), dto.ok {
                isRecording = true
                if let ts = dto.timestamp {
                    let serverDate = Date(timeIntervalSince1970: TimeInterval(ts))
                    recordingStart = min(serverDate, Date().addingTimeInterval(5*60))
                } else { recordingStart = Date() }
                print("[Record] ✅ started (\(dto.message ?? "OK")) ts=\(dto.timestamp.map(String.init) ?? "nil")")
                toast = "Recording started"
                return
            }
            if http.statusCode == 409 {
                isRecording = true
                if recordingStart == nil { recordingStart = Date() }
                print("[Record] ✅ already running (409); treating as success")
                toast = "Recording already running"
                return
            }
            throw CGIError.server(dto.error ?? dto.message ?? "Unknown error")
        } catch is CancellationError {
            errorMessage = CGIError.cancelled.localizedDescription
            AlertCenter.shared.present(title: "Recording Error", message: CGIError.cancelled.localizedDescription)
        } catch {
            errorMessage = error.localizedDescription
            print("[Record] ❌ start failed: \(error.localizedDescription)")
            AlertCenter.shared.present(title: "Recording Error", message: error.localizedDescription)
        }
    }

    private func _stopHLSRecording() async {
        guard !recordOpInFlight else { print("[Record] ⏳ stop ignored (op in flight)"); return }
        recordOpInFlight = true
        defer { recordOpInFlight = false }

        errorMessage = nil
        print("[Record] ⏹️ stop: calling \(stopRecordPath)")

        do {
            let (dto, http) = try await callCGI(path: stopRecordPath, attempts: 3, retryableStatus: [500,502,503,504])
            if (200..<300).contains(http.statusCode), dto.ok {
                isRecording = false
                let start = recordingStart
                recordingStart = nil
                print("[Record] ✅ stopped (\(dto.message ?? "OK"))")
                toast = "Recording stopped"
                if let p = dto.path { self.saveVideoFromServerPath(p) }
                else { self.fetchLastRecordingSince(start) } // fallback status probe
                return
            }

            if http.statusCode == 409 {
                isRecording = false
                let start = recordingStart
                recordingStart = nil
                print("[Record] ✅ already stopped (409); treating as success")
                toast = "Recording already stopped"
                if let p = dto.path { self.saveVideoFromServerPath(p) }
                else { self.fetchLastRecordingSince(start) }
                return
            }

            throw CGIError.server(dto.error ?? dto.message ?? "Unknown error")
        } catch is CancellationError {
            errorMessage = CGIError.cancelled.localizedDescription
            AlertCenter.shared.present(title: "Recording Error", message: CGIError.cancelled.localizedDescription)
        } catch {
            errorMessage = error.localizedDescription
            print("[Record] ❌ stop failed: \(error.localizedDescription)")
            AlertCenter.shared.present(title: "Recording Error", message: error.localizedDescription)
        }
    }

    // MARK: - Save video same way snapshots are saved (permission + download + Photos)
    private func saveVideoFromServerPath(_ path: String) {
        let remoteURL = resolveURL(path)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")

        // Log like snapshots
        af.request(remoteURL, method: .head, requestModifier: { $0.timeoutInterval = 10 })
          .response(queue: .main) { head in
              let s = head.response?.statusCode ?? -1
              let ct = (head.response?.allHeaderFields["Content-Type"] as? String) ?? "n/a"
              let n  = (head.response?.allHeaderFields["Content-Length"] as? String) ?? "n/a"
              print("[Video] ⬅️ status=\(s) content-type=\(ct) bytes=\(n) url=\(remoteURL.absoluteString)")
          }

        ensurePhotoAddPermission { [weak self] in
            guard let self else { return }

            self.videoSaveProgress = 0
            self.activeVideoDownload?.cancel()
            self.activeVideoDownload = nil

            let dest: DownloadRequest.Destination = { _, _ in (tmp, [.removePreviousFile, .createIntermediateDirectories]) }
            let req = self.af.download(remoteURL, to: dest)

            req.downloadProgress(queue: .main) { [weak self] prog in
                self?.videoSaveProgress = prog.fractionCompleted
                let pct = Int((prog.fractionCompleted * 100).rounded())
                print("[Video:dl] \(pct)% \(remoteURL.lastPathComponent)")
            }

            req.response(queue: .main) { [weak self] resp in
                guard let self else { return }
                defer { self.videoSaveProgress = nil }
                if let err = resp.error {
                    self.errorMessage = err.localizedDescription
                    print("[Video:dl] ❌ \(err.localizedDescription)")
                    AlertCenter.shared.present(title: "Save Failed", message: err.localizedDescription)
                    return
                }
                guard let fileURL = resp.fileURL else {
                    self.errorMessage = "Download produced no file."
                    print("[Video:dl] ❌ no file URL")
                    AlertCenter.shared.present(title: "Save Failed", message: "Download produced no file.")
                    return
                }

                PHPhotoLibrary.shared().performChanges({
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .video, fileURL: fileURL, options: nil)
                }) { success, error in
                    try? FileManager.default.removeItem(at: fileURL)
                    DispatchQueue.main.async {
                        if success {
                            print("[Video] ✅ Saved to Photos (\(remoteURL.lastPathComponent))")
                            self.toast = "Video saved to Photos ✓"
                        } else {
                            let msg = error?.localizedDescription ?? "Failed to save video."
                            self.errorMessage = msg
                            print("[Video] ❌ Save failed: \(msg)")
                            AlertCenter.shared.present(title: "Save Failed", message: msg)
                        }
                    }
                }
            }

            self.activeVideoDownload = req
        }
    }

    func cancelVideoSave() {
        activeVideoDownload?.cancel()
        activeVideoDownload = nil
        videoSaveProgress = nil
        toast = "Video download canceled"
    }

    /// Ask server for the newest recording since a given time (fallback to latest if nil).
    private func fetchLastRecordingSince(_ start: Date?) {
        var url = resolveURL(statusPath)
        if let start {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            let since = Int(start.timeIntervalSince1970) - 10 // small grace
            var q = comps.queryItems ?? []; q.append(URLQueryItem(name: "since", value: String(since)))
            comps.queryItems = q
            url = comps.url ?? url
        }

        af.request(url, requestModifier: { $0.timeoutInterval = 8 })
            .validate(statusCode: 200..<300)
            .responseDecodable(of: CGIResponse.self, queue: .main) { resp in
                switch resp.result {
                case .success(let dto):
                    if let p = dto.path {
                        self.saveVideoFromServerPath(p)
                    } else {
                        print("[Video] ℹ️ status since=\(start.map { Int($0.timeIntervalSince1970) } ?? -1) returned no path")
                        self.toast = "No new recording found"
                    }
                case .failure(let e):
                    print("[Video] ⚠️ status fetch failed: \(e.localizedDescription)")
                }
            }
    }

    // MARK: - Core HTTP helper (with retry/backoff, 409 passthrough)
    private func callCGI(path: String,
                         attempts: Int = 3,
                         retryableStatus: Set<Int> = [500,502,503,504],
                         timeout: TimeInterval = 10) async throws -> (CGIResponse, HTTPURLResponse) {

        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        guard let url = comps.url else { throw CGIError.invalidURL("\(baseURL.absoluteString)\(path)") }

        var lastError: Error?
        var delay: Double = 0.25

        for attempt in 1...max(1, attempts) {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = timeout
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            let stamp = ISO8601DateFormatter().string(from: Date())
            print("[CGI] ➡️ (\(attempt)/\(attempts)) GET \(url.absoluteString) @ \(stamp)")

            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse else { throw CGIError.http(code: -1, body: nil) }

                let ct = http.value(forHTTPHeaderField: "Content-Type") ?? "n/a"
                print("[CGI] ⬅️ status=\(http.statusCode) content-type=\(ct) bytes=\(data.count)")

                // 409 is not an error — return to caller for idempotent handling
                if http.statusCode == 409 {
                    guard !data.isEmpty else { throw CGIError.emptyBody }
                    let dto = try Self.jsonDecoder.decode(CGIResponse.self, from: data)
                    return (dto, http)
                }

                // Retry only on transient 5xx
                if retryableStatus.contains(http.statusCode) {
                    throw CGIError.http(code: http.statusCode, body: String(data: data, encoding: .utf8))
                }

                // Non-2xx hard fail
                if !(200..<300).contains(http.statusCode) {
                    throw CGIError.http(code: http.statusCode, body: String(data: data, encoding: .utf8))
                }

                guard !data.isEmpty else { throw CGIError.emptyBody }
                let dto = try Self.jsonDecoder.decode(CGIResponse.self, from: data)
                return (dto, http)

            } catch {
                lastError = error
                print("[CGI] ⚠️ attempt \(attempt) failed: \(error.localizedDescription)")
                if attempt < attempts {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    delay *= 2
                    continue
                }
            }
        }

        throw lastError ?? CGIError.server("Unknown failure")
    }
}
