//
//  RPIInfoView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/17/26.
//


import SwiftUI

struct RPIInfoView: View {
    @StateObject private var viewModel: RPIInfoViewModel

    init(device: Device) {
        _viewModel = StateObject(wrappedValue: RPIInfoViewModel(device: device))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                deviceBanner

                if viewModel.snapshot == nil, viewModel.isLoading {
                    initialLoadingCard
                }

                if let error = viewModel.errorMessage {
                    errorCard(message: error)
                }

                if let snapshot = viewModel.snapshot {
                    infoCard(
                        title: "GENERAL INFO",
                        icon: "info.bubble",
                        fields: snapshot.general
                    )

                    infoCard(
                        title: "CPU",
                        icon: "cpu",
                        fields: viewModel.cpuFields
                    )

                    if !snapshot.cpu.vulnerabilities.isEmpty {
                        infoCard(
                            title: "CPU VULNERABILITIES",
                            icon: "shield.lefthalf.filled",
                            fields: snapshot.cpu.vulnerabilities
                        )
                    }

                    infoCard(
                        title: "RAM",
                        icon: "memorychip",
                        fields: snapshot.ram
                    )

                    ForEach(Array(snapshot.fileSystems.enumerated()), id: \.offset) { _, fileSystem in
                        infoCard(
                            title: fileSystem.name == "/" ? "FILE SYSTEM" : "FILE SYSTEM — \(fileSystem.name)",
                            icon: "externaldrive",
                            fields: fileSystem.fields
                        )
                    }

                    networkCard(interfaces: snapshot.network)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("Raspberry Pi Info")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if viewModel.snapshot != nil {
                    ShareLink(item: viewModel.shareText) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share Raspberry Pi information")
                }

                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    if viewModel.isLoading, viewModel.snapshot != nil {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isLoading)
                .accessibilityLabel("Refresh Raspberry Pi information")
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
        .task {
            await viewModel.loadIfNeeded()
        }
    }

    private var deviceBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.title3)
                .foregroundStyle(.primary)

            Image(systemName: "play.fill")
                .font(.caption)
                .foregroundStyle(.primary)

            Text(viewModel.device.name.isEmpty ? viewModel.device.host : viewModel.device.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.blue)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)

            if let lastRefresh = viewModel.lastRefresh {
                Text(lastRefresh, style: .time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private var initialLoadingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 3) {
                Text("Collecting Raspberry Pi information")
                    .font(.headline)
                Text(viewModel.endpoint.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(cardBackground)
    }

    private func errorCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Raspberry Pi Info Failed", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.red)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Text(viewModel.endpoint.absoluteString)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Button("Retry") {
                Task { await viewModel.refresh() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isLoading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(cardBackground)
    }

    private func infoCard(
        title: String,
        icon: String,
        fields: [RPIInfoField]
    ) -> some View {
        VStack(spacing: 0) {
            cardHeader(title: title, icon: icon)

            Divider()

            VStack(spacing: 14) {
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    infoRow(field)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .background(cardBackground)
    }

    private func networkCard(
        interfaces: [RPIInfoNetworkInterface]
    ) -> some View {
        VStack(spacing: 0) {
            cardHeader(title: "NETWORK", icon: "network")

            Divider()

            VStack(alignment: .leading, spacing: 24) {
                ForEach(Array(interfaces.enumerated()), id: \.offset) { _, interface in
                    VStack(alignment: .leading, spacing: 14) {
                        Text(interface.name)
                            .font(.title3.weight(.bold))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        ForEach(Array(interface.fields.enumerated()), id: \.offset) { _, field in
                            infoRow(field)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .background(cardBackground)
    }

    private func cardHeader(title: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.blue)
                .frame(width: 34)

            Text(title)
                .font(.title3.weight(.bold))

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .frame(minHeight: 64)
    }

    private func infoRow(_ field: RPIInfoField) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(field.label + ":")
                .font(.body.weight(.semibold))
                .foregroundStyle(.blue)
                .frame(width: 132, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(field.value.isEmpty ? "—" : field.value)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
    }
}
