//
//  RPIMetricsView.swift
//  SSHSwiftUIDemo
//
//  Screenshot-style layout:
//  - Big panel cards (CPU, RAM, Storage per mount, Download, Upload)
//  - Center ring gauge + key/value rows
//  - JSON-first decode (metrics.cgi), fallback to legacy Key=Value text
//
//  iOS 16+
//
//
//  RPIMetricsView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/9/25.
//

// Views/RPIMetricsView.swift
/*
import Foundation
import SwiftUI
import Charts

// MARK: - RPI Metric Categories

enum RPIMetricCategory: String, CaseIterable {
    case system = "System"
    case performance = "Performance"
    case memory = "Memory"
    case storage = "Storage"
    case network = "Network"
    case temperature = "Temperature"

    var icon: String {
        switch self {
        case .system:
            return "server.rack"
        case .performance:
            return "cpu"
        case .memory:
            return "memorychip"
        case .storage:
            return "externaldrive"
        case .network:
            return "network"
        case .temperature:
            return "thermometer"
        }
    }

    var color: Color {
        switch self {
        case .system:
            return .blue
        case .performance:
            return .green
        case .memory:
            return .orange
        case .storage:
            return .purple
        case .network:
            return .cyan
        case .temperature:
            return .red
        }
    }
}

// MARK: - Historical Data Point

struct MetricDataPoint: Identifiable {
    let id = UUID()
    let timestamp: Date
    let value: Double
    let key: String
}

// MARK: - RPI Metric Entry

struct RPIMetricEntry: Identifiable {
    let id = UUID()
    let key: String
    let rawValue: String
    let category: RPIMetricCategory
    let isPercentage: Bool
    let isTemperature: Bool

    init(
        key: String,
        value: String,
        category: RPIMetricCategory
    ) {
        self.key = key
        self.rawValue = value
        self.category = category

        let lowerValue = value.lowercased()
        let lowerKey = key.lowercased()

        self.isPercentage = lowerValue.contains("%")
        self.isTemperature =
            lowerKey.contains("temp") ||
            lowerKey.contains("thermal")
    }

    /// Attempts to coerce the string into a Double by stripping common units.
    var numericValue: Double? {
        var cleaned = rawValue
            .replacingOccurrences(of: "Â°C", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " C", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "MHz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "MB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "GB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "kB/s", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "kB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.hasSuffix(",") {
            cleaned.removeLast()
        }

        return Double(cleaned)
    }

    /// Produces a normalized display value without double-appending Â°C.
    var displayValue: String {
        guard isTemperature else {
            return rawValue
        }

        if rawValue.contains("Â°") ||
            rawValue.lowercased().contains(" c") {
            return rawValue
        }

        if let numericValue {
            return String(format: "%.1fÂ°C", numericValue)
        }

        return rawValue
    }
}

// MARK: - Shared Temperature Color Mapping

private func temperatureColor(for temperature: Double) -> Color {
    switch temperature {
    case 0..<50:
        return .green
    case 50..<70:
        return .orange
    case 70..<85:
        return .red
    default:
        return .purple
    }
}

// MARK: - View Model

@MainActor
final class RPIMetricsViewModel: ObservableObject {

    enum ConnectionState: Equatable {
        case idle
        case loading
        case live
        case stale
        case failed(String)
    }

    @Published private(set) var metrics: [RPIMetricEntry] = []
    @Published private(set) var historicalData: [String: [MetricDataPoint]] = [:]
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false

    @Published var selectedMetric: String?

    private let monitorURL: URL
    private var pollTask: Task<Void, Never>?
    private let maxHistoryPoints = 50

    init(monitorURL: URL) {
        self.monitorURL = monitorURL

        print(
            "[RPIMetricsVM][Init] endpoint=\(monitorURL.absoluteString)"
        )
    }

    deinit {
        pollTask?.cancel()

        print(
            "[RPIMetricsVM][Deinit] endpoint=\(monitorURL.absoluteString)"
        )
    }

    var connectionState: ConnectionState {
        if let errorMessage {
            return .failed(errorMessage)
        }

        if isLoading, lastUpdated == nil {
            return .loading
        }

        guard let lastUpdated else {
            return .idle
        }

        let age = Date().timeIntervalSince(lastUpdated)

        switch age {
        case ..<10:
            return .live
        case 10..<30:
            return .stale
        default:
            return .failed(
                "Metrics have not updated for \(Int(age)) seconds."
            )
        }
    }

    func startPolling(interval: TimeInterval = 3.0) {
        stopPolling()

        print(
            "[RPIMetricsVM][Polling] START " +
            "endpoint=\(monitorURL.absoluteString) interval=\(interval)"
        )

        pollTask = Task { [weak self] in
            guard let self else {
                return
            }

            while !Task.isCancelled {
                await self.refreshOnce()

                guard !Task.isCancelled else {
                    break
                }

                do {
                    try await Task.sleep(
                        for: .seconds(interval)
                    )
                } catch is CancellationError {
                    break
                } catch {
                    print(
                        "[RPIMetricsVM][Polling] SLEEP ERROR " +
                        "type=\(String(reflecting: type(of: error))) " +
                        "message=\(error.localizedDescription)"
                    )
                    break
                }
            }

            print(
                "[RPIMetricsVM][Polling] EXIT endpoint=\(self.monitorURL.absoluteString)"
            )
        }
    }

    func stopPolling() {
        guard pollTask != nil else {
            return
        }

        print(
            "[RPIMetricsVM][Polling] STOP endpoint=\(monitorURL.absoluteString)"
        )

        pollTask?.cancel()
        pollTask = nil
    }

    func refreshOnce() async {
        isLoading = true
        defer {
            isLoading = false
        }

        do {
            try Task.checkCancellation()

            guard
                let piSecret = try PiSecretStore.load(for: monitorURL),
                !piSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                let host = monitorURL.host ?? "unknown-host"

                throw NSError(
                    domain: "RPIMetrics",
                    code: 401,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "No Pi secret is stored for \(host). Open Pi Secret and save it."
                    ]
                )
            }

            var request = URLRequest(url: monitorURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue(
                "text/plain, application/json, ",
                forHTTPHeaderField: "Accept"
            )
            request.setValue(
                "no-cache",
                forHTTPHeaderField: "Cache-Control"
            )
            request.setValue(
                piSecret,
                forHTTPHeaderField: "X-Pi-Secret"
            )

            let startedAt = Date()

            print(
                "[RPIMetricsVM][Request] START " +
                "url=\(monitorURL.absoluteString) " +
                "secretPresent=true secretLength=\(piSecret.utf8.count)"
            )

            let (data, response) = try await URLSession.shared.data(
                for: request
            )

            try Task.checkCancellation()

            guard let httpResponse = response as? HTTPURLResponse else {
                throw NSError(
                    domain: "RPIMetrics",
                    code: -2,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Metrics endpoint returned a non-HTTP response."
                    ]
                )
            }

            let elapsedMilliseconds = Int(
                Date().timeIntervalSince(startedAt) * 1_000
            )

            let bodyPreview = String(
                decoding: data.prefix(512),
                as: UTF8.self
            )

            print(
                "[RPIMetricsVM][Response] " +
                "status=\(httpResponse.statusCode) " +
                "bytes=\(data.count) " +
                "latencyMS=\(elapsedMilliseconds) " +
                "contentType=\(httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "nil")"
            )

            guard (200..<300).contains(httpResponse.statusCode) else {
                print(
                    "[RPIMetricsVM][Response] ERROR " +
                    "status=\(httpResponse.statusCode) " +
                    "preview=\(bodyPreview.debugDescription)"
                )

                throw NSError(
                    domain: "RPIMetrics",
                    code: httpResponse.statusCode,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Metrics request failed with HTTP \(httpResponse.statusCode)."
                    ]
                )
            }

            guard !data.isEmpty else {
                throw NSError(
                    domain: "RPIMetrics",
                    code: -3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Metrics endpoint returned an empty body."
                    ]
                )
            }

            let text = String(
                decoding: data,
                as: UTF8.self
            )

            let parsed = Self.parseAndCategorizeMetrics(text)

            guard !parsed.isEmpty else {
                print(
                    "[RPIMetricsVM][Parser] ERROR " +
                    "recognizedMetrics=0 " +
                    "preview=\(bodyPreview.debugDescription)"
                )

                throw NSError(
                    domain: "RPIMetrics",
                    code: -4,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The server responded, but no recognized metrics were found."
                    ]
                )
            }

            let receivedAt = Date()

            for metric in parsed {
                guard let numericValue = metric.numericValue else {
                    continue
                }

                updateHistoricalData(
                    for: metric.key,
                    value: numericValue,
                    timestamp: receivedAt
                )
            }

            metrics = parsed
            lastUpdated = receivedAt
            errorMessage = nil

            print(
                "[RPIMetricsVM][Parser] SUCCESS " +
                "recognizedMetrics=\(parsed.count) " +
                "receivedAt=\(receivedAt.timeIntervalSince1970)"
            )
        } catch is CancellationError {
            print(
                "[RPIMetricsVM][Request] CANCELLED " +
                "url=\(monitorURL.absoluteString)"
            )
        } catch {
            errorMessage = error.localizedDescription

            print(
                "[RPIMetricsVM][Request] ERROR " +
                "type=\(String(reflecting: type(of: error))) " +
                "message=\(error.localizedDescription)"
            )
        }
    }

    func metricsForCategory(
        _ category: RPIMetricCategory
    ) -> [RPIMetricEntry] {
        metrics.filter {
            $0.category == category
        }
    }

    func historicalDataForMetric(
        _ key: String
    ) -> [MetricDataPoint] {
        historicalData[key] ?? []
    }

    private func updateHistoricalData(
        for key: String,
        value: Double,
        timestamp: Date
    ) {
        var points = historicalData[key] ?? []

        points.append(
            MetricDataPoint(
                timestamp: timestamp,
                value: value,
                key: key
            )
        )

        if points.count > maxHistoryPoints {
            points = Array(
                points.suffix(maxHistoryPoints)
            )
        }

        historicalData[key] = points
    }

    private static func parseAndCategorizeMetrics(
        _ text: String
    ) -> [RPIMetricEntry] {
        var output: [RPIMetricEntry] = []

        let lines = text.split(
            whereSeparator: \.isNewline
        )

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

            guard
                !trimmed.isEmpty,
                !trimmed.hasPrefix("#"),
                trimmed != "FS = [",
                trimmed != "]"
            else {
                continue
            }

            guard let equalsIndex = trimmed.firstIndex(of: "=") else {
                continue
            }

            let rawKey = trimmed[..<equalsIndex]
                .trimmingCharacters(in: .whitespaces)

            let rawValue = trimmed[
                trimmed.index(after: equalsIndex)...
            ]
            .trimmingCharacters(in: .whitespaces)

            guard !rawKey.isEmpty else {
                continue
            }

            let key = String(rawKey)
            let value = String(rawValue)
            let category = categorizeMetric(
                key: key,
                value: value
            )

            output.append(
                RPIMetricEntry(
                    key: key,
                    value: value,
                    category: category
                )
            )
        }

        return output.sorted {
            if $0.category.rawValue == $1.category.rawValue {
                return $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending
            }

            return $0.category.rawValue < $1.category.rawValue
        }
    }

    private static func categorizeMetric(
        key: String,
        value: String
    ) -> RPIMetricCategory {
        let lowerKey = key.lowercased()
        let lowerValue = value.lowercased()

        if lowerKey.contains("temp") ||
            lowerKey.contains("thermal") ||
            lowerValue.contains("Â°c") ||
            lowerValue.hasSuffix(" c") {
            return .temperature
        }

        if lowerKey.contains("cpu") ||
            lowerKey.contains("load") ||
            lowerKey.contains("freq") {
            return .performance
        }

        if lowerKey.contains("mem") ||
            lowerKey.contains("ram") ||
            lowerValue.contains("mb") ||
            lowerValue.contains("gb") {
            return .memory
        }

        if lowerKey.contains("disk") ||
            lowerKey.contains("storage") ||
            lowerKey.contains("fs") {
            return .storage
        }

        if lowerKey.contains("net") ||
            lowerKey.contains("eth") ||
            lowerKey.contains("wlan") ||
            lowerKey.contains("rx") ||
            lowerKey.contains("tx") {
            return .network
        }

        return .system
    }
}

// MARK: - View

struct RPIMetricsView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel

    let device: Device

    @StateObject private var viewModel: RPIMetricsViewModel
    @State private var showingChart = false

    init(device: Device) {
        self.device = device

        let monitorURL = device.requiredWebBaseURL
            .appendingPathComponent(
                "cgi-bin",
                isDirectory: true
            )
            .appendingPathComponent(
                "monitoring_v12.py",
                isDirectory: false
            )

        print(
            "[RPIMetricsView][Init] " +
            "device=\(device.name) " +
            "endpoint=\(monitorURL.absoluteString)"
        )

        _viewModel = StateObject(
            wrappedValue: RPIMetricsViewModel(
                monitorURL: monitorURL
            )
        )
    }

    var body: some View {
        List {
            Section {
                PiHeartbeatEKGView(
                    status: heartbeatStatus,
                    lastUpdated: validLastUpdated
                )
            }

            Section {
                headerSection
            }

            if let error = viewModel.errorMessage {
                Section {
                    errorSection(error)
                }
            }

            Section {
                quickStatsSection
            }

            ForEach(
                RPIMetricCategory.allCases,
                id: \.self
            ) { category in
                let categoryMetrics = viewModel.metricsForCategory(
                    category
                )

                if !categoryMetrics.isEmpty {
                    Section {
                        categoryGrid(
                            category,
                            metrics: categoryMetrics
                        )
                    } header: {
                        HStack {
                            Image(systemName: category.icon)
                                .foregroundStyle(category.color)

                            Text(category.rawValue)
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

                    Text(
                        device.name.isEmpty
                            ? device.host
                            : device.name
                    )
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
            }
        }
        .refreshable {
            await viewModel.refreshOnce()
        }
        .task {
            print(
                "[RPIMetricsView][Lifecycle] APPEAR " +
                "deviceID=\(device.id) " +
                "host=\(device.host)"
            )

            viewModel.startPolling()
        }
        .onDisappear {
            print(
                "[RPIMetricsView][Lifecycle] DISAPPEAR " +
                "deviceID=\(device.id) " +
                "host=\(device.host)"
            )

            viewModel.stopPolling()
        }
        .sheet(isPresented: $showingChart) {
            if let selectedMetric = viewModel.selectedMetric {
                MetricChartView(
                    metricName: selectedMetric,
                    data: viewModel.historicalDataForMetric(
                        selectedMetric
                    )
                )
            }
        }
    }

    // MARK: Sections

    private var headerSection: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "server.rack")
                    .foregroundStyle(.blue)

                Text("Raspberry Pi System Monitor")
                    .font(.headline)

                Spacer()
            }

            HStack {
                Text("Status:")
                    .foregroundStyle(.secondary)

                Text(connectionStateText)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(connectionStateColor)

                Spacer()
            }

            if let lastUpdated = viewModel.lastUpdated {
                HStack {
                    Text("Last Updated:")
                        .foregroundStyle(.secondary)

                    Text(
                        lastUpdated.formatted(
                            date: .omitted,
                            time: .standard
                        )
                    )
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)

                    Spacer()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var quickStatsSection: some View {
        let temperatureEntry =
            viewModel.metricsForCategory(.temperature).first

        let temperatureColor =
            temperatureEntry?.numericValue.map(
                temperatureColor(for:)
            ) ?? .gray

        let cpuEntry =
            viewModel.metricsForCategory(.performance)
                .first {
                    let key = $0.key.lowercased()
                    return key.contains("usage") ||
                        key.contains("cpu")
                }

        let memoryEntry =
            viewModel.metricsForCategory(.memory)
                .first {
                    let key = $0.key.lowercased()
                    return key.contains("percent") ||
                        key.contains("used")
                }

        return HStack(spacing: 12) {
            QuickStatCard(
                title: "Temperature",
                value: temperatureEntry?.displayValue ?? "â",
                color: temperatureColor,
                icon: "thermometer"
            )

            QuickStatCard(
                title: "CPU",
                value: cpuEntry?.displayValue ?? "â",
                color: .blue,
                icon: "cpu"
            )

            QuickStatCard(
                title: "Memory",
                value: memoryEntry?.displayValue ?? "â",
                color: .orange,
                icon: "memorychip"
            )
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding(.vertical, 6)
    }

    private func errorSection(
        _ error: String
    ) -> some View {
        HStack(
            alignment: .firstTextBaseline,
            spacing: 8
        ) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)

            VStack(
                alignment: .leading,
                spacing: 4
            ) {
                Text("Connection Error")
                    .font(.headline)
                    .foregroundStyle(.red)

                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(8)
        .background(
            Color.red.opacity(0.08),
            in: RoundedRectangle(
                cornerRadius: 8
            )
        )
    }

    private func categoryGrid(
        _ category: RPIMetricCategory,
        metrics: [RPIMetricEntry]
    ) -> some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible()),
                GridItem(.flexible())
            ],
            spacing: 12
        ) {
            ForEach(metrics) { metric in
                MetricCard(metric: metric) {
                    viewModel.selectedMetric = metric.key
                    showingChart = true
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Heartbeat Mapping

    private var heartbeatStatus: PiHeartbeatEKGView.Status {
        switch viewModel.connectionState {
        case .live:
            return .live

        case .stale:
            return .stale

        case .idle,
             .loading,
             .failed:
            return .disconnected
        }
    }

    private var validLastUpdated: Date? {
        viewModel.lastUpdated
    }

    private var connectionStateText: String {
        switch viewModel.connectionState {
        case .idle:
            return "Idle"
        case .loading:
            return "Loading"
        case .live:
            return "Live"
        case .stale:
            return "Stale"
        case .failed:
            return "Disconnected"
        }
    }

    private var connectionStateColor: Color {
        switch viewModel.connectionState {
        case .live:
            return .green
        case .stale:
            return .orange
        case .idle,
             .loading:
            return .secondary
        case .failed:
            return .red
        }
    }
}

// MARK: - Quick Stat Card

struct QuickStatCard: View {
    let title: String
    let value: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.title3)

            Text(value)
                .font(.system(.body, design: .monospaced))
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(
            Color(.systemGray6),
            in: RoundedRectangle(
                cornerRadius: 10
            )
        )
    }
}

// MARK: - Metric Card

struct MetricCard: View {
    let metric: RPIMetricEntry
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(
                alignment: .leading,
                spacing: 8
            ) {
                Text(metric.key)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack {
                    Text(metric.displayValue)
                        .font(.system(.body, design: .monospaced))
                        .fontWeight(.medium)

                    Spacer()

                    if
                        metric.isPercentage,
                        let numericValue = metric.numericValue
                    {
                        ProgressView(
                            value: min(
                                max(numericValue, 0),
                                100
                            ),
                            total: 100
                        )
                        .progressViewStyle(.linear)
                        .frame(width: 48)
                    }
                }

                if
                    metric.isTemperature,
                    let temperature = metric.numericValue
                {
                    TemperatureIndicator(
                        temperature: temperature
                    )
                }
            }
            .padding(10)
            .background(
                Color(.systemGray6),
                in: RoundedRectangle(
                    cornerRadius: 10
                )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Temperature Indicator

struct TemperatureIndicator: View {
    let temperature: Double

    var body: some View {
        let color = temperatureColor(
            for: temperature
        )

        let status: String = {
            switch temperature {
            case 0..<50:
                return "Cool"
            case 50..<70:
                return "Warm"
            case 70..<85:
                return "Hot"
            default:
                return "Critical"
            }
        }()

        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(
                    width: 8,
                    height: 8
                )

            Text(status)
                .font(.caption2)
                .foregroundStyle(color)
        }
    }
}

// MARK: - Metric Chart

struct MetricChartView: View {
    let metricName: String
    let data: [MetricDataPoint]

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if data.isEmpty {
                    VStack(spacing: 12) {
                        Image(
                            systemName: "chart.line.uptrend.xyaxis"
                        )
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)

                        Text("No historical data available")
                            .font(.headline)
                            .foregroundStyle(.secondary)

                        Text(
                            "Data will appear as metrics are collected"
                        )
                        .font(.body)
                        .foregroundStyle(.secondary)
                    }
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity
                    )
                } else {
                    Chart(data) { point in
                        LineMark(
                            x: .value(
                                "Time",
                                point.timestamp
                            ),
                            y: .value(
                                "Value",
                                point.value
                            )
                        )
                        .foregroundStyle(.blue)
                        .lineStyle(
                            StrokeStyle(
                                lineWidth: 2
                            )
                        )

                        AreaMark(
                            x: .value(
                                "Time",
                                point.timestamp
                            ),
                            y: .value(
                                "Value",
                                point.value
                            )
                        )
                        .foregroundStyle(
                            .blue.opacity(0.1)
                        )
                    }
                    .chartXAxis {
                        AxisMarks(
                            values: .automatic(
                                desiredCount: 5
                            )
                        ) { value in
                            if let date = value.as(Date.self) {
                                AxisValueLabel {
                                    Text(
                                        date.formatted(
                                            date: .omitted,
                                            time: .shortened
                                        )
                                    )
                                    .font(.caption2)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks { value in
                            AxisValueLabel {
                                Text(
                                    value
                                        .as(Double.self)?
                                        .formatted(
                                            .number.precision(
                                                .fractionLength(1)
                                            )
                                        ) ?? ""
                                )
                                .font(.caption2)
                            }
                        }
                    }
                    .frame(height: 300)
                    .padding()
                }
            }
            .navigationTitle(metricName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
*/
//
//  RPIMetricsView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/9/25.
//


