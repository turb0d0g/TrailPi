//
//  process.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  ProcessesViewModel.swift
//  SSHSwiftUIDemo
//
//  Main-actor process screen state, sorting, polling, and safe control flow.
//  iOS 16+
//

import Foundation
import SwiftUI

@MainActor
final class ProcessesViewModel: ObservableObject {
    let device: Device

    @Published private(set) var processes: [RemoteProcess] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var remoteHostname: String?
    @Published private(set) var generatedAt: String?
    @Published private(set) var busyPIDs: Set<Int> = []
    @Published private(set) var termAttemptedPIDs: Set<Int> = []

    @Published var searchText = ""
    @Published var sortColumn: ProcessSortColumn = .cpuPercent
    @Published var sortDirection: ProcessSortDirection = .descending
    @Published var errorMessage: String?
    @Published var pendingProcess: RemoteProcess?

    private let client: ProcessesCGIClient
    private let refreshIntervalNanoseconds: UInt64
    private var pollingTask: Task<Void, Never>?

    init(device: Device, refreshInterval: TimeInterval = 4) {
        self.device = device
        client = ProcessesCGIClient(device: device)
        refreshIntervalNanoseconds = UInt64(max(1, refreshInterval) * 1_000_000_000)

        print(
            "[ProcessesVM][INIT] device=\(device.name) " +
            "webHost=\(device.webHost) refreshInterval=\(max(1, refreshInterval))s"
        )
    }

    var displayName: String {
        let name = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return name
        }

        let webHost = device.webHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if !webHost.isEmpty {
            return webHost
        }

