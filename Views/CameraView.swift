//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Rewritten: 2025-12-24 — Apple Camera-style overlay + pull-up ffmpeg/frames diagnostics
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Rewritten: 2025-12-24
//  Updated: 2026-03-06 — title triple-tap debug sheet + timestamp triple-tap night vision
//  Updated: 2026-03-06 — debug sheet shows HLS status + ffmpeg ring log
//  Updated: 2026-03-09 — renamed diagnostics types to avoid ambiguous type lookup
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Native-style remote Raspberry Pi camera interface.
//  Updated: 2026-07-17
//
//  Features:
//  - Full-screen Apple Camera-inspired black interface
//  - Dynamic LAN -> Cloudflare routing through CameraCGI
//  - Persistent LIVE activity spinner and buffering state
//  - Native-style shutter, thumbnail, PHOTO/LIVE selector, and record control
//  - Snapshot save to Photos with exact filename and destination confirmation
//  - HLS playlist + media preflight before AVPlayer installation
//  - Cache-busted AVPlayer playlist URL to avoid stale live playlists
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  HLS view coordinated with CameraCGI's startup transaction polling.
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Rewritten: 2025-12-24 — Apple Camera-style overlay + pull-up ffmpeg/frames diagnostics
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Rewritten: 2025-12-24
//  Updated: 2026-03-06 — title triple-tap debug sheet + timestamp triple-tap night vision
//  Updated: 2026-03-06 — debug sheet shows HLS status + ffmpeg ring log
//  Updated: 2026-03-09 — renamed diagnostics types to avoid ambiguous type lookup
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Native-style remote Raspberry Pi camera interface.
//  Updated: 2026-07-17
//
//  Features:
//  - Full-screen Apple Camera-inspired black interface
//  - Dynamic LAN -> Cloudflare routing through CameraCGI
//  - Persistent LIVE activity spinner and buffering state
//  - Native-style shutter, thumbnail, PHOTO/LIVE selector, and record control
//  - Snapshot save to Photos with exact filename and destination confirmation
//  - HLS playlist + media preflight before AVPlayer installation
//  - Cache-busted AVPlayer playlist URL to avoid stale live playlists
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  HLS view coordinated with CameraCGI's startup transaction polling.
//

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  HLS view coordinated with CameraCGI's startup transaction polling.
//
/*
import SwiftUI
import AVKit
import UIKit

@MainActor
struct CameraView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel

    let device: Device

    enum Mode: String, CaseIterable {
        case preview = "Preview"
        case live = "Live"
    }

    @State private var mode: Mode = .live

    @State private var image: UIImage?
    @State private var lastUpdated: Date?
    @State private var isLoading = false
    @State private var errorMessage: String?

    @State private var player: AVPlayer?
    @State private var playerItemObservation: NSKeyValueObservation?
    @State private var isPlaying = false
    @State private var lastHLSStatus = "—"
    @State private var startupTask: Task<Void, Never>?

    @State private var isRecording = false
    @State private var recordingStart: Date?
    @State private var recTick = 0

    private var configuredPlaylistURL: URL? {
        makeHTTPURL(path: "/hls/stream.m3u8")
    }

    private var snapshotFallbacks: [URL] {
        [
            makeHTTPURL(path: "/hls/snapshot.jpg"),
            makeHTTPURL(path: "/camera.jpg"),
            makeHTTPURL(path: "/snapshot.jpg"),
            URL(string: "http://\(device.host):8080/camera.jpg"),
            URL(string: "http://\(device.host):8000/camera.jpg")
        ].compactMap { $0 }
    }

    var body: some View {
        List {
            Section {
                headerRow

                ZStack(alignment: .topLeading) {
                    contentArea
                        .listRowInsets(.init())
                        .listRowBackground(Color.clear)

                    if isRecording {
                        RecBadge(elapsed: recElapsedString)
                            .padding(.top, 10)
                            .padding(.leading, 14)
                            .transition(.opacity)
                            .onReceive(
                                Timer.publish(every: 1, on: .main, in: .common)
                                    .autoconnect()
                            ) { _ in
                                recTick &+= 1
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 10) {
                    let triple = devicesVM.serviceStatuses[device.id] ?? ServiceTriple()

                    LabeledTripleStatusDots(
                        ssh: triple.ssh,
                        hls: triple.hls,
                        http: triple.http,
                        size: 10,
                        spacing: 4
                    )

                    Text("Camera (Libcamera)")
                        .font(.headline)
                        .lineLimit(1)
                }
            }

            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    Task { await takeSnapshot() }
                } label: {
                    Image(systemName: "camera.circle")
                }

                Menu {
                    Button {
                        Task { await startRecording() }
                    } label: {
                        Label("Start Recording", systemImage: "record.circle")
                    }

                    Button(role: .destructive) {
                        Task { await stopRecording() }
                    } label: {
                        Label("Stop Recording", systemImage: "stop.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task(id: device.id) {
            switch mode {
            case .live:
                beginLiveStartup(reason: "view-appeared")
            case .preview:
                await refreshSnapshot()
            }
        }
        .onChange(of: mode) { newMode in
            switch newMode {
            case .live:
                beginLiveStartup(reason: "mode-live")
            case .preview:
                cancelLiveStartup()
                stopHLS()
                Task { await refreshSnapshot() }
            }
        }
        .onDisappear {
            cancelLiveStartup()
            stopHLS()

            Task {
                do {
                    _ = try await CameraCGI.stopStream(host: device.host)
                } catch {
                    print("[CameraView] stop-on-disappear failed device=\(device.name) host=\(device.host) error=\(error)")
                }
            }
        }
        .refreshable {
            switch mode {
            case .live:
                await restartLiveStream(reason: "pull-to-refresh")
            case .preview:
                await refreshSnapshot()
            }
        }
        .alert(
            "Camera Error",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("Retry") {
                beginLiveStartup(reason: "alert-retry")
            }
            Button("Dismiss", role: .cancel) {
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? "Unknown camera error.")
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.systemGray6))
                    .frame(width: 44, height: 44)

                Image(systemName: "camera.aperture")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.caption2)

                    Text(device.name.isEmpty ? device.host : device.name)
                        .font(.headline)
                        .foregroundColor(.blue)
                        .lineLimit(1)
                }

                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                if let lastUpdated {
                    Text(lastUpdated.formatted(date: .abbreviated, time: .omitted))
                    Text(lastUpdated.formatted(date: .omitted, time: .standard))
                } else {
                    Text("—")
                    Text("—")
                }
            }
            .font(.caption)
            .foregroundColor(.blue)
            .monospacedDigit()

            Button {
                switch mode {
                case .live:
                    beginLiveStartup(reason: "toolbar-refresh", forceRestart: true)
                case .preview:
                    Task { await refreshSnapshot() }
                }
            } label: {
                ZStack {
                    Image(systemName: "arrow.clockwise.circle")
                        .font(.title3)

                    if isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.9)
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundColor(.blue)
            .disabled(isLoading)
            .accessibilityLabel("Refresh")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(.systemGray6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color(.quaternaryLabel), lineWidth: 0.5)
        )
        .listRowInsets(
            .init(top: 8, leading: 16, bottom: 8, trailing: 16)
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        ZStack {
            Rectangle()
                .fill(Color.black)
                .frame(maxWidth: .infinity)
                .frame(height: 320)

            switch mode {
            case .live:
                if let player {
                    VideoPlayer(player: player)
                        .frame(height: 320)
                        .onAppear {
                            player.play()
                            isPlaying = true
                        }
                        .onDisappear {
                            player.pause()
                            isPlaying = false
                        }
                } else {
                    fallbackOrStatus
                }

            case .preview:
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .frame(height: 320)
                        .clipped()
                } else {
                    fallbackOrStatus
                }
            }
        }
    }

    private var fallbackOrStatus: some View {
        VStack(spacing: 8) {
            if isLoading {
                ProgressView()
                    .tint(.white)
            } else {
                Image(systemName: "waveform.badge.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.7))

                Text(mode == .live ? "No stream" : "No preview")
                    .foregroundStyle(.white.opacity(0.7))

                if mode == .live {
                    Text(lastHLSStatus)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(height: 320)
        .padding(.horizontal, 24)
    }

    // MARK: - Live stream transaction

    private func beginLiveStartup(
        reason: String,
        forceRestart: Bool = false
    ) {
        cancelLiveStartup()

        startupTask = Task { @MainActor in
            if forceRestart {
                await restartLiveStream(reason: reason)
            } else {
                await prepareLiveStream(reason: reason)
            }
        }
    }

    private func cancelLiveStartup() {
        startupTask?.cancel()
        startupTask = nil
    }

    private func prepareLiveStream(reason: String) async {
        guard mode == .live else { return }

        isLoading = true
        errorMessage = nil
        lastHLSStatus = "Starting camera…"

        print("[CameraView] START transaction reason=\(reason) device=\(device.name) host=\(device.host)")

        do {
            let result = try await CameraCGI.startStream(
                host: device.host,
                requestTimeout: 12,
                readinessTimeout: .seconds(22)
            )

            try Task.checkCancellation()
            installPlayer(url: result.playlistURL)

            lastHLSStatus = statusText(for: result.disposition)
            lastUpdated = Date()
            isLoading = false

            print(
                "[CameraView] START success disposition=\(result.disposition.rawValue) " +
                "playlist=\(result.playlistURL.absoluteString) elapsed=\(result.elapsed)"
            )
        } catch is CancellationError {
            isLoading = false
            print("[CameraView] START cancelled reason=\(reason)")
        } catch {
            stopHLS()
            isLoading = false
            isPlaying = false
            lastHLSStatus = error.localizedDescription
            errorMessage = error.localizedDescription

            print("[CameraView] START failed reason=\(reason) host=\(device.host) error=\(error)")
        }
    }

    private func restartLiveStream(reason: String) async {
        guard mode == .live else { return }

        print("[CameraView] RESTART begin reason=\(reason)")
        stopHLS()

        do {
            _ = try await CameraCGI.stopStream(host: device.host)
        } catch {
            // A failed stop does not prevent the idempotent start endpoint from
            // evaluating and repairing the current pipeline.
            print("[CameraView] RESTART stop phase warning error=\(error)")
        }

        guard !Task.isCancelled else { return }
        await prepareLiveStream(reason: "\(reason)-start-phase")
    }

    private func installPlayer(url: URL) {
        stopHLS()

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        newPlayer.preventsDisplaySleepDuringVideoPlayback = true

        playerItemObservation = item.observe(
            \.status,
            options: [.initial, .new]
        ) { item, _ in
            Task { @MainActor in
                switch item.status {
                case .readyToPlay:
                    lastHLSStatus = "Live"
                    lastUpdated = Date()
                    print("[CameraView] AVPlayerItem ready url=\(url.absoluteString)")

                case .failed:
                    let description = item.error?.localizedDescription ?? "Unknown AVPlayer failure."
                    lastHLSStatus = description
                    errorMessage = description
                    print("[CameraView] AVPlayerItem failed url=\(url.absoluteString) error=\(description)")

                case .unknown:
                    print("[CameraView] AVPlayerItem pending url=\(url.absoluteString)")

                @unknown default:
                    print("[CameraView] AVPlayerItem unknown future status raw=\(item.status.rawValue)")
                }
            }
        }

        player = newPlayer
        newPlayer.play()
        isPlaying = true
    }

    private func stopHLS() {
        playerItemObservation?.invalidate()
        playerItemObservation = nil

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
    }

    private func statusText(
        for disposition: CameraStreamStartResult.Disposition
    ) -> String {
        switch disposition {
        case .started:
            return "Live"
        case .alreadyRunning:
            return "Live · already running"
        case .recoveredAfterTimeout:
            return "Live · recovered after CGI timeout"
        case .joinedStartupInProgress:
            return "Live · joined startup in progress"
        }
    }

    // MARK: - Recording

    private func startRecording() async {
        print("[CameraView] RECORD start requested host=\(device.host)")

        do {
            try await CameraCGI.startRecord(host: device.host)

            isRecording = true
            recordingStart = Date()
            recTick = 0
        } catch {
            errorMessage = error.localizedDescription
            print("[CameraView] RECORD start failed error=\(error)")
        }
    }

    private func stopRecording() async {
        print("[CameraView] RECORD stop requested host=\(device.host)")

        do {
            try await CameraCGI.stopRecord(host: device.host)

            isRecording = false
            recordingStart = nil
        } catch {
            errorMessage = error.localizedDescription
            print("[CameraView] RECORD stop failed error=\(error)")
        }
    }

    private var recElapsedString: String {
        guard let recordingStart else {
            return "REC • 00:00"
        }

        let elapsed = Int(Date().timeIntervalSince(recordingStart))
        return String(
            format: "REC • %02d:%02d",
            elapsed / 60,
            elapsed % 60
        )
    }

    // MARK: - Snapshot

    private func takeSnapshot() async {
        guard !isLoading else { return }

        isLoading = true
        defer { isLoading = false }

        do {
            let snapshot = try await CameraCGI.snapshot(host: device.host)
            image = snapshot
            lastUpdated = Date()
            mode = .preview
        } catch {
            print("[CameraView] CGI snapshot failed; trying static fallbacks. error=\(error)")
            await refreshSnapshot(ignoreLoadingGuard: true)
        }
    }

    private func refreshSnapshot(ignoreLoadingGuard: Bool = false) async {
        if isLoading && !ignoreLoadingGuard {
            return
        }

        if !ignoreLoadingGuard {
            isLoading = true
        }

        defer {
            if !ignoreLoadingGuard {
                isLoading = false
            }
        }

        for url in snapshotFallbacks {
            do {
                var request = URLRequest(url: cacheBusted(url))
                request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                request.timeoutInterval = 6
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

                let (data, response) = try await URLSession.shared.data(for: request)

                guard
                    let http = response as? HTTPURLResponse,
                    (200...299).contains(http.statusCode),
                    !data.isEmpty,
                    let decoded = UIImage(data: data)
                else {
                    continue
                }

                image = decoded
                lastUpdated = Date()

                print("[CameraView] SNAPSHOT fallback success url=\(url.absoluteString) bytes=\(data.count)")
                return
            } catch {
                print("[CameraView] SNAPSHOT fallback failed url=\(url.absoluteString) error=\(error)")
            }
        }

        lastUpdated = Date()
        errorMessage = "No camera snapshot endpoint returned a valid image."
    }

    // MARK: - URL helpers

    private func makeHTTPURL(path: String) -> URL? {
        let trimmedHost = device.host.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedHost.contains("://") {
            guard var components = URLComponents(string: trimmedHost) else {
                return nil
            }
            components.path = path
            components.query = nil
            components.fragment = nil
            return components.url
        }

        guard var components = URLComponents(string: "http://\(trimmedHost)") else {
            return nil
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private func cacheBusted(_ url: URL) -> URL {
        guard var components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ) else {
            return url
        }

        var queryItems = components.queryItems ?? []
        queryItems.append(
            URLQueryItem(
                name: "_",
                value: String(Date().timeIntervalSince1970)
            )
        )
        components.queryItems = queryItems
        return components.url ?? url
    }
}

private struct RecBadge: View {
    let elapsed: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)

            Text(elapsed)
                .font(.caption2)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.red.opacity(0.5), lineWidth: 0.5)
        )
        .foregroundColor(.red)
    }
}
*/
 
 /*
 
import AVKit
import SwiftUI
import UIKit

@MainActor
struct CameraView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel

    let device: Device

    // MARK: - UI Mode

    enum Mode: String, CaseIterable {
        case preview = "Preview"
        case live = "Live"
    }

    private enum FailedOperation {
        case liveStream
        case snapshot
        case startRecording
        case stopRecording
    }

    @State private var mode: Mode = .live

    // MARK: - Snapshot State

    @State private var image: UIImage?
    @State private var lastUpdated: Date?
    @State private var isSnapshotLoading = false

    // MARK: - HLS State

    @State private var player: AVPlayer?
    @State private var playerItemObservation: NSKeyValueObservation?
    @State private var isPlaying = false
    @State private var isStreamLoading = false
    @State private var lastHLSStatus = "—"
    @State private var startupTask: Task<Void, Never>?

    // MARK: - Recording State

    @State private var isRecording = false
    @State private var isRecordingCommandInFlight = false
    @State private var recordingStart: Date?
    @State private var recTick = 0

    // MARK: - Error State

    @State private var errorMessage: String?
    @State private var failedOperation: FailedOperation?

    // MARK: - Derived State

    private var isBusy: Bool {
        isStreamLoading ||
        isSnapshotLoading ||
        isRecordingCommandInFlight
    }

    private var snapshotFallbacks: [URL] {
        [
            makeHTTPURL(path: "/hls/snapshot.jpg"),
            makeHTTPURL(path: "/camera.jpg"),
            makeHTTPURL(path: "/snapshot.jpg"),
            URL(string: "http://\(device.host):8080/camera.jpg"),
            URL(string: "http://\(device.host):8000/camera.jpg")
        ]
        .compactMap { $0 }
    }

    // MARK: - Body

    var body: some View {
        List {
            Section {
                headerRow

                ZStack(alignment: .topLeading) {
                    contentArea
                        .listRowInsets(.init())
                        .listRowBackground(Color.clear)

                    if isRecording {
                        RecBadge(elapsed: recElapsedString)
                            .padding(.top, 10)
                            .padding(.leading, 14)
                            .transition(.opacity)
                            .onReceive(
                                Timer.publish(
                                    every: 1,
                                    on: .main,
                                    in: .common
                                )
                                .autoconnect()
                            ) { _ in
                                recTick &+= 1
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 10) {
                    let triple =
                        devicesVM.serviceStatuses[device.id] ??
                        ServiceTriple()

                    LabeledTripleStatusDots(
                        ssh: triple.ssh,
                        hls: triple.hls,
                        http: triple.http,
                        size: 10,
                        spacing: 4
                    )

                    Text("Camera (Libcamera)")
                        .font(.headline)
                        .lineLimit(1)
                }
            }

            ToolbarItemGroup(placement: .navigationBarTrailing) {
                snapshotToolbarButton
                recordingMenu
            }
        }
        .task(id: device.id) {
            print(
                "[CameraView][Lifecycle] APPEAR " +
                "deviceID=\(device.id) host=\(device.host)"
            )


            switch mode {
            case .live:
                beginLiveStartup(reason: "view-appeared")

            case .preview:
                await takeSnapshot(
                    reason: "view-appeared-preview"
                )
            }
        }
        .onChange(of: mode) { newMode in
            switch newMode {
            case .live:
                beginLiveStartup(reason: "mode-live")

            case .preview:
                cancelLiveStartup()
                stopHLS()

                if image == nil {
                    Task {
                        await takeSnapshot(
                            reason: "mode-preview"
                        )
                    }
                }
            }
        }
        .onDisappear {
            print(
                "[CameraView][Lifecycle] DISAPPEAR " +
                "deviceID=\(device.id) host=\(device.host)"
            )

            cancelLiveStartup()
            stopHLS()

            Task {
                do {
                    _ = try await CameraCGI.stopStreamChecked(
                        host: cameraOriginString,
                        timeout: 12
                    )

                    print(
                        "[CameraView][Stream] STOP success " +
                        "host=\(cameraOriginString)"
                    )
                } catch {
                    print(
                        "[CameraView][Stream] STOP failure " +
                        "host=\(device.host) " +
                        "type=\(String(reflecting: type(of: error))) " +
                        "error=\(error.localizedDescription)"
                    )
                }
            }
        }
        .refreshable {
            switch mode {
            case .live:
                await restartLiveStream(
                    reason: "pull-to-refresh"
                )

            case .preview:
                await takeSnapshot(
                    reason: "pull-to-refresh"
                )
            }
        }
        .alert(
            "Camera Error",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: {
                    if !$0 {
                        errorMessage = nil
                        failedOperation = nil
                    }
                }
            )
        ) {
            Button("Dismiss", role: .cancel) {
                errorMessage = nil
                failedOperation = nil
            }

            Button("Retry") {
                retryFailedOperation()
            }
        } message: {
            Text(errorMessage ?? "Unknown camera error.")
        }
    }

    // MARK: - Toolbar Controls

    private var snapshotToolbarButton: some View {
        Button {
            Task {
                await takeSnapshot(
                    reason: "toolbar-snapshot"
                )
            }
        } label: {
            ZStack {
                Image(systemName: "camera.circle")
                    .opacity(
                        isSnapshotLoading
                            ? 0
                            : 1
                    )

                if isSnapshotLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: 26, height: 26)
        }
        .disabled(isSnapshotLoading)
        .accessibilityLabel(
            isSnapshotLoading
                ? "Taking snapshot"
                : "Take snapshot"
        )
    }

    private var recordingMenu: some View {
        Menu {
            Button {
                Task {
                    await startRecording()
                }
            } label: {
                Label(
                    "Start Recording",
                    systemImage: "record.circle"
                )
            }
            .disabled(
                isRecording ||
                isRecordingCommandInFlight
            )

            Button(role: .destructive) {
                Task {
                    await stopRecording()
                }
            } label: {
                Label(
                    "Stop Recording",
                    systemImage: "stop.circle"
                )
            }
            .disabled(
                !isRecording ||
                isRecordingCommandInFlight
            )
        } label: {
            ZStack {
                Image(systemName: "ellipsis.circle")
                    .opacity(
                        isRecordingCommandInFlight
                            ? 0
                            : 1
                    )

                if isRecordingCommandInFlight {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: 26, height: 26)
        }
        .disabled(isRecordingCommandInFlight)
    }

    // MARK: - Header Row

    private var headerRow: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.systemGray6))
                    .frame(width: 44, height: 44)

                Image(systemName: "camera.aperture")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.caption2)

                    Text(
                        device.name.isEmpty
                            ? device.host
                            : device.name
                    )
                    .font(.headline)
                    .foregroundColor(.blue)
                    .lineLimit(1)
                }

                Picker("", selection: $mode) {
                    ForEach(
                        Mode.allCases,
                        id: \.self
                    ) {
                        Text($0.rawValue)
                            .tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                if let lastUpdated {
                    Text(
                        lastUpdated.formatted(
                            date: .abbreviated,
                            time: .omitted
                        )
                    )

                    Text(
                        lastUpdated.formatted(
                            date: .omitted,
                            time: .standard
                        )
                    )
                } else {
                    Text("—")
                    Text("—")
                }
            }
            .font(.caption)
            .foregroundColor(.blue)
            .monospacedDigit()

            Button {
                switch mode {
                case .live:
                    beginLiveStartup(
                        reason: "header-refresh",
                        forceRestart: true
                    )

                case .preview:
                    Task {
                        await takeSnapshot(
                            reason: "header-refresh"
                        )
                    }
                }
            } label: {
                ZStack {
                    Image(systemName: "arrow.clockwise.circle")
                        .font(.title3)
                        .opacity(
                            isBusy
                                ? 0
                                : 1
                        )

                    if isBusy {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.9)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundColor(.blue)
            .disabled(isBusy)
            .accessibilityLabel("Refresh")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(.systemGray6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    Color(.quaternaryLabel),
                    lineWidth: 0.5
                )
        )
        .listRowInsets(
            .init(
                top: 8,
                leading: 16,
                bottom: 8,
                trailing: 16
            )
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        ZStack {
            Rectangle()
                .fill(Color.black)
                .frame(maxWidth: .infinity)
                .frame(height: 320)

            switch mode {
            case .live:
                if let player {
                    VideoPlayer(player: player)
                        .frame(height: 320)
                        .onAppear {
                            player.play()
                            isPlaying = true
                        }
                        .onDisappear {
                            player.pause()
                            isPlaying = false
                        }
                } else {
                    fallbackOrStatus
                }

            case .preview:
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .frame(height: 320)
                        .clipped()
                } else {
                    fallbackOrStatus
                }
            }

            if mode == .preview,
               isSnapshotLoading {
                snapshotLoadingOverlay
            }
        }
    }

    private var snapshotLoadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)

            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

                Text("Capturing snapshot…")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(height: 320)
    }

    private var fallbackOrStatus: some View {
        VStack(spacing: 8) {
            if mode == .live,
               isStreamLoading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

                Text(lastHLSStatus)
                    .font(.caption)
                    .foregroundStyle(
                        .white.opacity(0.72)
                    )
            } else if mode == .preview,
                      isSnapshotLoading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

                Text("Capturing snapshot…")
                    .font(.caption)
                    .foregroundStyle(
                        .white.opacity(0.72)
                    )
            } else {
                Image(
                    systemName:
                        "waveform.badge.exclamationmark"
                )
                .font(.largeTitle)
                .foregroundStyle(
                    .white.opacity(0.7)
                )

                Text(
                    mode == .live
                        ? "No stream"
                        : "No preview"
                )
                .foregroundStyle(
                    .white.opacity(0.7)
                )

                if mode == .live {
                    Text(lastHLSStatus)
                        .font(.caption)
                        .foregroundStyle(
                            .white.opacity(0.6)
                        )
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(height: 320)
        .padding(.horizontal, 24)
    }

    // MARK: - Live Stream

    private func beginLiveStartup(
        reason: String,
        forceRestart: Bool = false
    ) {
        cancelLiveStartup()

        startupTask = Task { @MainActor in
            if forceRestart {
                await restartLiveStream(
                    reason: reason
                )
            } else {
                await prepareLiveStream(
                    reason: reason
                )
            }
        }
    }

    private func cancelLiveStartup() {
        startupTask?.cancel()
        startupTask = nil
    }

    private func prepareLiveStream(
        reason: String
    ) async {
        guard mode == .live else {
            return
        }

        guard !isStreamLoading else {
            print(
                "[CameraView][Stream] START skipped " +
                "reason=\(reason) busy=true"
            )
            return
        }

        isStreamLoading = true
        failedOperation = nil
        errorMessage = nil
        lastHLSStatus = "Starting camera…"

        defer {
            isStreamLoading = false
        }

        print(
            "[CameraView][Stream] START begin " +
            "reason=\(reason) " +
            "device=\(device.name) " +
            "host=\(device.host)"
        )

        do {
            let response = try await CameraCGI.startStreamChecked(
                host: cameraOriginString,
                timeout: 12
            )

            try Task.checkCancellation()

            guard let playlistURL = hlsPlaylistURL else {
                throw URLError(.badURL)
            }

            installPlayer(url: playlistURL)

            lastHLSStatus = "Live"
            lastUpdated = Date()

            await devicesVM.setHLSStatus(
                for: device,
                to: .online
            )

            print(
                "[CameraView][Stream] START success " +
                "cgi=\(response.url.absoluteString) " +
                "playlist=\(playlistURL.absoluteString) " +
                "elapsed=\(String(format: "%.3f", response.elapsed))s"
            )
        } catch is CancellationError {
            print(
                "[CameraView][Stream] START cancelled " +
                "reason=\(reason)"
            )
        } catch {
            stopHLS()

            lastHLSStatus =
                "Stream unavailable"

            failedOperation = .liveStream
            errorMessage = userFacingMessage(
                for: error
            )

            await devicesVM.setHLSStatus(
                for: device,
                to: .offline
            )

            print(
                "[CameraView][Stream] START failure " +
                "reason=\(reason) " +
                "host=\(device.host) " +
                "type=\(String(reflecting: type(of: error))) " +
                "error=\(error.localizedDescription)"
            )
        }
    }
    
    private var hlsPlaylistURL: URL? {
        let rawHost = device.webHost.isEmpty ? device.host : device.webHost
        let trimmedHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedHost.contains("://") {
            guard var components = URLComponents(string: trimmedHost) else {
                return nil
            }

            components.path = "/hls/stream.m3u8"
            components.query = nil
            components.fragment = nil
            return components.url
        }

        var components = URLComponents()
        components.scheme = device.webUsesHTTPS ? "https" : "http"
        components.host = trimmedHost

        let defaultPort = device.webUsesHTTPS ? 443 : 80
        if device.webPort != defaultPort {
            components.port = device.webPort
        }

        components.path = "/hls/stream.m3u8"
        return components.url
    }
    
    private var cameraOriginString: String {
        let rawHost = device.webHost.isEmpty ? device.host : device.webHost
        let trimmedHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedHost.contains("://") {
            return trimmedHost
        }

        let scheme = device.webUsesHTTPS ? "https" : "http"
        let defaultPort = device.webUsesHTTPS ? 443 : 80
        let portSuffix = device.webPort == defaultPort ? "" : ":\(device.webPort)"

        return "\(scheme)://\(trimmedHost)\(portSuffix)"
    }

    private func restartLiveStream(
        reason: String
    ) async {
        guard mode == .live else {
            return
        }

        print(
            "[CameraView][Stream] RESTART begin " +
            "reason=\(reason)"
        )

        stopHLS()

        do {
            _ = try await CameraCGI.stopStreamChecked(
                host: cameraOriginString,
                timeout: 12
            )
        } catch {
            print(
                "[CameraView][Stream] RESTART stop warning " +
                "type=\(String(reflecting: type(of: error))) " +
                "error=\(error.localizedDescription)"
            )
        }

        guard !Task.isCancelled else {
            return
        }

        await prepareLiveStream(
            reason: "\(reason)-start"
        )
    }

    private func installPlayer(
        url: URL
    ) {
        stopHLS()

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(
            playerItem: item
        )

        newPlayer.automaticallyWaitsToMinimizeStalling = true
        newPlayer.preventsDisplaySleepDuringVideoPlayback = true

        playerItemObservation = item.observe(
            \.status,
            options: [.initial, .new]
        ) { item, _ in
            Task { @MainActor in
                switch item.status {
                case .readyToPlay:
                    lastHLSStatus = "Live"
                    lastUpdated = Date()
                    newPlayer.play()
                    isPlaying = true

                    print(
                        "[CameraView][Player] READY " +
                        "url=\(url.absoluteString)"
                    )

                case .failed:
                    let message =
                        item.error?.localizedDescription ??
                        "AVPlayer failed to open the HLS stream."

                    lastHLSStatus =
                        "Playback failed"
                    failedOperation =
                        .liveStream
                    errorMessage =
                        message

                    print(
                        "[CameraView][Player] FAILURE " +
                        "url=\(url.absoluteString) " +
                        "error=\(message)"
                    )

                case .unknown:
                    lastHLSStatus =
                        "Buffering…"

                @unknown default:
                    lastHLSStatus =
                        "Unknown playback state"
                }
            }
        }

        player = newPlayer
        newPlayer.play()
        isPlaying = true
    }

    private func stopHLS() {
        playerItemObservation?.invalidate()
        playerItemObservation = nil

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
    }


    // MARK: - Recording

    private func startRecording() async {
        guard !isRecording else {
            return
        }

        guard !isRecordingCommandInFlight else {
            return
        }

        isRecordingCommandInFlight = true
        failedOperation = nil
        errorMessage = nil

        defer {
            isRecordingCommandInFlight = false
        }

        print(
            "[CameraView][Recording] START begin " +
            "host=\(device.host)"
        )

        do {
            _ = try await CameraCGI.startRecordChecked(
                host: cameraOriginString,
                timeout: 12
            )

            isRecording = true
            recordingStart = Date()
            recTick = 0

            print(
                "[CameraView][Recording] START success"
            )
        } catch {
            isRecording = false
            recordingStart = nil

            failedOperation =
                .startRecording
            errorMessage =
                userFacingMessage(for: error)

            print(
                "[CameraView][Recording] START failure " +
                "type=\(String(reflecting: type(of: error))) " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    private func stopRecording() async {
        guard isRecording else {
            return
        }

        guard !isRecordingCommandInFlight else {
            return
        }

        isRecordingCommandInFlight = true
        failedOperation = nil
        errorMessage = nil

        defer {
            isRecordingCommandInFlight = false
        }

        print(
            "[CameraView][Recording] STOP begin " +
            "host=\(device.host)"
        )

        do {
            _ = try await CameraCGI.stopRecordChecked(
                host: cameraOriginString,
                timeout: 30
            )

            isRecording = false
            recordingStart = nil

            print(
                "[CameraView][Recording] STOP success"
            )
        } catch {
            failedOperation =
                .stopRecording
            errorMessage =
                userFacingMessage(for: error)

            print(
                "[CameraView][Recording] STOP failure " +
                "type=\(String(reflecting: type(of: error))) " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    private var recElapsedString: String {
        _ = recTick

        guard let recordingStart else {
            return "REC • 00:00"
        }

        let elapsed = max(
            0,
            Int(
                Date().timeIntervalSince(
                    recordingStart
                )
            )
        )

        return String(
            format: "REC • %02d:%02d",
            elapsed / 60,
            elapsed % 60
        )
    }

    // MARK: - Snapshot

    private func takeSnapshot(
        reason: String
    ) async {
        guard !isSnapshotLoading else {
            print(
                "[CameraView][Snapshot] skipped " +
                "reason=\(reason) busy=true"
            )
            return
        }

        isSnapshotLoading = true
        failedOperation = nil
        errorMessage = nil

        defer {
            isSnapshotLoading = false
        }

        print(
            "[CameraView][Snapshot] START " +
            "reason=\(reason) " +
            "host=\(device.host)"
        )

        do {
            let snapshot = try await CameraCGI.snapshotChecked(
                host: cameraOriginString,
                timeout: 12
            )

            image = snapshot
            lastUpdated = Date()
            mode = .preview

            print(
                "[CameraView][Snapshot] CGI success " +
                "size=\(Int(snapshot.size.width))x\(Int(snapshot.size.height))"
            )

            return
        } catch {
            print(
                "[CameraView][Snapshot] CGI failure; " +
                "trying static fallbacks " +
                "type=\(String(reflecting: type(of: error))) " +
                "error=\(error.localizedDescription)"
            )
        }

        if let fallbackImage =
            await fetchSnapshotFallback()
        {
            image = fallbackImage
            lastUpdated = Date()
            mode = .preview

            print(
                "[CameraView][Snapshot] FALLBACK success"
            )

            return
        }

        failedOperation = .snapshot
        errorMessage =
            "The snapshot CGI and every configured static snapshot URL failed. The live HLS stream is still available, but the Pi snapshot endpoint must be repaired."

        print(
            "[CameraView][Snapshot] FAILURE " +
            "all endpoints exhausted"
        )
    }

    private func fetchSnapshotFallback()
        async -> UIImage?
    {
        for url in snapshotFallbacks {
            do {
                var request = URLRequest(
                    url: cacheBusted(url)
                )

                request.httpMethod = "GET"
                request.timeoutInterval = 8
                request.cachePolicy =
                    .reloadIgnoringLocalAndRemoteCacheData

                request.setValue(
                    "image/*, */*",
                    forHTTPHeaderField: "Accept"
                )
                request.setValue(
                    "no-cache",
                    forHTTPHeaderField: "Cache-Control"
                )
                request.setValue(
                    "no-cache",
                    forHTTPHeaderField: "Pragma"
                )

                let (data, response) =
                    try await URLSession.shared.data(
                        for: request
                    )

                guard let http =
                    response as? HTTPURLResponse
                else {
                    print(
                        "[CameraView][Snapshot] FALLBACK non-http " +
                        "url=\(url.absoluteString)"
                    )
                    continue
                }

                guard (200...299).contains(
                    http.statusCode
                ) else {
                    print(
                        "[CameraView][Snapshot] FALLBACK http-failure " +
                        "url=\(url.absoluteString) " +
                        "status=\(http.statusCode)"
                    )
                    continue
                }

                guard !data.isEmpty else {
                    print(
                        "[CameraView][Snapshot] FALLBACK empty " +
                        "url=\(url.absoluteString)"
                    )
                    continue
                }

                guard let decoded =
                    UIImage(data: data)
                else {
                    let preview = String(
                        decoding: data.prefix(256),
                        as: UTF8.self
                    )

                    print(
                        "[CameraView][Snapshot] FALLBACK decode-failure " +
                        "url=\(url.absoluteString) " +
                        "contentType=\(http.value(forHTTPHeaderField: "Content-Type") ?? "nil") " +
                        "preview=\(preview.debugDescription)"
                    )
                    continue
                }

                print(
                    "[CameraView][Snapshot] FALLBACK success " +
                    "url=\(url.absoluteString) " +
                    "bytes=\(data.count)"
                )

                return decoded
            } catch {
                print(
                    "[CameraView][Snapshot] FALLBACK transport-failure " +
                    "url=\(url.absoluteString) " +
                    "type=\(String(reflecting: type(of: error))) " +
                    "error=\(error.localizedDescription)"
                )
            }
        }

        return nil
    }

    // MARK: - Retry

    private func retryFailedOperation() {
        let operation = failedOperation

        errorMessage = nil
        failedOperation = nil

        switch operation {
        case .liveStream:
            beginLiveStartup(
                reason: "error-alert-retry",
                forceRestart: true
            )

        case .snapshot:
            Task {
                await takeSnapshot(
                    reason: "error-alert-retry"
                )
            }

        case .startRecording:
            Task {
                await startRecording()
            }

        case .stopRecording:
            Task {
                await stopRecording()
            }

        case nil:
            break
        }
    }

    // MARK: - Error Formatting

    private func userFacingMessage(
        for error: Error
    ) -> String {
        if case let CameraCGIError.httpStatus(
            endpoint,
            url,
            statusCode,
            responsePreview
        ) = error {
            let body = responsePreview ?? ""
            let summary = htmlErrorSummary(
                statusCode: statusCode,
                body: body
            )

            print(
                "[CameraView][Error] endpoint=\(endpoint) " +
                "url=\(url.absoluteString) status=\(statusCode)"
            )

            return summary
        }

        return error.localizedDescription
    }

    private func htmlErrorSummary(
        statusCode: Int,
        body: String
    ) -> String {
        let normalized = body
            .replacingOccurrences(
                of: "<[^>]+>",
                with: " ",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: "\\s+",
                with: " ",
                options: .regularExpression
            )
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        if normalized.isEmpty {
            return "Camera CGI returned HTTP \(statusCode). Check the Apache error log and the CGI script permissions."
        }

        return "Camera CGI returned HTTP \(statusCode): \(String(normalized.prefix(280)))"
    }

    // MARK: - URL Helpers

    private func makeHTTPURL(
        path: String
    ) -> URL? {
        let rawHost = device.webHost.isEmpty ? device.host : device.webHost
        let trimmedHost = rawHost.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        if trimmedHost.contains("://") {
            guard var components = URLComponents(string: trimmedHost) else {
                return nil
            }

            components.path = path
            components.query = nil
            components.fragment = nil
            return components.url
        }

        var components = URLComponents()
        components.scheme = device.webUsesHTTPS ? "https" : "http"
        components.host = trimmedHost

        let defaultPort = device.webUsesHTTPS ? 443 : 80
        if device.webPort != defaultPort {
            components.port = device.webPort
        }

        components.path = path
        return components.url
    }

    private func cacheBusted(
        _ url: URL
    ) -> URL {
        guard var components =
            URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
            )
        else {
            return url
        }

        var queryItems =
            components.queryItems ?? []

        queryItems.append(
            URLQueryItem(
                name: "_camera_ts",
                value: String(
                    Date()
                        .timeIntervalSince1970
                )
            )
        )

        components.queryItems =
            queryItems

        return components.url ?? url
    }
}