// Views/RPIMetricsView.swift
import SwiftUI
import Charts
import Combine

// MARK: - RPI Metric Categories
enum RPIMetricCategory: String, CaseIterable {
    case system = "System"
    case performance = "Performance"
    case memory = "Memory"
    case storage = "Storage"
    case network = "Network"
    case temperature = "Temperature"

    var icon: String {
        switch self {
        case .system: return "server.rack"
        case .performance: return "cpu"
        case .memory: return "memorychip"
        case .storage: return "externaldrive"
        case .network: return "network"
        case .temperature: return "thermometer"
        }
    }

    var color: Color {
        switch self {
        case .system: return .blue
        case .performance: return .green
        case .memory: return .orange
        case .storage: return .purple
        case .network: return .cyan
        case .temperature: return .red
        }
    }
}

// MARK: - Historical Data Point
struct MetricDataPoint: Identifiable, Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let value: Double
    let key: String

    init(
        id: UUID = UUID(),
        timestamp: Date,
        value: Double,
        key: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.value = value
        self.key = key
    }
}




// MARK: - Configurable History Window
enum MetricHistoryWindow: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes
    case oneHour
    case sixHours
    case twelveHours
    case twentyFourHours

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fifteenMinutes: return "15 Minutes"
        case .oneHour: return "1 Hour"
        case .sixHours: return "6 Hours"
        case .twelveHours: return "12 Hours"
        case .twentyFourHours: return "24 Hours"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .sixHours: return 6 * 60 * 60
        case .twelveHours: return 12 * 60 * 60
        case .twentyFourHours: return 24 * 60 * 60
        }
    }
}