        return device.host
    }

    var isInitialLoading: Bool {
        isRefreshing && processes.isEmpty && lastUpdated == nil
    }

    var displayedProcesses: [RemoteProcess] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered: [RemoteProcess]
        if query.isEmpty {
            filtered = processes
        } else {
            let normalized = query.lowercased()
            filtered = processes.filter { process in
                String(process.pid).contains(normalized) ||
                process.user.lowercased().contains(normalized) ||
                process.status.lowercased().contains(normalized) ||
                process.commandName.lowercased().contains(normalized)
            }
        }

        return filtered.sorted(by: processComparator)
    }

    func start() {
        guard pollingTask == nil else {
            print("[ProcessesVM][POLL] start ignored; poller already running")
            return
        }

        print("[ProcessesVM][POLL] start device=\(displayName)")

        pollingTask = Task { [weak self] in
            guard let self else { return }

            await self.refresh(reason: "initial")

            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: self.refreshIntervalNanoseconds)
                } catch {
                    break
                }

                guard !Task.isCancelled else { break }
                await self.refresh(reason: "automatic")
            }

            print("[ProcessesVM][POLL] task exited device=\(self.displayName)")
        }
    }

    func stop() {
        guard let pollingTask else { return }
        print("[ProcessesVM][POLL] stop device=\(displayName)")
        pollingTask.cancel()
        self.pollingTask = nil
    }

    func refresh(reason: String) async {
        guard !isRefreshing else {
            print("[ProcessesVM][REFRESH] skipped reason=\(reason) alreadyRefreshing=true")
            return
        }

        isRefreshing = true
        print("[ProcessesVM][REFRESH] begin reason=\(reason) device=\(displayName)")
        defer {
            isRefreshing = false
        }

        do {
            let snapshot = try await client.fetchSnapshot()
            guard !Task.isCancelled else {
                print("[ProcessesVM][REFRESH] cancelled after response reason=\(reason)")
                return
            }

            processes = snapshot.processes
            remoteHostname = snapshot.hostname
            generatedAt = snapshot.generatedAt
            lastUpdated = Date()

            let livePIDs = Set(snapshot.processes.map(\.pid))
            termAttemptedPIDs.formIntersection(livePIDs)
            busyPIDs.formIntersection(livePIDs)

            if errorMessage != nil {
                errorMessage = nil
            }

            print(
                "[ProcessesVM][REFRESH] success reason=\(reason) " +
                "count=\(snapshot.processes.count) " +
                "hostname=\(snapshot.hostname ?? "<unknown>")"
            )
        } catch is CancellationError {
            print("[ProcessesVM][REFRESH] cancelled reason=\(reason)")
        } catch {
            let message = error.localizedDescription
            print("[ProcessesVM][REFRESH][ERROR] reason=\(reason) error=\(message)")

            if errorMessage != message {
                errorMessage = message
            }
        }
    }

    func selectSortColumn(_ column: ProcessSortColumn) {
        if sortColumn == column {
            sortDirection.toggle()
        } else {
            sortColumn = column
            sortDirection = defaultDirection(for: column)
        }

        print(
            "[ProcessesVM][SORT] column=\(sortColumn.rawValue) " +
            "direction=\(sortDirection == .ascending ? "ascending" : "descending")"
        )
    }

    func requestTermination(_ process: RemoteProcess) {
        if let protectedReason = process.protectedReason {
            print(
                "[ProcessesVM][CONTROL][BLOCKED] pid=\(process.pid) " +
                "command=\(process.commandName) reason=\(protectedReason)"
            )
            errorMessage = protectedReason
            return
        }

        print(
            "[ProcessesVM][CONTROL] confirmation requested " +
            "pid=\(process.pid) user=\(process.user) command=\(process.commandName)"
        )
        pendingProcess = process
    }

    func dismissPendingProcess() {
        pendingProcess = nil
    }

    func canForceKill(_ process: RemoteProcess) -> Bool {
        termAttemptedPIDs.contains(process.pid) &&
        processes.contains(where: { $0.pid == process.pid })
    }

    func performPendingSignal(_ signal: ProcessSignal) async {
        guard let process = pendingProcess else {
            print("[ProcessesVM][CONTROL][WARN] no pending process")
            return
        }

        pendingProcess = nil
        await performSignal(signal, on: process)
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - Process control

    private func performSignal(_ signal: ProcessSignal, on process: RemoteProcess) async {
        guard process.canRequestTermination else {
            errorMessage = process.protectedReason ?? "This process is protected."
            return
        }

        guard !busyPIDs.contains(process.pid) else {
            print("[ProcessesVM][CONTROL] ignored duplicate pid=\(process.pid)")
            return
        }

        busyPIDs.insert(process.pid)
        print(
            "[ProcessesVM][CONTROL] begin pid=\(process.pid) " +
            "signal=\(signal.rawValue) command=\(process.commandName)"
        )

        defer {
            busyPIDs.remove(process.pid)
        }

        do {
            let response = try await client.sendSignal(pid: process.pid, signal: signal)

            if signal == .terminate {
                termAttemptedPIDs.insert(process.pid)
            } else {
                termAttemptedPIDs.remove(process.pid)
            }

            print(
                "[ProcessesVM][CONTROL] accepted pid=\(process.pid) " +
                "signal=\(signal.rawValue) " +
                "stillRunning=\(response.stillRunning.map { String($0) } ?? "<unknown>")"
            )

            do {
                try await Task.sleep(nanoseconds: 750_000_000)
            } catch {
                return
            }

            await refreshAfterMutation(pid: process.pid, signal: signal)
        } catch {
            let message = error.localizedDescription
            print(
                "[ProcessesVM][CONTROL][ERROR] pid=\(process.pid) " +
                "signal=\(signal.rawValue) error=\(message)"
            )
            errorMessage = message
        }
    }

    private func refreshAfterMutation(pid: Int, signal: ProcessSignal) async {
        for attempt in 1...4 {
            guard !Task.isCancelled else { return }

            if !isRefreshing {
                await refresh(reason: "process-\(signal.rawValue.lowercased())-pid-\(pid)")
                break
            }

            print(
                "[ProcessesVM][CONTROL] waiting for active refresh " +
                "pid=\(pid) attempt=\(attempt)"
            )

            do {
                try await Task.sleep(nanoseconds: 250_000_000)
            } catch {
                return
            }
        }

        let stillExists = processes.contains(where: { $0.pid == pid })
        if !stillExists {
            termAttemptedPIDs.remove(pid)
            print("[ProcessesVM][CONTROL] pid=\(pid) no longer present")
        } else if signal == .terminate {
            print(
                "[ProcessesVM][CONTROL] pid=\(pid) survived SIGTERM; " +
                "SIGKILL is now available on the next control request"
            )
        }
    }

    // MARK: - Sorting

    private func defaultDirection(for column: ProcessSortColumn) -> ProcessSortDirection {
        switch column {
        case .cpuPercent,
             .memoryPercent,
             .virtualMemory,
             .residentMemory,
             .sharedMemory,
             .elapsedTime,
             .pid,
             .priority,
             .nice:
            return .descending

        case .user,
             .status,
             .commandName:
            return .ascending
        }
    }

    private func processComparator(_ lhs: RemoteProcess, _ rhs: RemoteProcess) -> Bool {
        let comparison: ComparisonResult

        switch sortColumn {
        case .pid:
            comparison = compare(lhs.pid, rhs.pid)
        case .user:
            comparison = compare(lhs.user, rhs.user)
        case .priority:
            comparison = compare(lhs.priority, rhs.priority)
        case .nice:
            comparison = compare(lhs.nice, rhs.nice)
        case .virtualMemory:
            comparison = compare(lhs.virtualMemoryKB, rhs.virtualMemoryKB)
        case .residentMemory:
            comparison = compare(lhs.residentMemoryKB, rhs.residentMemoryKB)
        case .sharedMemory:
            comparison = compare(lhs.sharedMemoryKB, rhs.sharedMemoryKB)
        case .status:
            comparison = compare(lhs.status, rhs.status)
        case .cpuPercent:
            comparison = compare(lhs.cpuPercent, rhs.cpuPercent)
        case .memoryPercent:
            comparison = compare(lhs.memoryPercent, rhs.memoryPercent)
        case .elapsedTime:
            comparison = compare(lhs.elapsedSeconds, rhs.elapsedSeconds)
        case .commandName:
            comparison = compare(lhs.commandName, rhs.commandName)
        }

        if comparison == .orderedSame {
            return lhs.pid < rhs.pid
        }

        switch sortDirection {
        case .ascending:
            return comparison == .orderedAscending
        case .descending:
            return comparison == .orderedDescending
        }
    }

    private func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }

    private func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.localizedCaseInsensitiveCompare(rhs)
    }
}
