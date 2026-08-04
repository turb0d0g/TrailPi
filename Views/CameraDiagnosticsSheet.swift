//
//  CameraDiagnosticsTriggerModifier.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//


import AVFoundation
import SwiftUI
import UIKit

struct CameraDiagnosticsTriggerModifier: ViewModifier {
    let device: Device
    @ObservedObject var cameraViewModel: CameraViewModel
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture(count: 3).onEnded {
                    print("[CameraDiagnostics] triple tap host=\(device.host)")
                    isPresented = true
                }
            )
            .sheet(isPresented: $isPresented) {
                CameraDiagnosticsSheet(
                    device: device,
                    cameraViewModel: cameraViewModel
                )
            }
    }
}

@MainActor
final class CameraLiveDiagnosticsViewModel: ObservableObject {
    struct Probe: Identifiable {
        let id = UUID()
        let url: URL
        let reachable: Bool
        let status: Int?
        let contentType: String?
        let playlistBytes: Int
        let playlistLatencyMS: Double
        let mediaSequence: Int?
        let targetDuration: Double?
        let segmentCount: Int
        let latestSegment: String?
        let segmentReachable: Bool?
        let segmentStatus: Int?
        let segmentBytes: Int?
        let segmentLatencyMS: Double?
        let hasEndList: Bool
        let preview: String
        let error: String?
    }

    @Published private(set) var probes: [Probe] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var refreshDuration: TimeInterval?
    @Published private(set) var refreshCount = 0
    @Published private(set) var consecutiveFailures = 0
    @Published private(set) var errorMessage: String?

    private let device: Device
    private var task: Task<Void, Never>?

    init(device: Device) {
        self.device = device
    }

    deinit {
        task?.cancel()
    }

    func start() {
        stop()
        task = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRefreshing = false
    }

    func refresh() async {
        guard !isRefreshing else { return }
        let started = Date()
        isRefreshing = true
        refreshCount += 1
        defer {
            refreshDuration = Date().timeIntervalSince(started)
            isRefreshing = false
        }

        var values: [Probe] = []
        for url in CameraCGI.candidateHLSURLs(for: device) {
            guard !Task.isCancelled else { return }
            values.append(await probe(url))
        }

        probes = values
        if values.contains(where: \.reachable) {
            lastSuccess = Date()
            consecutiveFailures = 0
            errorMessage = nil
        } else {
            consecutiveFailures += 1
            errorMessage = values.compactMap(\.error).joined(separator: " | ")
        }
    }

    private func probe(_ url: URL) async -> Probe {
        let started = Date()
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue(
                "application/vnd.apple.mpegurl, application/x-mpegURL, */*",
                forHTTPHeaderField: "Accept"
            )

            let (data, response) = try await URLSession.shared.data(for: request)
            let latency = Date().timeIntervalSince(started) * 1_000
            guard let http = response as? HTTPURLResponse else {
                return failed(url, latency, "Non-HTTP response")
            }

            let text = String(decoding: data, as: UTF8.self)
            let lines = text
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

            let sequence = lines
                .first { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") }
                .flatMap {
                    Int($0.replacingOccurrences(
                        of: "#EXT-X-MEDIA-SEQUENCE:",
                        with: ""
                    ))
                }

            let target = lines
                .first { $0.hasPrefix("#EXT-X-TARGETDURATION:") }
                .flatMap {
                    Double($0.replacingOccurrences(
                        of: "#EXT-X-TARGETDURATION:",
                        with: ""
                    ))
                }

            let segments = lines.filter {
                !$0.isEmpty &&
                !$0.hasPrefix("#") &&
                ($0.lowercased().contains(".ts") ||
                 $0.lowercased().contains(".m4s"))
            }

            var segmentReachable: Bool?
            var segmentStatus: Int?
            var segmentBytes: Int?
            var segmentLatency: Double?

            if let latest = segments.last,
               let segmentURL = URL(string: latest, relativeTo: url)?.absoluteURL {
                let segmentStarted = Date()
                do {
                    var segmentRequest = URLRequest(url: segmentURL)
                    segmentRequest.timeoutInterval = 8
                    segmentRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                    let (segmentData, segmentResponse) =
                        try await URLSession.shared.data(for: segmentRequest)
                    segmentLatency = Date().timeIntervalSince(segmentStarted) * 1_000
                    segmentBytes = segmentData.count
                    if let segmentHTTP = segmentResponse as? HTTPURLResponse {
                        segmentStatus = segmentHTTP.statusCode
                        segmentReachable =
                            (200...299).contains(segmentHTTP.statusCode) &&
                            !segmentData.isEmpty
                    } else {
                        segmentReachable = false
                    }
                } catch {
                    segmentLatency = Date().timeIntervalSince(segmentStarted) * 1_000
                    segmentReachable = false
                }
            }

            let valid =
                (200...299).contains(http.statusCode) &&
                text.contains("#EXTM3U") &&
                !segments.isEmpty

            return Probe(
                url: url,
                reachable: valid,
                status: http.statusCode,
                contentType: http.value(forHTTPHeaderField: "Content-Type"),
                playlistBytes: data.count,
                playlistLatencyMS: latency,
                mediaSequence: sequence,
                targetDuration: target,
                segmentCount: segments.count,
                latestSegment: segments.last,
                segmentReachable: segmentReachable,
                segmentStatus: segmentStatus,
                segmentBytes: segmentBytes,
                segmentLatencyMS: segmentLatency,
                hasEndList: lines.contains("#EXT-X-ENDLIST"),
                preview: String(text.prefix(2_000)),
                error: valid ? nil : "Invalid or empty HLS playlist"
            )
        } catch {
            return failed(
                url,
                Date().timeIntervalSince(started) * 1_000,
                error.localizedDescription
            )
        }
    }

