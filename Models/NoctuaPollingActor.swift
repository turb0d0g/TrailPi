//
//  NoctuaPollingActor.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaPWMSnapshot: Equatable, Sendable {
    let source: String
    let rpm: Int
    let temperatureC: Double
    let voltageV: Double
    let throttledRaw: String
    let undervoltNow: Bool
    let undervoltHistory: Bool
    let mode: NoctuaMode
    let dutyPercent: Int
    let diagnostics: NoctuaFanDiagnostics?
    let rawStatus: NoctuaFanStatus?
    let error: String?

    static func placeholder(source: String, dutyPercent: Int = 40, error: String? = nil) -> NoctuaPWMSnapshot {
        NoctuaPWMSnapshot(
            source: source,
            rpm: 0,
            temperatureC: .nan,
            voltageV: .nan,
            throttledRaw: "0x0",
            undervoltNow: false,
            undervoltHistory: false,
            mode: .auto,
            dutyPercent: dutyPercent,
            diagnostics: nil,
            rawStatus: nil,
            error: error
        )
    }

    static func fromStatus(_ status: NoctuaFanStatus, source: String, fallbackMode: NoctuaMode = .auto) -> NoctuaPWMSnapshot {
        let resolvedMode: NoctuaMode

        switch status.mode {
        case .auto, .manual:
            resolvedMode = status.mode
        case .unknown:
            resolvedMode = fallbackMode == .unknown ? .auto : fallbackMode
        }

        return NoctuaPWMSnapshot(
            source: source,
            rpm: status.rpm,
            temperatureC: status.temperatureC ?? .nan,
            voltageV: status.effectiveCoreVoltage ?? .nan,
            throttledRaw: status.throttledHex ?? status.throttledRaw ?? "0x0",
            undervoltNow: status.undervoltNow,
            undervoltHistory: status.undervoltHistory,
            mode: resolvedMode,
            dutyPercent: status.effectiveDutyPercent ?? 0,
            diagnostics: status.diagnostics,
            rawStatus: status,
            error: nil
        )
    }

    var debugSummary: String {
        """
        source=\(source) \
        rpm=\(rpm) \
        temp=\(temperatureC.isFinite ? String(format: "%.1f", temperatureC) : "nan") \
        V=\(voltageV.isFinite ? String(format: "%.3f", voltageV) : "nan") \
        throttled=\(throttledRaw) \
        undervoltNow=\(undervoltNow) \
        undervoltHistory=\(undervoltHistory) \
        mode=\(mode.rawValue) \
        duty=\(dutyPercent) \
        diagnostics=\(diagnostics != nil) \
        error=\(error ?? "nil")
        """
    }
}

