//
//  CloudflaredInspectorView.swift
//  SSHSwiftUIDemo
//
//  UI for Cloudflared tunnel health + URL discovery.
//  Uses CloudflaredInspectorViewModel (cloudflared_inspector.cgi shape).
//
//  iOS 16+
//

//
//  CloudflaredInspectorView.swift
//  SSHSwiftUIDemo
//
//  UI for Cloudflared tunnel health + URL discovery.
//  Uses CloudflaredInspectorViewModel (cloudflared_inspector.cgi shape).
//
//  iOS 16+
//
//
//  CloudflaredInspectorView.swift
//  SSHSwiftUIDemo
//
//  Existing UI preserved. Transport now supports remote CGI and SSH fallback.
//

import SwiftUI

public struct CloudflaredInspectorView: View {
    let device: Device
    public let title: String

    @StateObject private var viewModel: CloudflaredInspectorViewModel

    init(
        device: Device,
        title: String = "Cloudflared Inspector"
    ) {
        self.device = device
        self.title = title

        _viewModel = StateObject(
            wrappedValue: CloudflaredInspectorViewModel(
                device: device,
                remoteBaseCGIURL: CloudflaredRemoteEndpoint.baseCGIURL,
                preferredTunnelName: "remote.hairpi.org",
                expectedStableURL: "https://remote.hairpi.org",
                debugLabel: "CloudflaredInspector[\(device.name.isEmpty ? device.host : device.name)]"
            )
        )

        print("""
        [CloudflaredInspectorView][Init]
          deviceID=\(device.id.uuidString)
          deviceName=\(device.name)
          remoteCGI=\(CloudflaredRemoteEndpoint.baseCGIURL.absoluteString)
          ssh=\(device.username)@\(device.host):\(device.port)
        """)
    }

    public var body: some View {
        List {
            statusSection
            tunnelSection
            urlsSection
            metaSection

            if !viewModel.lastRawBody
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty {
                rawSection
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.refreshOnce() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoading)
            }
        }
        .task(id: device.id) {
            print(
                "[CloudflaredInspectorView] lifecycle task started device=\(device.id)"
            )

            await viewModel.refreshOnce()
            viewModel.startPolling(interval: 3)

            do {
                while !Task.isCancelled {
                    try await Task.sleep(
                        nanoseconds: 2_000_000_000
                    )
                }
            } catch {
                // Expected when the view disappears.
            }

            viewModel.stopPolling()

            print(
                "[CloudflaredInspectorView] lifecycle task stopped device=\(device.id)"
            )
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(
                    systemName: viewModel.tunnelOK
                        ? "checkmark.seal.fill"
                        : "xmark.octagon.fill"
                )
                .symbolRenderingMode(.hierarchical)

                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        viewModel.tunnelOK
                            ? "Tunnel Healthy"
                            : "Tunnel Unhealthy"
                    )
                    .font(.headline)

                    if viewModel.isLoading {
                        Text("Updating…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let error = viewModel.tunnelError,
                              !error.trimmingCharacters(
                                in: .whitespacesAndNewlines
                              ).isEmpty {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    } else {
                        Text("cloudflared_inspector.cgi")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }

            if let error = viewModel.lastError,
               !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Last Error: \(error)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Status")
        }
    }

    private var tunnelSection: some View {
        Section {
            row("Tunnel Name", value: viewModel.tunnelName ?? "—")
            row("Tunnel ID", value: viewModel.tunnelID ?? "—")
            row("Tunnel Count", value: "\(viewModel.tunnelCount)")
            row("Connector Count", value: "\(viewModel.connectorCount)")
        } header: {
            Text("Tunnel")
        }
    }

    private var urlsSection: some View {
        Section {
            urlRow("Stable URL", value: viewModel.tunnelStableURL)
            urlRow("Temp URL", value: viewModel.dynamicTempURL)
        } header: {
            Text("URLs")
        } footer: {
            Text(
                "Stable URL is what you *want* (hairpi.org). Temp URL is the Cloudflare-generated fallback."
            )
        }
    }

    private var metaSection: some View {
        Section {
            row("Base CGI", value: viewModel.activeSource)
            row(
                "Last Updated",
                value: viewModel.lastUpdated.map {
                    Self.timeFormatter.string(from: $0)
                } ?? "—"
            )
        } header: {
            Text("Diagnostics")
        }
    }

    private var rawSection: some View {
        Section {
            DisclosureGroup {
                Text(viewModel.lastRawBody)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(nil)
            } label: {
                Text("Raw Response")
            }
        } header: {
            Text("Debug")
        } footer: {
            Text(
                "If the inspector breaks again, this is the body Swift received (decode failures usually mean HTML/log noise or schema drift)."
            )
        }
    }

    @ViewBuilder
    private func row(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func urlRow(_ title: String, value: String?) -> some View {
        let trimmed = value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayValue = trimmed?.isEmpty == false ? trimmed : nil

        if let displayValue {
            HStack {
                Text(title)
                Spacer()

                let normalized = displayValue.hasPrefix("http://")
                    || displayValue.hasPrefix("https://")
                    ? displayValue
                    : "https://\(displayValue)"

                if let url = URL(string: normalized) {
                    Link(displayValue, destination: url)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                } else {
                    Text(displayValue)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                }
            }
            .textSelection(.enabled)
        } else {
            row(title, value: "—")
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()
}