    private func failed(
        _ url: URL,
        _ latency: Double,
        _ message: String
    ) -> Probe {
        Probe(
            url: url,
            reachable: false,
            status: nil,
            contentType: nil,
            playlistBytes: 0,
            playlistLatencyMS: latency,
            mediaSequence: nil,
            targetDuration: nil,
            segmentCount: 0,
            latestSegment: nil,
            segmentReachable: nil,
            segmentStatus: nil,
            segmentBytes: nil,
            segmentLatencyMS: nil,
            hasEndList: false,
            preview: "",
            error: message
        )
    }
}

struct CameraDiagnosticsSheet: View {
    let device: Device
    @ObservedObject var cameraViewModel: CameraViewModel

    @StateObject private var diagnostics: CameraLiveDiagnosticsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    init(device: Device, cameraViewModel: CameraViewModel) {
        self.device = device
        self.cameraViewModel = cameraViewModel
        _diagnostics = StateObject(
            wrappedValue: CameraLiveDiagnosticsViewModel(device: device)
        )
    }

    var body: some View {
        NavigationStack {
            List {
                summarySection
                playerSection
                playlistSection
                appStateSection

                Section("Camera Hardware") {
                    CameraHardwarePanel(host: device.host)
                }

                conclusionsSection

                Section("Raw Report") {
                    Text(report)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Camera Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await diagnostics.refresh() }
                    } label: {
                        diagnostics.isRefreshing
                            ? AnyView(ProgressView())
                            : AnyView(Image(systemName: "arrow.clockwise"))
                    }
                    .disabled(diagnostics.isRefreshing)
                }
            }
            .task { diagnostics.start() }
            .onDisappear { diagnostics.stop() }
            .safeAreaInset(edge: .bottom) {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    Label(
                        copied ? "Diagnostics Copied" : "Copy Diagnostics",
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .background(.bar)
            }
        }
    }

    private var summarySection: some View {
        Section("Live Health — 1 Second") {
            statusRow("AVPlayer", playerState, playerHealthy)
            statusRow(
                "Playlist",
                "\(diagnostics.probes.filter(\.reachable).count)/\(diagnostics.probes.count)",
                diagnostics.probes.contains(where: \.reachable)
            )
            statusRow(
                "Latest Segment",
                "\(diagnostics.probes.filter { $0.segmentReachable == true }.count)/\(diagnostics.probes.count)",
                diagnostics.probes.contains { $0.segmentReachable == true }
            )
            statusRow(
                "Live Manifest",
                diagnostics.probes.contains { $0.reachable && $0.hasEndList }
                    ? "ENDLIST FOUND"
                    : "LIVE",
                !diagnostics.probes.contains { $0.reachable && $0.hasEndList }
            )
            row("Refresh", duration(diagnostics.refreshDuration))
            row("Refresh Count", "\(diagnostics.refreshCount)")
            row("Failures", "\(diagnostics.consecutiveFailures)")
            row("Last Success", date(diagnostics.lastSuccess))

            if let error = diagnostics.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var playerSection: some View {
        Section("AVPlayer") {
            row("Player Exists", cameraViewModel.player == nil ? "NO" : "YES")
            row("Time Control", playerState)
            row("Item Status", itemStatus)
            row(
                "Waiting Reason",
                cameraViewModel.player?.reasonForWaitingToPlay?.rawValue ?? "NONE"
            )
            row("Current Time", currentTime)
            row("Buffered Ahead", bufferedAhead)
            row(
                "Playback Rate",
                cameraViewModel.player.map { String(format: "%.2f", $0.rate) }
                    ?? "UNAVAILABLE"
            )

            if let error = cameraViewModel.player?.currentItem?.error {
                Text(error.localizedDescription)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var playlistSection: some View {
        Section("HLS Playlists and Segments") {
            if diagnostics.probes.isEmpty {
                Text("No probes completed.")
                    .foregroundStyle(.secondary)
            }

            ForEach(diagnostics.probes) { probe in
                DisclosureGroup {
                    row("HTTP", probe.status.map(String.init) ?? "NO RESPONSE")
                    row("Content Type", probe.contentType ?? "UNAVAILABLE")
                    row("Playlist Bytes", "\(probe.playlistBytes)")
                    row("Playlist Latency", String(format: "%.0f ms", probe.playlistLatencyMS))
                    row("Media Sequence", probe.mediaSequence.map(String.init) ?? "UNAVAILABLE")
                    row(
                        "Target Duration",
                        probe.targetDuration.map { String(format: "%.1f s", $0) }
                            ?? "UNAVAILABLE"
                    )
                    row("Segments", "\(probe.segmentCount)")
                    row("ENDLIST", probe.hasEndList ? "YES" : "NO")
                    row("Latest Segment", probe.latestSegment ?? "UNAVAILABLE")
                    row("Segment HTTP", probe.segmentStatus.map(String.init) ?? "UNAVAILABLE")
                    row("Segment Bytes", probe.segmentBytes.map(String.init) ?? "UNAVAILABLE")
                    row(
                        "Segment Latency",
                        probe.segmentLatencyMS.map { String(format: "%.0f ms", $0) }
                            ?? "UNAVAILABLE"
                    )

                    if let error = probe.error {
                        Text(error)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }

                    if !probe.preview.isEmpty {
                        DisclosureGroup("Manifest Preview") {
                            Text(probe.preview)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                } label: {
                    Label(
                        probe.url.absoluteString,
                        systemImage: probe.reachable
                            ? "checkmark.circle.fill"
                            : "xmark.octagon.fill"
                    )
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(probe.reachable ? Color.green : Color.red)
                }
            }
        }
    }

    private var appStateSection: some View {
        Section("CameraView State") {
            row("Device", device.name.isEmpty ? device.host : device.name)
            row("Host", device.host)
            row("Status", cameraViewModel.statusText)
            row("Active URL", cameraViewModel.activeStreamURL?.absoluteString ?? "NONE")
            row("Preparing", yesNo(cameraViewModel.isPreparingStream))
            row("Capturing Photo", yesNo(cameraViewModel.isCapturingPhoto))
            row("Recording", yesNo(cameraViewModel.isRecording))
            row("Finalizing", yesNo(cameraViewModel.isFinalizingRecording))
            row("Elapsed", String(format: "%.1f s", cameraViewModel.recordingElapsed))
            row("Mode", cameraViewModel.mode.rawValue)
            row("Thumbnail", cameraViewModel.thumbnail == nil ? "NONE" : "AVAILABLE")

            if let error = cameraViewModel.errorMessage {
                Text(error)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var conclusionsSection: some View {
        Section("Diagnostic Conclusions") {
            check("AVPlayer exists", cameraViewModel.player != nil)
            check(
                "Player item ready",
                cameraViewModel.player?.currentItem?.status == .readyToPlay
            )
            check(
                "Valid playlist responds",
                diagnostics.probes.contains(where: \.reachable)
            )
            check(
                "Current segment responds",
                diagnostics.probes.contains { $0.segmentReachable == true }
            )
            check(
                "Manifest is live",
                !diagnostics.probes.contains { $0.reachable && $0.hasEndList }
            )
            check("No CameraView error", cameraViewModel.errorMessage == nil)

            Text(
                "Read-only diagnostics only. This sheet never starts, stops, " +
                "restarts, repairs, kills, or modifies the HLS stream."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func statusRow(
        _ title: String,
        _ value: String,
        _ passes: Bool
    ) -> some View {
        LabeledContent(title) {
            Label(
                value,
                systemImage: passes
                    ? "checkmark.circle.fill"
                    : "xmark.octagon.fill"
            )
            .font(.system(.subheadline, design: .monospaced))
            .foregroundStyle(passes ? Color.green : Color.red)
        }
    }

    private func check(_ text: String, _ passes: Bool) -> some View {
        Label(
            text,
            systemImage: passes
                ? "checkmark.circle.fill"
                : "xmark.octagon.fill"
        )
        .foregroundStyle(passes ? Color.green : Color.red)
    }

    private var playerState: String {
        guard let player = cameraViewModel.player else { return "MISSING" }
        switch player.timeControlStatus {
        case .paused: return "PAUSED"
        case .waitingToPlayAtSpecifiedRate: return "WAITING"
        case .playing: return "PLAYING"
        @unknown default: return "UNKNOWN"
        }
    }

    private var itemStatus: String {
        guard let status = cameraViewModel.player?.currentItem?.status else {
            return "NO ITEM"
        }
        switch status {
        case .unknown: return "UNKNOWN"
        case .readyToPlay: return "READY"
        case .failed: return "FAILED"
        @unknown default: return "UNKNOWN"
        }
    }

    private var playerHealthy: Bool {
        cameraViewModel.player?.currentItem?.status == .readyToPlay &&
        cameraViewModel.player?.timeControlStatus != .paused
    }

    private var currentTime: String {
        guard let seconds = cameraViewModel.player?.currentTime().seconds,
              seconds.isFinite else {
            return "UNAVAILABLE"
        }
        return String(format: "%.2f s", seconds)
    }

    private var bufferedAhead: String {
        guard let player = cameraViewModel.player,
              let range = player.currentItem?
                .loadedTimeRanges.last?.timeRangeValue else {
            return "UNAVAILABLE"
        }

        let current = player.currentTime().seconds
        let end = range.start.seconds + range.duration.seconds
        guard current.isFinite, end.isFinite else { return "INDEFINITE" }
        return String(format: "%.2f s", max(0, end - current))
    }

    private func yesNo(_ value: Bool) -> String {
        value ? "YES" : "NO"
    }

    private func duration(_ value: TimeInterval?) -> String {
        guard let value else { return "NOT RECORDED" }
        return String(format: "%.0f ms", value * 1_000)
    }

    private func date(_ value: Date?) -> String {
        value?.formatted(date: .abbreviated, time: .standard) ?? "NEVER"
    }

    private var report: String {
        let probeReports: [String] = diagnostics.probes.map { probe -> String in
            let httpStatus = probe.status.map { String($0) } ?? "none"
            let mediaSequence = probe.mediaSequence.map { String($0) } ?? "none"
            let targetDuration = probe.targetDuration.map { String($0) } ?? "none"
            let segmentReachable: String

            if let reachable = probe.segmentReachable {
                segmentReachable = reachable ? "true" : "false"
            } else {
                segmentReachable = "unknown"
            }

            let segmentHTTP = probe.segmentStatus.map { String($0) } ?? "none"
            let segmentBytes = probe.segmentBytes.map { String($0) } ?? "none"

            return """
            URL: \(probe.url.absoluteString)
            Reachable: \(probe.reachable)
            HTTP: \(httpStatus)
            Playlist bytes: \(probe.playlistBytes)
            Playlist latency: \(String(format: "%.0f", probe.playlistLatencyMS)) ms
            Media sequence: \(mediaSequence)
            Target duration: \(targetDuration)
            Segments: \(probe.segmentCount)
            Latest segment: \(probe.latestSegment ?? "none")
            Segment reachable: \(segmentReachable)
            Segment HTTP: \(segmentHTTP)
            Segment bytes: \(segmentBytes)
            ENDLIST: \(probe.hasEndList)
            Error: \(probe.error ?? "none")
            """
        }

        let probeText: String = probeReports.joined(
            separator: "\n\n"
        )

        return """
        CAMERA DIAGNOSTICS
        Generated: \(Date().formatted(date: .abbreviated, time: .standard))
        Device: \(device.name)
        Host: \(device.host)
        Status: \(cameraViewModel.statusText)
        Active URL: \(cameraViewModel.activeStreamURL?.absoluteString ?? "none")
        Player: \(playerState)
        Item: \(itemStatus)
        Current time: \(currentTime)
        Buffered ahead: \(bufferedAhead)
        Preparing: \(cameraViewModel.isPreparingStream)
        Capturing: \(cameraViewModel.isCapturingPhoto)
        Recording: \(cameraViewModel.isRecording)
        Finalizing: \(cameraViewModel.isFinalizingRecording)
        Mode: \(cameraViewModel.mode.rawValue)
        Error: \(cameraViewModel.errorMessage ?? "none")
        Refresh count: \(diagnostics.refreshCount)
        Consecutive failures: \(diagnostics.consecutiveFailures)

        \(probeText)
        """
    }
}