actor NoctuaActor {
    private let device: Device
    private let cgi: FanCGI

    private var continuation: AsyncStream<NoctuaPWMSnapshot>.Continuation?
    private var pollTask: Task<Void, Never>?
    private var isRefreshing = false
    private var lastSnapshot: NoctuaPWMSnapshot

    init(device: Device) {
        self.device = device

        let normalizedHost = device.host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")

        let baseURLString = "http://\(normalizedHost)"
        let baseURL = URL(string: baseURLString)!

        self.cgi = FanCGI(baseURL: baseURL)
        self.lastSnapshot = .placeholder(source: "init")

        print("[NoctuaActor] init device=\(device.name) baseURL=\(baseURL.absoluteString)")
    }

    func stream() -> AsyncStream<NoctuaPWMSnapshot> {
        AsyncStream { continuation in
            Task {
                await self.attach(continuation)
            }

            continuation.onTermination = { @Sendable reason in
                Task {
                    await self.detach(reason: "\(reason)")
                }
            }
        }
    }

    func startPolling(every interval: TimeInterval = 3.0) {
        stop()

        let safeInterval = max(2.0, interval)

        pollTask = Task {
            print("[NoctuaActor] pollTask started interval=\(String(format: "%.3f", safeInterval))")

            while !Task.isCancelled {
                await refreshOnce(source: "pollTick")

                do {
                    try await Task.sleep(nanoseconds: UInt64(safeInterval * 1_000_000_000))
                } catch {
                    print("[NoctuaActor] pollTask sleep cancelled")
                    break
                }
            }

            print("[NoctuaActor] pollTask ended")
        }
    }

    func stop() {
        print("[NoctuaActor] stop()")
        pollTask?.cancel()
        pollTask = nil
    }

    func refreshNow() async {
        await refreshOnce(source: "refreshNow")
    }

    func refreshAll() async {
        await refreshOnce(source: "refreshAll")
    }

    func probe() async {
        await refreshOnce(source: "probe")
    }

    func setAuto() async {
        do {
            print("[NoctuaActor] setAuto begin")
            _ = try await cgi.setAuto()
            await refreshOnce(source: "setAuto")
            print("[NoctuaActor] setAuto complete")
        } catch {
            await emitError(error, source: "setAuto")
        }
    }

    func setManual(duty: Int) async {
        let clamped = Self.clampDuty(duty)

        do {
            print("[NoctuaActor] setManual begin duty=\(clamped)")
            _ = try await cgi.setManual(duty: clamped)
            await refreshOnce(source: "setManual")
            print("[NoctuaActor] setManual complete duty=\(clamped)")
        } catch {
            await emitError(error, source: "setManual")
        }
    }

    func nudge(_ delta: Int) async {
        let current = lastSnapshot.dutyPercent
        let next = Self.clampDuty(current + delta)

        print("[NoctuaActor] nudge delta=\(delta) current=\(current) next=\(next)")
        await setManual(duty: next)
    }

    func stopFan() async {
        do {
            print("[NoctuaActor] stopFan begin")
            _ = try await cgi.stopFan()
            await refreshOnce(source: "stopFan")
            print("[NoctuaActor] stopFan complete")
        } catch {
            await emitError(error, source: "stopFan")
        }
    }

    // MARK: - Compatibility aliases

    func start() {
        startPolling(every: 3.0)
    }

    func start(every interval: TimeInterval) {
        startPolling(every: interval)
    }

    func startAuto() async {
        await setAuto()
    }

    func stopAuto() async {
        await stopFan()
    }

    func set(duty: Int) async {
        await setManual(duty: duty)
    }

    func setManualDuty(_ duty: Int) async {
        await setManual(duty: duty)
    }

    // MARK: - Internals

    private func attach(_ continuation: AsyncStream<NoctuaPWMSnapshot>.Continuation) {
        print("[NoctuaActor] stream continuation attached")
        self.continuation = continuation
        continuation.yield(lastSnapshot)
    }

    private func detach(reason: String) {
        print("[NoctuaActor] stream continuation detached reason=\(reason)")
        continuation = nil
        stop()
    }

    private func refreshOnce(source: String) async {
        if isRefreshing {
            print("[NoctuaActor] refreshOnce skipped source=\(source) alreadyRefreshing=true")
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        print("[NoctuaActor] GET fan_status source=\(source)")

        do {
            let status = try await cgi.status()
            let snapshot = NoctuaPWMSnapshot.fromStatus(status, source: source, fallbackMode: lastSnapshot.mode)
            await emit(snapshot)
        } catch {
            await emitError(error, source: source)
        }
    }

    private func emitError(_ error: Error, source: String) async {
        let message = Self.describe(error)
        print("[NoctuaActor] refresh/control failed source=\(source) err=\(message)")

        let snapshot = NoctuaPWMSnapshot(
            source: source,
            rpm: lastSnapshot.rpm,
            temperatureC: lastSnapshot.temperatureC,
            voltageV: lastSnapshot.voltageV,
            throttledRaw: lastSnapshot.throttledRaw,
            undervoltNow: lastSnapshot.undervoltNow,
            undervoltHistory: lastSnapshot.undervoltHistory,
            mode: lastSnapshot.mode == .unknown ? .auto : lastSnapshot.mode,
            dutyPercent: lastSnapshot.dutyPercent,
            diagnostics: lastSnapshot.diagnostics,
            rawStatus: lastSnapshot.rawStatus,
            error: message
        )

        await emit(snapshot)
    }

    private func emit(_ snapshot: NoctuaPWMSnapshot) async {
        lastSnapshot = snapshot

        print("[NoctuaActor] emit \(snapshot.debugSummary)")

        continuation?.yield(snapshot)
    }

    private static func clampDuty(_ duty: Int) -> Int {
        min(100, max(0, duty))
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription {
            return description
        }

        let nsError = error as NSError

        if nsError.domain == NSURLErrorDomain {
            return """
            NSURLErrorDomain code=\(nsError.code) \
            description=\(nsError.localizedDescription) \
            failingURL=\(nsError.userInfo[NSURLErrorFailingURLErrorKey] ?? "nil") \
            failingURLString=\(nsError.userInfo[NSURLErrorFailingURLStringErrorKey] ?? "nil")
            """
        }

        return String(describing: error)
    }
}

typealias NoctuaPollingActor = NoctuaActor