// MARK: - Recording Badge

private struct RecBadge: View {
    let elapsed: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)

            Text(elapsed)
                .font(.caption2)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            .ultraThinMaterial,
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(
                    Color.red.opacity(0.5),
                    lineWidth: 0.5
                )
        )
        .foregroundColor(.red)
    }
}
*/

//
//  CameraView.swift
//  SSHSwiftUIDemo
//
//  Apple Camera-style remote Raspberry Pi camera interface.
//

import AVKit
import SwiftUI

struct CameraView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var cameraDiagnosticsPresented = false

    let device: Device

    @StateObject private var viewModel: CameraViewModel

    init(device: Device) {
        self.device = device
        _viewModel = StateObject(
            wrappedValue: CameraViewModel(
                device: device
            )
        )
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topStatusBar
                preview
                captureControls
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(
            isPresented: $cameraDiagnosticsPresented
        ) {
            NavigationStack {
                List {
                    Section("Camera Hardware and Pi Diagnostics") {
                        CameraHardwarePanel(device: device)
                    }
                }
                .navigationTitle("Camera Diagnostics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(
                        placement: .cancellationAction
                    ) {
                        Button("Done") {
                            cameraDiagnosticsPresented = false
                        }
                    }
                }
            }
        }
        .toolbarBackground(.black, for: .navigationBar)
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture(count: 3)
                .onEnded {
                    cameraDiagnosticsPresented = true
                }
        )
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            //await devicesVM.refreshServiceStatuses(
              //  for: device
            //)
            viewModel.appear()
        }
        .onDisappear {
            viewModel.disappear()
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                viewModel.appear()

            case .background:
                viewModel.disappear()

            case .inactive:
                break

            @unknown default:
                break
            }
        }
        .alert(
            "Camera Error",
            isPresented: errorBinding
        ) {
            Button("Retry Stream") {
                viewModel.retryStream()
            }

            Button("Dismiss", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .overlay(alignment: .top) {
            if let notice = viewModel.noticeMessage {
                noticeBanner(notice)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(
                        .move(edge: .top)
                        .combined(with: .opacity)
                    )
                    .task(id: notice) {
                        try? await Task.sleep(
                            for: .seconds(2.2)
                        )

                        guard viewModel.noticeMessage == notice else {
                            return
                        }

                        withAnimation {
                            viewModel.noticeMessage = nil
                        }
                    }
            }
        }
    }

    private var topStatusBar: some View {
        HStack(spacing: 12) {
            let triple =
                devicesVM.serviceStatuses[device.id] ??
                ServiceTriple()

            LabeledTripleStatusDots(
                ssh: triple.ssh,
                hls: triple.hls,
                http: triple.http,
                size: 9,
                spacing: 4
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    device.name.isEmpty
                        ? device.host
                        : device.name
                )
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)

                Text(viewModel.statusText)
                    .font(.caption)
                    .foregroundStyle(
                        viewModel.isRecording
                            ? .red
                            : .white.opacity(0.65)
                    )
            }

            Spacer()

            if viewModel.isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.red)
                        .frame(width: 8, height: 8)

                    Text(viewModel.recordingTimeText)
                        .font(
                            .system(
                                .subheadline,
                                design: .monospaced
                            )
                        )
                        .foregroundStyle(.white)
                }
                .accessibilityElement(
                    children: .combine
                )
                .accessibilityLabel(
                    "Recording \(viewModel.recordingTimeText)"
                )
            }

            Button {
                viewModel.retryStream()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(
                        .white.opacity(0.12),
                        in: Circle()
                    )
            }
            .disabled(viewModel.isPreparingStream)
            .accessibilityLabel("Restart camera stream")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black)
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture(count: 3)
                .onEnded {
                    cameraDiagnosticsPresented = true
                }
        )
    }

    private var preview: some View {
        ZStack {
            Color.black

            if let player = viewModel.player {
                CameraPlayerView(player: player)
                    .ignoresSafeArea(
                        edges: .horizontal
                    )
            } else {
                unavailablePreview
            }

            // Persistent live-feed status and timestamp overlays.
            // These remain visible while the stream is live and do not alter
            // any existing camera controls or navigation behavior.
            liveFeedOverlay

            if viewModel.isPreparingStream {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.1)

                    Text("Preparing camera…")
                        .font(.subheadline)
                        .foregroundStyle(
                            .white.opacity(0.8)
                        )
                }
            }

            if viewModel.isCapturingPhoto {
                Color.white
                    .opacity(0.72)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if viewModel.isRecording {
                VStack {
                    HStack {
                        Text("REC")
                            .font(
                                .caption.weight(.bold)
                            )
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                .red,
                                in: Capsule()
                            )

                        Spacer()
                    }

                    Spacer()
                }
                .padding(16)
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipped()
        .animation(
            .easeOut(duration: 0.12),
            value: viewModel.isCapturingPhoto
        )
    }


    private var liveFeedOverlay: some View {
        VStack {
            HStack(alignment: .top) {
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(0.72)
                        .frame(width: 18, height: 18)

                    Text(viewModel.isPreparingStream ? "CONNECTING" : "LIVE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    .black.opacity(0.58),
                    in: Capsule()
                )

                Spacer()

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(
                            context.date.formatted(
                                date: .abbreviated,
                                time: .omitted
                            )
                        )

                        Text(
                            context.date.formatted(
                                date: .omitted,
                                time: .standard
                            )
                        )
                    }
                    .font(
                        .system(
                            size: 12,
                            weight: .semibold,
                            design: .monospaced
                        )
                    )
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        .black.opacity(0.58),
                        in: RoundedRectangle(
                            cornerRadius: 9,
                            style: .continuous
                        )
                    )
                }
            }

            Spacer()
        }
        .padding(12)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var unavailablePreview: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 40))
                .foregroundStyle(
                    .white.opacity(0.45)
                )

            Text("Camera unavailable")
                .font(.headline)
                .foregroundStyle(.white)

            Text(viewModel.statusText)
                .font(.subheadline)
                .foregroundStyle(
                    .white.opacity(0.58)
                )

            Button("Retry") {
                viewModel.retryStream()
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .frame(maxWidth: .infinity)
    }

    private var captureControls: some View {
        VStack(spacing: 18) {
            modeSelector

            HStack {
                thumbnailButton

                Spacer()

                shutterButton

                Spacer()

                Color.clear
                    .frame(width: 54, height: 54)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 28)

            Text(
                viewModel.mode == .photo
                    ? "Photo"
                    : (
                        viewModel.isRecording
                            ? "Tap to stop recording"
                            : "Video"
                    )
            )
            .font(.caption)
            .foregroundStyle(.white.opacity(0.58))
        }
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(.black)
    }

    private var modeSelector: some View {
        HStack(spacing: 28) {
            ForEach(
                CameraViewModel.CaptureMode.allCases
            ) { mode in
                Button {
                    guard !viewModel.isRecording,
                          !viewModel.isFinalizingRecording else {
                        return
                    }

                    withAnimation(
                        .easeInOut(duration: 0.18)
                    ) {
                        viewModel.mode = mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(
                            .caption.weight(
                                viewModel.mode == mode
                                    ? .bold
                                    : .medium
                            )
                        )
                        .foregroundStyle(
                            viewModel.mode == mode
                                ? .yellow
                                : .white.opacity(0.65)
                        )
                }
                .disabled(
                    viewModel.isRecording ||
                    viewModel.isFinalizingRecording
                )
            }
        }
    }

    private var shutterButton: some View {
        Button {
            viewModel.shutterPressed()
        } label: {
            ZStack {
                Circle()
                    .stroke(
                        .white,
                        lineWidth: 4
                    )
                    .frame(width: 78, height: 78)

                if viewModel.mode == .photo {
                    Circle()
                        .fill(.white)
                        .frame(width: 66, height: 66)
                } else if viewModel.isRecording {
                    RoundedRectangle(
                        cornerRadius: 7,
                        style: .continuous
                    )
                    .fill(.red)
                    .frame(width: 32, height: 32)
                } else {
                    Circle()
                        .fill(.red)
                        .frame(width: 64, height: 64)
                }

                if viewModel.isCapturingPhoto ||
                   viewModel.isFinalizingRecording {
                    ProgressView()
                        .tint(
                            viewModel.mode == .photo
                                ? .black
                                : .white
                        )
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(
            viewModel.isPreparingStream ||
            viewModel.isCapturingPhoto ||
            viewModel.isFinalizingRecording
        )
        .accessibilityLabel(shutterAccessibilityLabel)
    }

    private var thumbnailButton: some View {
        Group {
            if let image = viewModel.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 54, height: 54)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: 8,
                            style: .continuous
                        )
                    )
                    .overlay {
                        RoundedRectangle(
                            cornerRadius: 8,
                            style: .continuous
                        )
                        .stroke(
                            .white.opacity(0.6),
                            lineWidth: 1
                        )
                    }
            } else {
                RoundedRectangle(
                    cornerRadius: 8,
                    style: .continuous
                )
                .fill(.white.opacity(0.12))
                .frame(width: 54, height: 54)
                .overlay {
                    Image(
                        systemName: "photo"
                    )
                    .foregroundStyle(
                        .white.opacity(0.55)
                    )
                }
            }
        }
        .accessibilityLabel(
            "Most recent snapshot"
        )
    }

    private func noticeBanner(
        _ message: String
    ) -> some View {
        HStack(spacing: 9) {
            Image(
                systemName:
                    "checkmark.circle.fill"
            )

            Text(message)
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            .black.opacity(0.82),
            in: Capsule()
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: {
                viewModel.errorMessage != nil
            },
            set: { isPresented in
                if !isPresented {
                    viewModel.errorMessage = nil
                }
            }
        )
    }

    private var shutterAccessibilityLabel: String {
        switch viewModel.mode {
        case .photo:
            return "Take photo"

        case .video:
            return viewModel.isRecording
                ? "Stop recording"
                : "Start recording"
        }
    }
}

