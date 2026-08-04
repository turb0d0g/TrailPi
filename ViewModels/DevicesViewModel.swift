//
//  DevicesViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//

//
//  DevicesViewModel.swift
//  SSHSwiftUIDemo
//
//  Single-flight refresh + debounced store mirroring.
//  Leak-proof global MemoryProfiler subscription.
//  iOS 16+
//
//  Fixes (2026-01-09):
//   - ARCTracker unregister/register hopped onto @MainActor (for main-actor-isolated tracker builds)
//   - Prober restored in-file so it’s always in scope
//   - Timeouts.default referenced explicitly (no inference failure)
//

import Foundation
import Combine
import Network
import SwiftUI

@MainActor
final class DevicesViewModel: ObservableObject {

    // MARK: - Published

    @Published private(set) var devices: [Device] = []
    @Published private(set) var serviceStatuses: [UUID: ServiceTriple] = [:]
    @Published var isGlobalProbingSuspended: Bool = false

    // MARK: - Memory (from global MemoryProfiler)

    @Published private(set) var memoryLatest: MemorySnapshot? = nil
    @Published private(set) var memoryRing: [MemorySnapshot] = []
    private let memoryRingCapacity: Int = 120

    @Published var isMemorySubscriptionEnabled: Bool = true {
        didSet {
            if isMemorySubscriptionEnabled {
                attachToGlobalMemoryProfiler(reason: "toggle_on")
            } else {
                detachFromGlobalMemoryProfiler(reason: "toggle_off")
            }
        }
    }

    // MARK: - Dependencies

    let store: DeviceStore
    private weak var router: NavigationRouter?

    // MARK: - Internals

    private var cancellables = Set<AnyCancellable>()

    private var singleFlightTask: Task<Void, Never>?
    private var refreshRequestedWhileRunning: Bool = false
    private var lastRefreshStamp: (reason: String, time: TimeInterval) = ("", 0)

    // ✅ ARC lifecycle tracking (optional)
    private var arcHook: DeinitHook?

    // ✅ Global memory subscription task
    private var memoryConsumeTask: Task<Void, Never>?

    // MARK: - Init

