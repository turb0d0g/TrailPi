//
//  FanRPMViewModel.swift
//  SSHSwiftUIDemo
//

import Foundation
import SwiftUI

@MainActor
final class FanRPMViewModel: ObservableObject {
    typealias RPMStatus = FanCGI.FanRPMStatus

    @Published private(set) var status: RPMStatus?
    @Published private(set) var rpm: Int = 0
    @Published private(set) var tachGPIO: Int?
    @Published private(set) var pulsesPerRev: Int?
    @Published private(set) var pulses: Int?
    @Published private(set) var changes: Int?
    @Published private(set) var high: Int?
    @Published private(set) var low: Int?
    @Published private(set) var elapsed: Double?
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    private let cgi: FanCGI
    private var pollTask: Task<Void, Never>?

    init(device: Device) {
        let normalizedHost = device.host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")

        let baseURL = URL(string: "http://\(normalizedHost)")!

        self.cgi = FanCGI(baseURL: baseURL)

        print("[FanRPMViewModel] init device=\(device.name) baseURL=\(baseURL.absoluteString)")
    }

    init(cgi: FanCGI) {
        self.cgi = cgi
        print("[FanRPMViewModel] init custom FanCGI")
    }

    deinit {
        print("[FanRPMViewModel] deinit")
        pollTask?.cancel()
    }

    func refresh() async {
        if isLoading {
            print("[FanRPMViewModel] refresh skipped alreadyLoading=true")
            return
        }

        isLoading = true
        defer { isLoading = false }

        print("[FanRPMViewModel] refresh begin")

        do {
            let next = try await cgi.tachStatus()
            apply(next)
            print("[FanRPMViewModel] refresh success \(next.debugSummary)")
        } catch {
            let message = Self.describe(error)
            self.lastError = message
            print("[FanRPMViewModel] refresh failed err=\(message)")
        }
    }

    func startPolling(every interval: TimeInterval = 3.0) {
        stopPolling()

        let safeInterval = max(2.0, interval)

        pollTask = Task { [weak self] in
            print("[FanRPMViewModel] polling START interval=\(String(format: "%.3f", safeInterval))")

            while !Task.isCancelled {
                await self?.refresh()

                do {
                    try await Task.sleep(nanoseconds: UInt64(safeInterval * 1_000_000_000))
                } catch {
                    print("[FanRPMViewModel] polling sleep cancelled")
                    break
                }
            }

            print("[FanRPMViewModel] polling END")
        }
    }

    func stopPolling() {
        print("[FanRPMViewModel] stopPolling")
        pollTask?.cancel()
        pollTask = nil
    }

    private func apply(_ status: RPMStatus) {
        self.status = status
        self.rpm = status.rpm
        self.tachGPIO = status.tachGPIO
        self.pulsesPerRev = status.pulsesPerRev
        self.pulses = status.pulses
        self.changes = status.changes
        self.high = status.high
        self.low = status.low
        self.elapsed = status.elapsed

        if let error = status.error, !error.isEmpty {
            self.lastError = error
        } else {
            self.lastError = nil
        }

        print("""
        [FanRPMViewModel] apply \
        rpm=\(rpm) \
        tachGPIO=\(tachGPIO.map { String($0) } ?? "nil") \
        pulsesPerRev=\(pulsesPerRev.map { String($0) } ?? "nil") \
        pulses=\(pulses.map { String($0) } ?? "nil") \
        changes=\(changes.map { String($0) } ?? "nil") \
        elapsed=\(elapsed.map { String(format: "%.6f", $0) } ?? "nil") \
        lastError=\(lastError ?? "nil")
        """)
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