// MARK: - Persistent Metric History

private actor MetricHistoryStore {
    enum StoreError: LocalizedError {
        case applicationSupportUnavailable

        var errorDescription: String? {
            switch self {
            case .applicationSupportUnavailable:
                return "Application Support directory is unavailable."
            }
        }
    }

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(deviceID: UUID) {
        let baseURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory

        let directoryURL = baseURL
            .appendingPathComponent("SSHSwiftUIDemo", isDirectory: true)
            .appendingPathComponent("MetricHistory", isDirectory: true)

        self.fileURL = directoryURL
            .appendingPathComponent("\(deviceID.uuidString.lowercased()).json", isDirectory: false)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = decoder
    }

    func load() throws -> [String: [MetricDataPoint]] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("[RPIMetrics][History] No persisted history at path=\(fileURL.path)")
            return [:]
        }

        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let history = try decoder.decode([String: [MetricDataPoint]].self, from: data)
        let pointCount = history.values.reduce(0) { $0 + $1.count }
        print("[RPIMetrics][History] Loaded metrics=\(history.count) points=\(pointCount) path=\(fileURL.path)")
        return history
    }

    func save(_ history: [String: [MetricDataPoint]]) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let data = try encoder.encode(history)
        try data.write(to: fileURL, options: [.atomic])

        let pointCount = history.values.reduce(0) { $0 + $1.count }
        print("[RPIMetrics][History] Saved metrics=\(history.count) points=\(pointCount) bytes=\(data.count) path=\(fileURL.path)")
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("[RPIMetrics][History] Clear skipped; no file path=\(fileURL.path)")
            return
        }

        try FileManager.default.removeItem(at: fileURL)
        print("[RPIMetrics][History] Cleared path=\(fileURL.path)")
    }
}