    init(router: NavigationRouter, store: DeviceStore) {
        self.router = router
        self.store = store

        // ✅ ARC tracking — DeinitHook is sync/nonisolated: hop to MainActor explicitly.
        let obj: AnyObject = self
        self.arcHook = DeinitHook {
            Task { @MainActor in
                await ARCTracker.shared.unregister(obj)
            }
        }
        Task { @MainActor in
            await ARCTracker.shared.register(obj, note: String(reflecting: type(of: obj)))
        }

        // Mirror store.devices -> vm.devices (debounced to avoid probe storms)
        store.$devices
            .receive(on: RunLoop.main)
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] newDevices in
                guard let self else { return }
                self.devices = newDevices
                self.seedStatusesForNewDevices(newDevices)
            }
            .store(in: &cancellables)

        // Seed statuses for anything already present
        self.devices = store.devices
        seedStatusesForNewDevices(store.devices)

        // ✅ Subscribe to GLOBAL profiler (does not start it)
        attachToGlobalMemoryProfiler(reason: "init")
    }

    deinit {
        print("[DEINIT] \(String(describing: Self.self))")
        print("[DevicesVM] deinit → cancel singleFlightTask + memoryConsumeTask + cancellables")

        singleFlightTask?.cancel()
        singleFlightTask = nil

        memoryConsumeTask?.cancel()
        memoryConsumeTask = nil

        cancellables.removeAll()
        // arcHook fires automatically and unregisters (on MainActor)
    }

    // MARK: - Navigation

    func select(_ device: Device) {
        guard let router else {
            print("[DevicesVM][WARN] router=nil select ignored")
            return
        }
        router.goToDeviceDetail(device)
    }

    func goToAddDevice() {
        guard let router else {
            print("[DevicesVM][WARN] router=nil goToAddDevice ignored")
            return
        }
        router.goToAddDevice()
    }

    // MARK: - Add / Delete

    func add(_ device: Device) {
        Task { [weak self] in
            guard let self else { return }

            _ = await self.store.add(device)
            await self.store.saveNow()

            await MainActor.run {
                self.serviceStatuses[device.id] = self.serviceStatuses[device.id] ?? ServiceTriple()
                self.requestRefresh(.single(device), reason: "add(device)")
            }
        }
    }

    func delete(at offsets: IndexSet) {
        // Keychain cleanup first (sync)
        for idx in offsets where devices.indices.contains(idx) {
            let d = devices[idx]
            let account = "\(d.username)@\(d.host):\(d.port)"
            do {
                try KeychainService.delete(account: account)
                print("[DevicesVM] Deleted password for \(account)")
            } catch {
                print("[DevicesVM] Keychain delete failed for \(account): \(error)")
            }
            serviceStatuses[d.id] = nil
        }

        Task { [weak self] in
            guard let self else { return }
            await self.store.remove(at: offsets)
            // mirror updates via store.$devices
        }
    }

    // MARK: - Refresh API (use THIS from Views)

    enum RefreshTarget: Equatable {
        case all
        case single(Device)
    }

    /// Call from views. Coalesces duplicate triggers and prevents overlapping refreshes.
    func requestRefresh(_ target: RefreshTarget = .all, reason: String) {
        if Task.isCancelled { return }

        // Backoff global probing if suspended (detail screen)
        if isGlobalProbingSuspended, target == .all {
            print("[DevicesVM] requestRefresh(all) IGNORED (global probing suspended) reason=\(reason)")
            return
        }

        // Drop ultra-fast duplicates (same reason within 250ms)
        let now = Date().timeIntervalSince1970
        if lastRefreshStamp.reason == reason, (now - lastRefreshStamp.time) < 0.25 {
            print("[DevicesVM] requestRefresh DROPPED (duplicate) reason=\(reason)")
            return
        }
        lastRefreshStamp = (reason, now)

        // Single-flight: if already running, mark “run once more”.
        if singleFlightTask != nil {
            refreshRequestedWhileRunning = true
            print("[DevicesVM] requestRefresh queued (already running) target=\(target) reason=\(reason)")
            return
        }

        singleFlightTask = Task { [weak self] in
            guard let self else { return }
            defer { self.singleFlightTask = nil }

            if Task.isCancelled { return }
            await self.runRefresh(target, reason: reason)

            if Task.isCancelled { return }
            if self.refreshRequestedWhileRunning {
                self.refreshRequestedWhileRunning = false
                print("[DevicesVM] requestRefresh draining queued request (one more pass)")
                await self.runRefresh(.all, reason: "drainQueued")
            }
        }
    }

    // MARK: - Refresh implementation

    private func runRefresh(_ target: RefreshTarget, reason: String) async {
        if Task.isCancelled { return }

        switch target {
        case .single(let d):
            print("[DevicesVM] Refresh single → \(d.name.isEmpty ? d.host : d.name) reason=\(reason)")
            let triple = await Prober.probeTriple(host: d.host, port: d.port, timeouts: Prober.Timeouts.default)
            if Task.isCancelled { return }
            serviceStatuses[d.id] = triple
            return

        case .all:
            print("[DevicesVM] Refresh ALL devices (\(devices.count)) reason=\(reason)")
            guard !devices.isEmpty else { return }

            // Snapshot list so it doesn't change mid-refresh.
            let snapshot = devices.map { (id: $0.id, host: $0.host, port: $0.port) }

            await withTaskGroup(of: (UUID, ServiceTriple).self) { group in
                for item in snapshot {
                    group.addTask {
                        let triple = await Prober.probeTriple(host: item.host, port: item.port, timeouts: Prober.Timeouts.default)
                        return (item.id, triple)
                    }
                }

                for await (id, triple) in group {
                    if Task.isCancelled { break }
                    await MainActor.run {
                        self.serviceStatuses[id] = triple
                    }
                }
            }
        }
    }

    // MARK: - Seeding statuses

    private func seedStatusesForNewDevices(_ newDevices: [Device]) {
        var changed = false
        for d in newDevices where serviceStatuses[d.id] == nil {
            serviceStatuses[d.id] = ServiceTriple()
            changed = true
        }
        if changed {
            print("[DevicesVM] Seeded ServiceTriple(.unknown) for new devices")
        }
    }

    func setHLSStatus(for device: Device, to status: DeviceServiceStatus) {
        var triple = serviceStatuses[device.id] ?? ServiceTriple()
        triple.hls = status
        serviceStatuses[device.id] = triple
    }

    // MARK: - Global MemoryProfiler subscription (LEAK-PROOF)

    private func attachToGlobalMemoryProfiler(reason: String) {
        guard isMemorySubscriptionEnabled else {
            print("[DevicesVM][MemorySub] attach ignored (disabled) reason=\(reason)")
            return
        }
        guard memoryConsumeTask == nil else {
            print("[DevicesVM][MemorySub] attach ignored (already consuming) reason=\(reason)")
            return
        }

        print("[DevicesVM][MemorySub] ATTACH reason=\(reason)")

        // Critical: do NOT "guard let self" at top. This task must NOT hold self strongly forever.
        memoryConsumeTask = Task { [weak self] in
            let stream = await MemoryProfiler.shared.subscribe(reason: "DevicesVM")

            await withTaskCancellationHandler {
                var iterator = stream.makeAsyncIterator()
                print("[DevicesVM][MemorySub] consume begin")

                while !Task.isCancelled {
                    guard let snap = await iterator.next() else { break }
                    if Task.isCancelled { break }

                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.memoryLatest = snap
                        self.memoryRing.append(snap)
                        if self.memoryRing.count > self.memoryRingCapacity {
                            self.memoryRing.removeFirst(self.memoryRing.count - self.memoryRingCapacity)
                        }
                    }
                }

                print("[DevicesVM][MemorySub] consume end (cancelled=\(Task.isCancelled))")
            } onCancel: {
                print("[DevicesVM][MemorySub] cancelled")
            }

            await MainActor.run { [weak self] in
                self?.memoryConsumeTask = nil
            }
        }
    }

    private func detachFromGlobalMemoryProfiler(reason: String) {
        guard let t = memoryConsumeTask else { return }
        print("[DevicesVM][MemorySub] DETACH reason=\(reason)")
        t.cancel()
        memoryConsumeTask = nil
    }
}

