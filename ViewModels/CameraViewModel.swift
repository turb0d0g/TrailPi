//
//  CameraViewModel.swift
//  SSHSwiftUIDemo
//

import AVFoundation
import Foundation
import OSLog
import UIKit

@MainActor
final class CameraViewModel: ObservableObject {
    enum CaptureMode: String, CaseIterable, Identifiable {
        case photo = "PHOTO"
        case video = "VIDEO"

        var id: String { rawValue }
    }

    @Published private(set) var player: AVPlayer?
    @Published private(set) var isPreparingStream = false
    @Published private(set) var isCapturingPhoto = false
    @Published private(set) var isRecording = false
    @Published private(set) var isFinalizingRecording = false
    @Published private(set) var recordingElapsed: TimeInterval = 0
    @Published private(set) var thumbnail: UIImage?
    @Published private(set) var activeStreamURL: URL?
    @Published private(set) var statusText = "Camera idle"
    @Published var errorMessage: String?
    @Published var noticeMessage: String?
    @Published var mode: CaptureMode = .photo

    let device: Device

    private var recordingTimerTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "CameraViewModel"
    )

    init(device: Device) {
        self.device = device

        print(
            "[CameraViewModel][Init] device=\(device.id) host=\(device.host) port=\(device.port)"
        )
    }

    deinit {
        recordingTimerTask?.cancel()
        lifecycleTask?.cancel()

        print(
            "[CameraViewModel][Deinit] device=\(device.id)"
        )
    }

    func appear() {
        guard lifecycleTask == nil else { return }

        lifecycleTask = Task { [weak self] in
            guard let self else { return }
            await self.startStream()
        }
    }

    func disappear() {
        lifecycleTask?.cancel()
        lifecycleTask = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        player?.pause()

        Task { [weak self] in
            guard let self else { return }

            if self.isRecording {
                await self.stopRecordingAndSave()
            }

            do {
                try await CameraCGI.stopStream(
                    device: self.device
                )

                print(
                    "[CameraViewModel][Disappear] " +
                    "stream stopped device=\(self.device.id)"
                )
            } catch {
                print(
                    "[CameraViewModel][Disappear] " +
                    "stop stream failed device=\(self.device.id) " +
                    "error=\(error.localizedDescription)"
                )
            }
        }
    }

    func retryStream() {
        Task {
            await startStream(forceRestart: true)
        }
    }

    func shutterPressed() {
        switch mode {
        case .photo:
            Task {
                await capturePhoto()
            }

        case .video:
            Task {
                if isRecording {
                    await stopRecordingAndSave()
                } else {
                    await startRecording()
                }
            }
        }
    }

    var recordingTimeText: String {
        let total = max(0, Int(recordingElapsed))
        return String(
            format: "%02d:%02d",
            total / 60,
            total % 60
        )
    }

    private func startStream(
        forceRestart: Bool = false
    ) async {
        guard !isPreparingStream else { return }

        isPreparingStream = true
        errorMessage = nil
        noticeMessage = nil
        statusText = "Starting camera…"

        defer {
            isPreparingStream = false
        }

        if forceRestart {
            player?.pause()
            player = nil
            activeStreamURL = nil

            do {
                try await CameraCGI.stopStream(
                    device: device
                )
            } catch {
                print(
                    "[CameraViewModel][Stream][ForcedStop] ignored error=\(error.localizedDescription)"
                )
            }
        }

        do {
            let response = try await CameraCGI.startStream(
                device: device,
                timeout: 24
            )

            print(
                "[CameraViewModel][Stream][CGI] status=\(response.status ?? "nil") message=\(response.message ?? "nil")"
            )

            let selectedURL = try await selectReachableStreamURL()
            let item = AVPlayerItem(url: selectedURL)
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.automaticallyWaitsToMinimizeStalling = true
            newPlayer.preventsDisplaySleepDuringVideoPlayback = true

            player?.pause()
            player = newPlayer
            activeStreamURL = selectedURL
            statusText = "Live"
            newPlayer.play()

            print(
                "[CameraViewModel][Stream][Ready] url=\(selectedURL.absoluteString)"
            )
        } catch is CancellationError {
            print(
                "[CameraViewModel][Stream] cancelled device=\(device.id)"
            )
        } catch {
            player?.pause()
            player = nil
            activeStreamURL = nil
            statusText = "Camera unavailable"
            errorMessage = error.localizedDescription

            log.error(
                "[CameraViewModel][Stream][Failure] \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func selectReachableStreamURL() async throws -> URL {
        var failures: [String] = []

        for url in CameraCGI.candidateHLSURLs(
            for: device
        ) {
            do {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = 8
                request.cachePolicy =
                    .reloadIgnoringLocalCacheData
                request.setValue(
                    "application/vnd.apple.mpegurl, application/x-mpegURL, */*",
                    forHTTPHeaderField: "Accept"
                )

                let (_, response) = try await URLSession.shared.data(
                    for: request
                )

                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode) else {
                    failures.append(
                        "\(url.absoluteString): non-2xx"
                    )
                    continue
                }

                print(
                    "[CameraViewModel][Stream][Probe] success url=\(url.absoluteString) status=\(http.statusCode)"
                )

                return url
            } catch {
                failures.append(
                    "\(url.absoluteString): \(error.localizedDescription)"
                )

                print(
                    "[CameraViewModel][Stream][Probe] failed url=\(url.absoluteString) error=\(error.localizedDescription)"
                )
            }
        }

        throw CameraCGIError.server(
            endpoint: "stream.m3u8",
            message: failures.joined(separator: " | ")
        )
    }

    private func capturePhoto() async {
        guard !isCapturingPhoto,
              !isFinalizingRecording else {
            return
        }

        isCapturingPhoto = true
        errorMessage = nil
        noticeMessage = nil
        statusText = "Capturing…"

        defer {
            isCapturingPhoto = false
            if !isRecording {
                statusText = player == nil
                    ? "Camera unavailable"
                    : "Live"
            }
        }

        do {
            let image = try await CameraCGI.snapshot(
                device: device,
                timeout: 20
            )

            thumbnail = image
            try await CameraPhotoLibraryWriter.saveImage(
                image
            )

            noticeMessage = "Photo saved to Photos"

            print(
                "[CameraViewModel][Photo][Success] size=\(image.size)"
            )
        } catch {
            errorMessage = error.localizedDescription

            log.error(
                "[CameraViewModel][Photo][Failure] \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func startRecording() async {
        guard !isRecording,
              !isFinalizingRecording else {
            return
        }

        errorMessage = nil
        noticeMessage = nil
        statusText = "Starting recording…"

        do {
            let response = try await CameraCGI.startRecording(
                device: device,
                timeout: 15
            )

            print(
                "[CameraViewModel][Record][CGI] " +
                "status=\(response.status ?? "nil") " +
                "message=\(response.message ?? "nil") " +
                "file=\(response.file ?? "nil")"
            )

            isRecording = true
            recordingElapsed = 0
            statusText = "Recording"
            startRecordingTimer()

            print(
                "[CameraViewModel][Record][Started] device=\(device.id)"
            )
        } catch {
            isRecording = false
            statusText = player == nil
                ? "Camera unavailable"
                : "Live"
            errorMessage = error.localizedDescription

            log.error(
                "[CameraViewModel][Record][StartFailure] \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func stopRecordingAndSave() async {
        guard isRecording,
              !isFinalizingRecording else {
            return
        }

        isFinalizingRecording = true
        isRecording = false
        stopRecordingTimer()
        statusText = "Saving video…"
        errorMessage = nil
        noticeMessage = nil

        defer {
            isFinalizingRecording = false
            recordingElapsed = 0
            statusText = player == nil
                ? "Camera unavailable"
                : "Live"
        }

        var temporaryURL: URL?

        do {
            let result = try await CameraCGI.stopRecording(
                device: device,
                timeout: 18
            )

            let downloaded = try await CameraCGI.downloadRecording(
                device: device,
                result: result
            )
            temporaryURL = downloaded

            try await CameraPhotoLibraryWriter.saveVideo(
                at: downloaded
            )

            try? FileManager.default.removeItem(
                at: downloaded
            )
            temporaryURL = nil
            
            print("[CameraViewModel] Setting noticeMessage")
            noticeMessage = "Video saved to Photos"
            print("[CameraViewModel] noticeMessage = \(noticeMessage ?? "nil")")
            print(
                "[CameraViewModel][Record][Saved] file=\(result.fileName) transport=\(result.transportDescription)"
            )
        } catch {
            if let temporaryURL {
                try? FileManager.default.removeItem(
                    at: temporaryURL
                )
            }

            errorMessage = error.localizedDescription

            log.error(
                "[CameraViewModel][Record][StopFailure] \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func startRecordingTimer() {
        recordingTimerTask?.cancel()

        let startedAt = ContinuousClock.now
        recordingTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(1)
                )

                guard !Task.isCancelled else {
                    return
                }

                await MainActor.run {
                    self?.recordingElapsed = Double(
                        startedAt.duration(to: .now)
                            .components.seconds
                    )
                }
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
    }
}