// MARK: - RPI Metric Entry
struct RPIMetricEntry: Identifiable {
    let id = UUID()
    let key: String
    let rawValue: String
    let category: RPIMetricCategory
    let isPercentage: Bool
    let isTemperature: Bool

    init(key: String, value: String, category: RPIMetricCategory) {
        self.key = key
        self.rawValue = value
        self.category = category
        let lower = value.lowercased()
        self.isPercentage = lower.contains("%")
        self.isTemperature = key.lowercased().contains("temp") || key.lowercased().contains("thermal")
    }

    /// Attempts to coerce the string into a Double, stripping common units.
    var numericValue: Double? {
        var cleaned = rawValue
            .replacingOccurrences(of: "°C", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " C", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "MHz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "MB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "GB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "kB/s", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "kB", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasSuffix(",") { cleaned.removeLast() }
        return Double(cleaned)
    }

    /// A nicer display string (don’t double-append °C)
    var displayValue: String {
        if isTemperature {
            if rawValue.contains("°") || rawValue.lowercased().contains(" c") {
                return rawValue
            } else if let n = numericValue {
                return String(format: "%.1f°C", n)
            }
        }
        return rawValue
    }
}

// MARK: - Shared temperature color mapping
private func temperatureColor(for t: Double) -> Color {
    switch t {
    case 0..<50:  return .green
    case 50..<70: return .orange
    case 70..<85: return .red
    default:      return .purple
    }
}

// MARK: - ViewModel
@MainActor
final class RPIMetricsViewModel: ObservableObject {
    @Published var metrics: [RPIMetricEntry] = []
    @Published var historicalData: [String: [MetricDataPoint]] = [:]
    @Published var lastUpdated: Date?
    @Published var errorMessage: String?
    @Published var isLoading = false
    @Published var selectedMetric: String?