// MARK: - Probing (in-file so it is ALWAYS in scope)

private enum Prober {

    struct Timeouts: Sendable {
        let ssh: TimeInterval
        let http: TimeInterval
        let hls: TimeInterval

        static let `default` = Timeouts(ssh: 3.0, http: 3.0, hls: 3.0)
    }

    static func probeTriple(host: String, port: Int, timeouts: Timeouts) async -> ServiceTriple {
        async let ssh = probeSSH(host: host, port: port, timeout: timeouts.ssh)
        async let http = probeHTTP(host: host, timeout: timeouts.http)
        async let hls = probeHLS(host: host, timeout: timeouts.hls)

        let (sshS, httpS, hlsS) = await (ssh, http, hls)
        let triple = ServiceTriple(ssh: sshS, http: httpS, hls: hlsS)
        print("[DevicesVM] Status \(host): ssh=\(sshS), http=\(httpS), hls=\(hlsS)")
        return triple
    }

    /// SSH probe: lightweight TCP connect. If TCP ready, mark online.
    static func probeSSH(host: String, port: Int, timeout: TimeInterval) async -> DeviceServiceStatus {
        await withCheckedContinuation { cont in
            let params = NWParameters.tcp
            let endpoint = NWEndpoint.hostPort(
                host: .name(host, nil),
                port: .init(rawValue: UInt16(port))!
            )

            let queue = DispatchQueue(label: "probe.ssh.\(host):\(port)")
            let conn = NWConnection(to: endpoint, using: params)

            var resumed = false
            var timeoutWork: DispatchWorkItem?

            func finish(_ status: DeviceServiceStatus, reason: String) {
                guard !resumed else { return }
                resumed = true
                timeoutWork?.cancel()
                conn.stateUpdateHandler = nil
                conn.cancel()
                print("[DevicesVM][Probe][SSH] \(host):\(port) → \(status) (\(reason))")
                cont.resume(returning: status)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.online, reason: "ready")
                case .failed(let err):
                    finish(.offline, reason: "failed \(err)")
                case .cancelled:
                    break
                default:
                    break
                }
            }

            conn.start(queue: queue)

            let work = DispatchWorkItem {
                if !resumed {
                    print("[DevicesVM][Probe][SSH] \(host):\(port) TIMEOUT \(Int(timeout))s")
                    finish(.offline, reason: "timeout")
                }
            }
            timeoutWork = work
            queue.asyncAfter(deadline: .now() + timeout, execute: work)
        }
    }

    /// HTTP probe: GET http://host/. 2xx-3xx counts as online.
    static func probeHTTP(host: String, timeout: TimeInterval) async -> DeviceServiceStatus {
        guard let url = URL(string: "http://\(host)/") else { return .offline }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                print("[DevicesVM][Probe][HTTP] \(host) → \(http.statusCode)")
                return (200...399).contains(http.statusCode) ? .online : .offline
            }
            return .offline
        } catch {
            print("[DevicesVM][Probe][HTTP] \(host) error: \(error)")
            return .offline
        }
    }

    /// HLS probe: try known playlist candidates. Marks online if any returns 200.
    static func probeHLS(host: String, timeout: TimeInterval) async -> DeviceServiceStatus {
        let candidates: [URL] = [
            URL(string: "http://\(host)/hls/index.m3u8"),
            URL(string: "http://\(host)/hls/stream.m3u8"),
            URL(string: "http://\(host)/index.m3u8"),
            URL(string: "http://\(host)/hls/live/index.m3u8"),
        ].compactMap { $0 }

        for url in candidates {
            var req = URLRequest(url: url)
            req.timeoutInterval = timeout
            req.cachePolicy = .reloadIgnoringLocalCacheData

            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    print("[DevicesVM][Probe][HLS] \(url.absoluteString) → \(http.statusCode) (ONLINE)")
                    return .online
                } else if let http = resp as? HTTPURLResponse {
                    print("[DevicesVM][Probe][HLS] \(url.absoluteString) → \(http.statusCode)")
                }
            } catch {
                // ignore and try next
            }
        }
        return .offline
    }
}

// MARK: - Pretty printing for logs

extension DeviceServiceStatus: CustomStringConvertible {
    var description: String {
        switch self {
        case .unknown: return "unknown"
        case .online:  return "online"
        case .offline: return "offline"
        case .testing: return "testing"
        case .connecting: return "connecting"
        }
    }
}
