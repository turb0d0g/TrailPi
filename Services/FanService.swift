//
//  FanService.swift
//  SSHSwiftUIDemo
//

//
//  FanService.swift
//  SSHSwiftUIDemo
//
//  Polls the merged fan_status.cgi endpoint once per interval and publishes:
//  - the existing NoctuaFanStatus for compatibility
//  - the full FanStatusEnvelope including nested Witty Pi power telemetry
//

//
//  FanService.swift
//  SSHSwiftUIDemo
//
//  Polls the isolated fan_status.cgi endpoint and publishes only
//  NoctuaFanStatus. Power-source telemetry is handled separately by
//  PowerSourceCGI / NoctuaPWMViewModel.
//

import Combine
import Foundation
import OSLog

@MainActor
public final class FanService {
    private let fan: FanCGI

    private let logger = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "FanService"
    )

    private let statusSubject = PassthroughSubject<NoctuaFanStatus, Never>()
    private var pollingTask: Task<Void, Never>?

    init(fan: FanCGI) {
        self.fan = fan
        logger.log("[FanService] init")
    }

    deinit {
        pollingTask?.cancel()
        logger.log("[FanService] deinit -> cancelled")
    }

    /// Starts polling and returns the stream of real fan-controller samples.
    /// Failed requests are logged and skipped; the service never fabricates RPM.
    func statusPublisher(
        interval: TimeInterval = 2.0
    ) -> AnyPublisher<NoctuaFanStatus, Never> {
        start(interval: interval)
        return statusSubject.eraseToAnyPublisher()
    }

    public func start(interval: TimeInterval = 2.0) {
        let safeInterval = max(1.0, interval)
        let sleepNanoseconds = UInt64(safeInterval * 1_000_000_000.0)

        logger.debug(
            "[FanService] start interval=\(safeInterval, privacy: .public)s"
        )

        pollingTask?.cancel()

        let task: Task<Void, Never> = Task { [weak self] in
            guard let self else { return }
            await self.runPollingLoop(sleepNanoseconds: sleepNanoseconds)
        }

        pollingTask = task
    }

    public func stop() {
        logger.log("[FanService] stop")
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: - Polling

    private func runPollingLoop(sleepNanoseconds: UInt64) async {
        logger.log("[FanService] poll loop START")

        while !Task.isCancelled {
            let started = ContinuousClock.now

            do {
                let status = try await fan.status()

                guard !Task.isCancelled else { break }

                statusSubject.send(status)

                let elapsed = started.duration(to: ContinuousClock.now)
                let latencyMilliseconds = Self.milliseconds(from: elapsed)
                let rpm = status.rpm

                logger.debug(
                    "[FanService] poll OK rpm=\(rpm, privacy: .public) latencyMs=\(latencyMilliseconds, privacy: .public)"
                )
            } catch is CancellationError {
                break
            } catch {
                let errorDescription = String(describing: error)

                logger.error(
                    "[FanService] poll FAILED error=\(errorDescription, privacy: .public)"
                )
                // Preserve the last real sample. Never publish a fabricated zero.
            }

            guard !Task.isCancelled else { break }

            do {
                try await Task.sleep(nanoseconds: sleepNanoseconds)
            } catch {
                break
            }
        }

        logger.log("[FanService] poll loop END")
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        let secondsMilliseconds = Double(components.seconds) * 1_000.0
        let attosecondsMilliseconds =
            Double(components.attoseconds) / 1_000_000_000_000_000.0

        return secondsMilliseconds + attosecondsMilliseconds
    }
}