    private let monitorURL: URL
    private let historyStore: MetricHistoryStore
    private var pollTask: Task<Void, Never>?
    private var historySaveTask: Task<Void, Never>?
    private var hasRestoredHistory = false
    private var retentionDuration: TimeInterval = MetricHistoryWindow.oneHour.duration
    
    private let piSecretAccounts: [String]
    @Published private(set) var resolvedHostname: String?

    init(
        monitorURL: URL,
        deviceID: UUID,
        piSecretAccounts: [String]
    ) {
        self.monitorURL = monitorURL
        self.historyStore = MetricHistoryStore(deviceID: deviceID)
        self.piSecretAccounts = piSecretAccounts
    }

    deinit {
        pollTask?.cancel()
        historySaveTask?.cancel()
    }

    private func loadPiSecret() throws -> String {
        for account in piSecretAccounts {
            do {
                guard let secret = try KeychainService.password(account: account)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !secret.isEmpty else {
                    print(
                        "[RPIMetrics][Auth] KEYCHAIN_MISS account=\(account)"
                    )
                    continue
                }

                print(
                    "[RPIMetrics][Auth] KEYCHAIN_HIT account=\(account)"
                )
                return secret
            } catch {
                print(
                    "[RPIMetrics][Auth][ERROR] account=\(account) " +
                    "error=\(error.localizedDescription)"
                )
            }
        }

        throw NSError(
            domain: "RPIMetrics",
            code: 401,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "No Pi secret found for \(monitorURL.host ?? "unknown host")."
            ]
        )
    }
    
    func configureHistoryWindow(_ window: MetricHistoryWindow) {
        retentionDuration = window.duration
        pruneHistoricalData(referenceDate: Date())
        scheduleHistoryPersistence()
        print("[RPIMetrics][History] Retention configured window=\(window.title) seconds=\(window.duration)")
    }

    func startPolling(interval: TimeInterval = 3.0) async {
        await restoreHistoryIfNeeded()
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                await refreshOnce()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        persistHistoryImmediately()
    }

    private func restoreHistoryIfNeeded() async {
        guard !hasRestoredHistory else { return }
        hasRestoredHistory = true

        do {
            let restored = try await historyStore.load()
            historicalData = restored.mapValues { points in
                points.sorted { $0.timestamp < $1.timestamp }
            }
            pruneHistoricalData(referenceDate: Date())
        } catch {
            print("[RPIMetrics][History][ERROR] Restore failed error=\(error.localizedDescription)")
        }
    }

