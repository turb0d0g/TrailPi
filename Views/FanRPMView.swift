//
//  FanRPMView.swift
//  SSHSwiftUIDemo
//

import SwiftUI

struct FanRPMView: View {
    let device: Device

    @StateObject private var viewModel: FanRPMViewModel

    init(device: Device) {
        self.device = device
        _viewModel = StateObject(wrappedValue: FanRPMViewModel(device: device))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                rpmCard

                diagnosticsCard

                if let error = viewModel.lastError, !error.isEmpty {
                    errorCard(error)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 30)
        }
        .navigationTitle("Fan RPM")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        await viewModel.refresh()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.headline.weight(.semibold))
                }
            }
        }
        .task {
            viewModel.startPolling(every: 3.0)
        }
        .onDisappear {
            viewModel.stopPolling()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(healthColor.opacity(0.18))
                    .frame(width: 52, height: 52)

                Image(systemName: "fanblades")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(healthColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Tachometer")
                    .font(.title2.weight(.bold))

                Text(device.name)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var rpmCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(viewModel.rpm)")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()

                Text("RPM")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Circle()
                    .fill(healthColor)
                    .frame(width: 14, height: 14)
            }

            Text(rpmStatusText)
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var diagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tach Diagnostics")
                .font(.title2.weight(.bold))

            VStack(spacing: 10) {
                diagnosticRow("Tach GPIO", viewModel.tachGPIO.map { "BCM \($0)" } ?? "—")
                diagnosticRow("Pulses / Rev", viewModel.pulsesPerRev.map(String.init) ?? "—")
                diagnosticRow("Pulses", viewModel.pulses.map(String.init) ?? "—")
                diagnosticRow("Changes", viewModel.changes.map(String.init) ?? "—")
                diagnosticRow("High Samples", viewModel.high.map(String.init) ?? "—")
                diagnosticRow("Low Samples", viewModel.low.map(String.init) ?? "—")
                diagnosticRow("Elapsed", viewModel.elapsed.map { String(format: "%.3fs", $0) } ?? "—")
            }
        }
        .padding(22)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
                .textSelection(.enabled)
        }
    }

    private func errorCard(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)

            Text(error)
                .font(.callout.weight(.semibold))
                .textSelection(.enabled)
        }
        .padding()
        .background(Color.yellow.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var healthColor: Color {
        if viewModel.lastError != nil {
            return .yellow
        }

        if viewModel.rpm <= 0 {
            return .red
        }

        if viewModel.rpm < 800 {
            return .orange
        }

        return .green
    }

    private var rpmStatusText: String {
        if let error = viewModel.lastError, !error.isEmpty {
            return "RPM probe has an error"
        }

        if viewModel.rpm <= 0 {
            return "No tach pulses detected"
        }

        if viewModel.rpm < 800 {
            return "Fan spinning slowly"
        }

        return "Fan tach signal live"
    }
}
