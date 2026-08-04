//
//  ProcessesView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  ProcessesView.swift
//  SSHSwiftUIDemo
//
//  Horizontally scrollable Raspberry Pi process table.
//  iOS 16+
//

import SwiftUI

struct ProcessesView: View {
    @StateObject private var viewModel: ProcessesViewModel

    private let device: Device

    init(device: Device) {
        self.device = device
        _viewModel = StateObject(wrappedValue: ProcessesViewModel(device: device))
    }

    var body: some View {
        VStack(spacing: 0) {
            deviceBanner
                .padding(.horizontal, 15)
                .padding(.top, 12)
                .padding(.bottom, 14)

            statusStrip
                .padding(.horizontal, 18)
                .padding(.bottom, 8)

            Divider()

            processTable
        }
        .background(Color(.systemBackground))
        .navigationTitle("Processes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await viewModel.refresh(reason: "manual-toolbar")
                    }
                } label: {
                    if viewModel.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .accessibilityLabel("Refresh processes")
                .disabled(viewModel.isRefreshing)
            }
        }
        .searchable(
            text: $viewModel.searchText,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: "Filter PID, user, status, or command"
        )
        .task {
            viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
        .confirmationDialog(
            confirmationTitle,
            isPresented: pendingProcessIsPresented,
            titleVisibility: .visible
        ) {
            if let process = viewModel.pendingProcess {
                Button("Terminate PID \(process.pid) (SIGTERM)", role: .destructive) {
                    Task {
                        await viewModel.performPendingSignal(.terminate)
                    }
                }

                if viewModel.canForceKill(process) {
                    Button("Force Kill PID \(process.pid) (SIGKILL)", role: .destructive) {
                        Task {
                            await viewModel.performPendingSignal(.kill)
                        }
                    }
                }
            }

            Button("Cancel", role: .cancel) {
                viewModel.dismissPendingProcess()
            }
        } message: {
            if let process = viewModel.pendingProcess {
                Text("\(process.user) • \(process.commandName)")
            }
        }
        .alert("Processes Error", isPresented: errorIsPresented) {
            Button("OK", role: .cancel) {
                viewModel.clearError()
            }
        } message: {
            Text(viewModel.errorMessage ?? "Unknown process error.")
        }
    }

    // MARK: - Header

    private var deviceBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "memorychip")
                .font(.system(size: 19, weight: .medium))

            Image(systemName: "play.fill")
                .font(.caption2.weight(.black))

            Text(viewModel.displayName)
                .font(.title3.weight(.bold))
                .foregroundStyle(.blue)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let hostname = viewModel.remoteHostname,
               hostname.caseInsensitiveCompare(viewModel.displayName) != .orderedSame {
                Text(hostname)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 54)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var statusStrip: some View {
        HStack(spacing: 8) {
            Label(
                "\(viewModel.displayedProcesses.count) / \(viewModel.processes.count)",
                systemImage: "list.number"
            )

            Text("•")
                .foregroundStyle(.tertiary)

            Label("CGI authenticated", systemImage: "lock.shield")

            Spacer(minLength: 8)

            if let lastUpdated = viewModel.lastUpdated {
                Text(lastUpdated.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit()
            } else if viewModel.isRefreshing {
                Text("Loading…")
            } else {
                Text("Not loaded")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    // MARK: - Table

    private var processTable: some View {
        ZStack {
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        if viewModel.displayedProcesses.isEmpty,
                           !viewModel.isInitialLoading {
                            emptyState
                                .frame(width: ProcessTableLayout.totalWidth)
                        } else {
                            ForEach(viewModel.displayedProcesses) { process in
                                processRow(process)
                            }
                        }
                    } header: {
                        tableHeader
                    }
                }
                .frame(width: ProcessTableLayout.totalWidth, alignment: .leading)
            }

            if viewModel.isInitialLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading process snapshot…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 0) {
            sortableHeader("PID", column: .pid, width: ProcessTableLayout.pid, alignment: .trailing)
            sortableHeader("User", column: .user, width: ProcessTableLayout.user, alignment: .leading)
            sortableHeader("Priority", column: .priority, width: ProcessTableLayout.priority, alignment: .trailing)
            sortableHeader("Nice", column: .nice, width: ProcessTableLayout.nice, alignment: .trailing)
            sortableHeader("Virtual\nMemory", column: .virtualMemory, width: ProcessTableLayout.virtualMemory, alignment: .trailing)
            sortableHeader("Physical\nMemory", column: .residentMemory, width: ProcessTableLayout.residentMemory, alignment: .trailing)
            sortableHeader("Shared\nMemory", column: .sharedMemory, width: ProcessTableLayout.sharedMemory, alignment: .trailing)
            sortableHeader("Status", column: .status, width: ProcessTableLayout.status, alignment: .center)
            sortableHeader("CPU %", column: .cpuPercent, width: ProcessTableLayout.cpu, alignment: .trailing)
            sortableHeader("RAM %", column: .memoryPercent, width: ProcessTableLayout.ram, alignment: .trailing)
            sortableHeader("Time", column: .elapsedTime, width: ProcessTableLayout.elapsed, alignment: .trailing)
            sortableHeader("Command Name", column: .commandName, width: ProcessTableLayout.command, alignment: .leading)

            Text("Kill")
                .font(.headline)
                .foregroundStyle(.blue)
                .frame(width: ProcessTableLayout.kill)
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private func processRow(_ process: RemoteProcess) -> some View {
        HStack(spacing: 0) {
            numericCell(String(process.pid), width: ProcessTableLayout.pid)
            textCell(process.user, width: ProcessTableLayout.user, alignment: .leading)
            numericCell(String(process.priority), width: ProcessTableLayout.priority)
            numericCell(String(process.nice), width: ProcessTableLayout.nice)
            numericCell(String(process.virtualMemoryKB), width: ProcessTableLayout.virtualMemory)
            numericCell(String(process.residentMemoryKB), width: ProcessTableLayout.residentMemory)
            numericCell(String(process.sharedMemoryKB), width: ProcessTableLayout.sharedMemory)
            textCell(process.status, width: ProcessTableLayout.status, alignment: .center, textAlignment: .center)
            numericCell(process.cpuPercent.formatted(.number.precision(.fractionLength(1))), width: ProcessTableLayout.cpu)
            numericCell(process.memoryPercent.formatted(.number.precision(.fractionLength(1))), width: ProcessTableLayout.ram)
            numericCell(process.elapsedTime, width: ProcessTableLayout.elapsed)
            textCell(process.commandName, width: ProcessTableLayout.command, alignment: .leading, lineLimit: 2)

            Group {
                if viewModel.busyPIDs.contains(process.pid) {
                    ProgressView()
                        .controlSize(.small)
                } else if process.canRequestTermination {
                    Button {
                        viewModel.requestTermination(process)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.title3.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .accessibilityLabel("Control PID \(process.pid)")
                } else {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel(process.protectedReason ?? "Protected process")
                }
            }
            .frame(width: ProcessTableLayout.kill)
        }
        .font(.system(.body, design: .default, weight: .semibold))
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private func sortableHeader(
        _ title: String,
        column: ProcessSortColumn,
        width: CGFloat,
        alignment: Alignment
    ) -> some View {
        Button {
            viewModel.selectSortColumn(column)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .multilineTextAlignment(.center)

                if viewModel.sortColumn == column {
                    Image(systemName: viewModel.sortDirection.symbolName)
                        .font(.caption.weight(.bold))
                }
            }
            .font(.headline)
            .foregroundStyle(.blue)
            .padding(.horizontal, 8)
            .frame(width: width,  alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func numericCell(_ value: String, width: CGFloat) -> some View {
        Text(value)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: width,  alignment: .trailing)
    }

    private func textCell(
        _ value: String,
        width: CGFloat,
        alignment: Alignment,
        textAlignment: TextAlignment = .leading,
        lineLimit: Int = 1
    ) -> some View {
        Text(value)
            .lineLimit(lineLimit)
            .multilineTextAlignment(textAlignment)
            .padding(.horizontal, 8)
            .frame(width: width, alignment: alignment)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.searchText.isEmpty ? "list.bullet.rectangle" : "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(viewModel.searchText.isEmpty ? "No processes returned" : "No matching processes")
                .font(.headline)

            Text(
                viewModel.searchText.isEmpty
                ? "Refresh the snapshot or verify the process CGI endpoint."
                : "Change the process filter and try again."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 60)
    }

    // MARK: - Bindings

    private var pendingProcessIsPresented: Binding<Bool> {
        Binding(
            get: { viewModel.pendingProcess != nil },
            set: { presented in
                if !presented {
                    viewModel.dismissPendingProcess()
                }
            }
        )
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { presented in
                if !presented {
                    viewModel.clearError()
                }
            }
        )
    }

    private var confirmationTitle: String {
        guard let process = viewModel.pendingProcess else {
            return "Control Process"
        }
        return "Control PID \(process.pid)?"
    }

}

private enum ProcessTableLayout {
    static let pid: CGFloat = 82
    static let user: CGFloat = 112
    static let priority: CGFloat = 96
    static let nice: CGFloat = 76
    static let virtualMemory: CGFloat = 126
    static let residentMemory: CGFloat = 132
    static let sharedMemory: CGFloat = 124
    static let status: CGFloat = 84
    static let cpu: CGFloat = 92
    static let ram: CGFloat = 92
    static let elapsed: CGFloat = 118
    static let command: CGFloat = 300
    static let kill: CGFloat = 68
    static let rowHeight: CGFloat = 58

    static let totalWidth: CGFloat =
        pid +
        user +
        priority +
        nice +
        virtualMemory +
        residentMemory +
        sharedMemory +
        status +
        cpu +
        ram +
        elapsed +
        command +
        kill
}