    private func scheduleHistoryPersistence() {
        historySaveTask?.cancel()
        let snapshot = historicalData
        let store = historyStore

        historySaveTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                try await store.save(snapshot)
            } catch is CancellationError {
                // A newer sample superseded this pending write.
            } catch {
                print("[RPIMetrics][History][ERROR] Save failed error=\(error.localizedDescription)")
            }
        }
    }

    private func persistHistoryImmediately() {
        historySaveTask?.cancel()
        let snapshot = historicalData
        let store = historyStore

        historySaveTask = Task {
            do {
                try await store.save(snapshot)
            } catch {
                print("[RPIMetrics][History][ERROR] Immediate save failed error=\(error.localizedDescription)")
            }
        }
    }

    func refreshOnce() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let secret = try loadPiSecret()

            var request = URLRequest(url: monitorURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue(
                "text/plain, application/json",
                forHTTPHeaderField: "Accept"
            )
            request.setValue(
                secret,
                forHTTPHeaderField: "X-Pi-Secret"
            )

            print(
                "[RPIMetrics][Request] START " +
                "url=\(monitorURL.absoluteString) " +
                "secretPresent=true"
            )

            let startedAt = ContinuousClock.now
            let (data, response) = try await URLSession.shared.data(
                for: request
            )
            let duration = startedAt.duration(to: .now)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            print(
                "[RPIMetrics][Request] RESPONSE " +
                "status=\(httpResponse.statusCode) " +
                "bytes=\(data.count) " +
                "duration=\(duration)"
            )

            guard (200..<300).contains(httpResponse.statusCode) else {
                let body = String(
                    decoding: data.prefix(2_048),
                    as: UTF8.self
                )

                print(
                    "[RPIMetrics][Request][ERROR] " +
                    "status=\(httpResponse.statusCode) " +
                    "body=\(body)"
                )

                throw NSError(
                    domain: "RPIMetrics",
                    code: httpResponse.statusCode,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Metrics request failed with HTTP " +
                            "\(httpResponse.statusCode)."
                    ]
                )
            }

            let responseText = String(
                decoding: data,
                as: UTF8.self
            )

            let parsedMetrics = Self.parseAndCategorizeMetrics(
                responseText
            )

            let timestamp = Date()

            metrics = parsedMetrics
            lastUpdated = timestamp
            errorMessage = nil

            if let hostname = Self.extractHostname(
                from: parsedMetrics
            ) {
                if resolvedHostname != hostname {
                    print(
                        "[RPIMetrics][Hostname] RESOLVED " +
                        "previous=\(resolvedHostname ?? "nil") " +
                        "current=\(hostname)"
                    )

                    resolvedHostname = hostname
                }
            } else {
                print(
                    "[RPIMetrics][Hostname][WARN] " +
                    "No hostname field found in metrics response"
                )
            }

            for metric in parsedMetrics {
                guard let numericValue = metric.numericValue else {
                    continue
                }

                updateHistoricalData(
                    for: metric.key,
                    value: numericValue,
                    timestamp: timestamp
                )
            }

            scheduleHistoryPersistence()

            print(
                "[RPIMetrics][Parse] COMPLETE " +
                "metricCount=\(parsedMetrics.count) " +
                "hostname=\(resolvedHostname ?? "unresolved")"
            )
        } catch is CancellationError {
            print("[RPIMetrics][Request] CANCELLED")
        } catch {
            errorMessage = error.localizedDescription

            print(
                "[RPIMetrics][Request][ERROR] " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    private func updateHistoricalData(for key: String, value: Double, timestamp: Date) {
        if historicalData[key] == nil { historicalData[key] = [] }
        historicalData[key]?.append(MetricDataPoint(timestamp: timestamp, value: value, key: key))
        pruneHistoricalData(referenceDate: timestamp)
    }
    
    private static func extractHostname(
        from metrics: [RPIMetricEntry]
    ) -> String? {
        let acceptedKeys = [
            "hostname",
            "host_name",
            "host name",
            "device_hostname",
            "device hostname",
            "nodename",
            "node_name"
        ]

        guard let entry = metrics.first(where: { metric in
            let normalizedKey = metric.key
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            return acceptedKeys.contains(normalizedKey)
        }) else {
            return nil
        }

        let hostname = entry.rawValue
            .trimmingCharacters(
                in: CharacterSet(
                    charactersIn: "\"'"
                ).union(.whitespacesAndNewlines)
            )

        guard !hostname.isEmpty else {
            return nil
        }

        return hostname
    }

    private func pruneHistoricalData(referenceDate: Date) {
        let cutoff = referenceDate.addingTimeInterval(-retentionDuration)

        historicalData = historicalData.reduce(into: [:]) { result, item in
            let retained = item.value.filter { $0.timestamp >= cutoff }
            if !retained.isEmpty {
                result[item.key] = retained
            }
        }
    }

    func clearHistory() async {
        historySaveTask?.cancel()
        historySaveTask = nil
        historicalData.removeAll(keepingCapacity: false)

        do {
            try await historyStore.clear()
            print("[RPIMetrics][History] In-memory and persisted history cleared")
        } catch {
            print("[RPIMetrics][History][ERROR] Clear failed error=\(error.localizedDescription)")
            errorMessage = "Could not clear metric history: \(error.localizedDescription)"
        }
    }

    private static func parseAndCategorizeMetrics(_ text: String) -> [RPIMetricEntry] {
        var out: [RPIMetricEntry] = []
        let lines = text.split(whereSeparator: \.isNewline)

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("#"),
                  trimmed != "FS = [",
                  trimmed != "]" else { continue }

            if let eq = trimmed.firstIndex(of: "=") {
                let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
                let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { continue }
                let category = categorizeMetric(key: key, value: value)
                out.append(RPIMetricEntry(key: String(key), value: String(value), category: category))
            }
        }

        return out.sorted {
            if $0.category.rawValue == $1.category.rawValue { return $0.key < $1.key }
            return $0.category.rawValue < $1.category.rawValue
        }
    }

    private static func categorizeMetric(key: String, value: String) -> RPIMetricCategory {
        let lk = key.lowercased()
        let lv = value.lowercased()

        if lk.contains("temp") || lk.contains("thermal") || lv.contains("°c") || lv.hasSuffix(" c") { return .temperature }
        if lk.contains("cpu") || lk.contains("load") || lk.contains("freq") { return .performance }
        if lk.contains("mem") || lk.contains("ram") || lv.contains("mb") || lv.contains("gb") { return .memory }
        if lk.contains("disk") || lk.contains("storage") || lk.contains("fs") { return .storage }
        if lk.contains("net") || lk.contains("eth") || lk.contains("wlan") || lk.contains("rx") || lk.contains("tx") { return .network }
        return .system
    }

    func metricsForCategory(_ category: RPIMetricCategory) -> [RPIMetricEntry] {
        metrics.filter { $0.category == category }
    }

    func historicalDataForMetric(_ key: String) -> [MetricDataPoint] {
        historicalData[key] ?? []
    }

    // MARK: - Recent Load Selection

    /// Finds the best current metric key without coupling the UI to one exact CGI field name.
    private func metricKey(
        in category: RPIMetricCategory,
        preferredTokens: [String],
        excludedTokens: [String] = []
    ) -> String? {
        let candidates = metricsForCategory(category)

        return candidates.first { metric in
            let key = metric.key.lowercased()
            let containsPreferred = preferredTokens.contains { key.contains($0) }
            let containsExcluded = excludedTokens.contains { key.contains($0) }
            return containsPreferred && !containsExcluded && metric.numericValue != nil
        }?.key
    }

    var recentCPUData: [MetricDataPoint] {
        guard let key = metricKey(
            in: .performance,
            preferredTokens: ["cpu_usage", "cpu usage", "usage", "cpu"],
            excludedTokens: ["frequency", "freq", "core", "temp"]
        ) else { return [] }

        return historicalDataForMetric(key)
    }

    var recentMemoryData: [MetricDataPoint] {
        guard let key = metricKey(
            in: .memory,
            preferredTokens: ["memory_percent", "memory percent", "mem_percent", "percent", "used"],
            excludedTokens: ["available", "free", "total", "swap"]
        ) else { return [] }

        return historicalDataForMetric(key)
    }

    var recentTemperatureData: [MetricDataPoint] {
        guard let key = metricKey(
            in: .temperature,
            preferredTokens: ["cpu_temp", "cpu temp", "temperature", "temp", "thermal"]
        ) else { return [] }

        return historicalDataForMetric(key)
    }

    var hasRecentLoadData: Bool {
        !recentCPUData.isEmpty || !recentMemoryData.isEmpty || !recentTemperatureData.isEmpty
    }
}

// MARK: - View
struct RPIMetricsView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel

    let device: Device
    @StateObject private var viewModel: RPIMetricsViewModel
    @StateObject private var heartbeatViewModel: PiHeartbeatEndpointViewModel
    
    @StateObject private var wittyPiViewModel: WittyPiTemperatureViewModel
    //@StateObject private var heartbeatViewModel: PiHeartbeatEndpointViewModel

    init(device: Device) {
        self.device = device

        let metricsURL = device.cgiBaseURL
            .appendingPathComponent(
                "monitoring_v12.py",
                isDirectory: false
            )

        let wittyPiURL = device.cgiBaseURL
            .appendingPathComponent(
                "wittypi_temperature.cgi",
                isDirectory: false
            )

        let keychainAccounts = [
            "x-pi-secret@\(device.webHost)",
            "x-pi-secret@\(device.host)",
            "pi-secret@\(device.webHost)",
            "pi-secret@\(device.host)"
        ]

        _viewModel = StateObject(
            wrappedValue: RPIMetricsViewModel(
                monitorURL: metricsURL,
                deviceID: device.id,
                piSecretAccounts: keychainAccounts
            )
        )

        _wittyPiViewModel = StateObject(
            wrappedValue: WittyPiTemperatureViewModel(
                endpointURL: wittyPiURL,
                keychainAccounts: keychainAccounts
            )
        )

        _heartbeatViewModel = StateObject(
            wrappedValue: PiHeartbeatEndpointViewModel(
                endpointURL: nil,
                keychainAccounts: keychainAccounts
            )
        )
        
        print(
            """
            [RPIMetricsView][Init]
            device=\(device.name)
            metricsURL=\(metricsURL.absoluteString)
            wittyPiURL=\(wittyPiURL.absoluteString)
            webHost=\(device.webHost)
            webPort=\(device.webPort)
            webUsesHTTPS=\(device.webUsesHTTPS)
            """
        )
    }

    @State private var selectedCategory: RPIMetricCategory?
    @State private var showingChart = false
    @State private var showingClearHistoryConfirmation = false
    @AppStorage("rpiMetrics.historyWindow")
    private var historyWindowRawValue = MetricHistoryWindow.oneHour.rawValue

    private var selectedHistoryWindow: MetricHistoryWindow {
        MetricHistoryWindow(rawValue: historyWindowRawValue) ?? .oneHour
    }

    var body: some View {
        List {
            Section { headerSection }
            Section {
                PiHeartbeatEKGView(
                    status: heartbeatViewModel.status,
                    lastUpdated: heartbeatViewModel.lastHeartbeat
                )
            }
            if let error = viewModel.errorMessage {
                Section { errorSection(error) }
            }
            Section {
                quickStatsSection
            }

            Section {
                let cpuTemperatureCelsius = viewModel.metricsForCategory(.temperature)
                    .first { metric in
                        let key = metric.key.lowercased()

                        return key.contains("cpu") ||
                               key.contains("core") ||
                               key.contains("soc") ||
                               key.contains("temperature")
                    }?
                    .numericValue

                let cpuTemperatureFahrenheit = cpuTemperatureCelsius.map {
                    ($0 * 9.0 / 5.0) + 32.0
                }

                WittyPiTemperatureCard(
                    temperatureCelsius: cpuTemperatureCelsius,
                    temperatureFahrenheit: cpuTemperatureFahrenheit,
                    lastUpdated: viewModel.lastUpdated,
                    isLoading: viewModel.isLoading,
                    errorMessage: viewModel.errorMessage
                )
            }

            if viewModel.hasRecentLoadData {
                Section {
                    RecentLoadChart(
                        cpu: viewModel.recentCPUData,
                        memory: viewModel.recentMemoryData,
                        temperature: viewModel.recentTemperatureData,
                        historyWindowTitle: selectedHistoryWindow.title
                    )
                }
            }

            ForEach(RPIMetricCategory.allCases, id: \.self) { category in
                let metrics = viewModel.metricsForCategory(category)
                if !metrics.isEmpty {
                    Section {
                        categoryGrid(category, metrics: metrics)
                    } header: {
                        HStack {
                            Image(systemName: category.icon).foregroundColor(category.color)
                            Text(category.rawValue)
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
                    Text(device.name.isEmpty ? device.host : device.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("History Window", selection: $historyWindowRawValue) {
                        ForEach(MetricHistoryWindow.allCases) { window in
                            Text(window.title).tag(window.rawValue)
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        showingClearHistoryConfirmation = true
                    } label: {
                        Label("Clear Metric History", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Metric history options")
            }
        }
        .refreshable {
            async let metrics: Void = viewModel.refreshOnce()
            async let wittyPi: Void = wittyPiViewModel.refreshOnce()
            async let heartbeat: Void = heartbeatViewModel.refreshOnce()

            _ = await (metrics, wittyPi, heartbeat)
        }
        .task {
            viewModel.configureHistoryWindow(
                selectedHistoryWindow
            )

            devicesVM.requestRefresh(
                .single(device),
                reason: "RPIMetricsView-refresh"
            )

            await viewModel.refreshOnce()

            if let hostname = viewModel.resolvedHostname {
                heartbeatViewModel.configure(
                    hostname: hostname
                )
            }

            async let metrics: Void =
                viewModel.startPolling()

            async let wittyPi: Void =
                wittyPiViewModel.startPolling()

            async let heartbeat: Void =
                heartbeatViewModel.startPolling()

            _ = await (
                metrics,
                wittyPi,
                heartbeat
            )
        }
        .onChange(of: historyWindowRawValue) { _, _ in
            viewModel.configureHistoryWindow(selectedHistoryWindow)
        }
        .onChange(of: viewModel.resolvedHostname) { _, hostname in
            guard let hostname else {
                return
            }

            heartbeatViewModel.configure(
                hostname: hostname
            )
        }
        .confirmationDialog(
            "Clear all saved metric history for \(device.name.isEmpty ? device.host : device.name)?",
            isPresented: $showingClearHistoryConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                Task { await viewModel.clearHistory() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the chart samples stored for this device. New samples will begin collecting immediately.")
        }
        .onDisappear {
            viewModel.stopPolling()
            wittyPiViewModel.stopPolling()
            heartbeatViewModel.stopPolling()
        }
        .sheet(isPresented: $showingChart) {
            if let selectedMetric = viewModel.selectedMetric {
                MetricChartView(
                    metricName: selectedMetric,
                    data: viewModel.historicalDataForMetric(selectedMetric)
                )
            }
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "server.rack").foregroundColor(.blue)
                Text("Raspberry Pi System Monitor").font(.headline)
                Spacer()
            }
            if let last = viewModel.lastUpdated {
                HStack {
                    Text("Last Updated:").foregroundStyle(.secondary)
                    Text(last.formatted(date: .omitted, time: .standard))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var quickStatsSection: some View {
        let ambientFahrenheit = wittyPiViewModel.temperatureFahrenheit

        let ambientCelsius = ambientFahrenheit.map { fahrenheit in
            (fahrenheit - 32.0) * 5.0 / 9.0
        }

        let tempColor: Color = ambientCelsius.map { celsius in
            temperatureColor(for: celsius)
        } ?? .gray

        let cpu = viewModel.metricsForCategory(.performance)
            .first { metric in
                let key = metric.key.lowercased()
                return key.contains("usage") || key.contains("cpu")
            }

        let memory = viewModel.metricsForCategory(.memory)
            .first { metric in
                let key = metric.key.lowercased()
                return key.contains("percent") || key.contains("used")
            }

        let ambientText: String

        if let ambientFahrenheit {
            ambientText = String(
                format: "%.1f °F",
                ambientFahrenheit
            )
        } else {
            ambientText = "—"
        }

        return HStack(spacing: 12) {
            QuickStatCard(
                title: "Ambient",
                value: ambientText,
                color: tempColor,
                icon: "thermometer"
            )

            QuickStatCard(
                title: "CPU",
                value: cpu?.displayValue ?? "—",
                color: .green,
                icon: "cpu"
            )

            QuickStatCard(
                title: "Memory",
                value: memory?.displayValue ?? "—",
                color: .orange,
                icon: "memorychip"
            )
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding(.vertical, 6)
    }
    
    private func errorSection(_ error: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
            VStack(alignment: .leading, spacing: 4) {
                Text("Connection Error").font(.headline).foregroundColor(.red)
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func categoryGrid(_ category: RPIMetricCategory, metrics: [RPIMetricEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(metrics) { metric in
                MetricCard(metric: metric) {
                    viewModel.selectedMetric = metric.key
                    showingChart = true
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Reusable bits (cards, chart)

struct QuickStatCard: View {
    let title: String
    let value: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(color).font(.title3)
            Text(value)
                .font(.system(.body, design: .monospaced)).fontWeight(.semibold)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MetricCard: View {
    let metric: RPIMetricEntry
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                Text(metric.key)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack {
                    Text(metric.displayValue)
                        .font(.system(.body, design: .monospaced))
                        .fontWeight(.medium)
                    Spacer()
                    if metric.isPercentage, let n = metric.numericValue {
                        ProgressView(value: min(max(n, 0), 100), total: 100)
                            .progressViewStyle(.linear)
                            .frame(width: 48)
                    }
                }

                if metric.isTemperature, let t = metric.numericValue {
                    TemperatureIndicator(temperature: t)
                }
            }
            .padding(10)
            .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct TemperatureIndicator: View {
    let temperature: Double
    var body: some View {
        let color = temperatureColor(for: temperature)
        let status: String = {
            switch temperature {
            case 0..<50:  return "Cool"
            case 50..<70: return "Warm"
            case 70..<85: return "Hot"
            default:      return "Critical"
            }
        }()

        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(status).font(.caption2).foregroundColor(color)
        }
    }
}

struct MetricChartView: View {
    let metricName: String
    let data: [MetricDataPoint]

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if data.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No historical data available").font(.headline).foregroundColor(.secondary)
                        Text("Data will appear as metrics are collected").font(.body).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Chart(data) { point in
                        LineMark(x: .value("Time", point.timestamp),
                                 y: .value("Value", point.value))
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        AreaMark(x: .value("Time", point.timestamp),
                                 y: .value("Value", point.value))
                            .foregroundStyle(.blue.opacity(0.1))
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            if let date = value.as(Date.self) {
                                AxisValueLabel {
                                    Text(date.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks { value in
                            AxisValueLabel {
                                Text(value.as(Double.self)?.formatted(.number.precision(.fractionLength(1))) ?? "")
                                    .font(.caption2)
                            }
                        }
                    }
                    .frame(height: 300)
                    .padding()
                }
            }
            .navigationTitle(metricName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}


// MARK: - Combined Recent Load Chart

private struct RecentLoadSeriesPoint: Identifiable {
    enum Series: String {
        case cpu = "CPU"
        case memory = "Memory"
        case temperature = "Temperature"
    }

    let id: UUID
    let timestamp: Date
    let value: Double
    let series: Series

    init(point: MetricDataPoint, series: Series) {
        self.id = point.id
        self.timestamp = point.timestamp
        self.value = point.value
        self.series = series
    }
}

struct RecentLoadChart: View {
    let cpu: [MetricDataPoint]
    let memory: [MetricDataPoint]
    let temperature: [MetricDataPoint]
    let historyWindowTitle: String

    private var combined: [RecentLoadSeriesPoint] {
        cpu.map { RecentLoadSeriesPoint(point: $0, series: .cpu) }
        + memory.map { RecentLoadSeriesPoint(point: $0, series: .memory) }
        + temperature.map { RecentLoadSeriesPoint(point: $0, series: .temperature) }
    }

    private var sampleCount: Int {
        max(cpu.count, memory.count, temperature.count)
    }

    private var latestCPU: Double? { cpu.last?.value }
    private var latestMemory: Double? { memory.last?.value }
    private var latestTemperature: Double? { temperature.last?.value }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recent Load")
                    .font(.title3.weight(.bold))

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(sampleCount) sample\(sampleCount == 1 ? "" : "s")")
                        .font(.subheadline.weight(.semibold))
                    Text(historyWindowTitle)
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }

            Chart(combined) { point in
                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Series", point.series.rawValue))
                .lineStyle(seriesStyle(for: point.series))
                .interpolationMethod(.catmullRom)

                PointMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Series", point.series.rawValue))
                .symbolSize(point.series == .temperature ? 28 : 20)
            }
            .chartForegroundStyleScale([
                RecentLoadSeriesPoint.Series.cpu.rawValue: Color.blue,
                RecentLoadSeriesPoint.Series.memory.rawValue: Color.purple,
                RecentLoadSeriesPoint.Series.temperature.rawValue: Color.red
            ])
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(date: .omitted, time: .shortened))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine()
                        .foregroundStyle(.secondary.opacity(0.20))
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text("\(Int(number))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .frame(height: 230)

            VStack(alignment: .leading, spacing: 10) {
                legendRow(
                    title: "CPU",
                    value: latestCPU.map { String(format: "%.1f%%", $0) } ?? "—",
                    icon: "cpu",
                    color: .blue,
                    dashed: false
                )

                legendRow(
                    title: "Memory",
                    value: latestMemory.map { String(format: "%.1f%%", $0) } ?? "—",
                    icon: "memorychip",
                    color: .purple,
                    dashed: true
                )

                legendRow(
                    title: "Temperature",
                    value: latestTemperature.map { String(format: "%.1f °C", $0) } ?? "—",
                    icon: "thermometer.medium",
                    color: .red,
                    dashed: false
                )
            }
        }
        .padding(.vertical, 8)
    }

    private func seriesStyle(for series: RecentLoadSeriesPoint.Series) -> StrokeStyle {
        switch series {
        case .cpu:
            return StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        case .memory:
            return StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [7, 5])
        case .temperature:
            return StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        }
    }

    @ViewBuilder
    private func legendRow(
        title: String,
        value: String,
        icon: String,
        color: Color,
        dashed: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 22)

            LineSample(color: color, dashed: dashed)
                .frame(width: 36, height: 8)

            Text(title)
                .font(.body.weight(.bold))

            Text(value)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
    }
}

private struct LineSample: View {
    let color: Color
    let dashed: Bool

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))

            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(
                    lineWidth: 3,
                    lineCap: .round,
                    dash: dashed ? [7, 5] : []
                )
            )
        }
    }
}

