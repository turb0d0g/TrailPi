//
//  DeviceDetailView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/25.
//
/*
import SwiftUI

struct DeviceDetailView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel
    @EnvironmentObject private var router: NavigationRouter

    @StateObject private var viewModel: DeviceDetailViewModel

    @State private var showingCredentialEditor = false
    @State private var isStartingCamera = false
    @State private var cameraErrorMessage: String?

    init(device: Device) {
        _viewModel = StateObject(
            wrappedValue: DeviceDetailViewModel(device: device, router: nil)
        )
    }

    var body: some View {
        List {
            Section {
                deviceHeader
            }

            Section("Actions") {
                actionButton(icon: "terminal.fill", title: "SSH Shell", subtitle: viewModel.device.sshEndpointDescription, action: viewModel.openShell)
                actionButton(icon: "gauge.with.dots.needle.67percent", title: "RPI Metrics", subtitle: "System / CPU / Memory / Network", action: viewModel.openMetrics)
                actionButton(icon: "antenna.radiowaves.left.and.right", title: "4G / LTE", subtitle: "Sixfab modem, routing, and tunnel status", action: viewModel.openSixfab)
                actionButton(icon: "folder.fill", title: "File Manager", subtitle: "Browse and manage remote files", action: viewModel.openFileManager)
                actionButton(icon: "fan.fill", title: "Noctua PWM", subtitle: "Fan speed, temperature, voltage, and mode", action: viewModel.openNoctuaPWM)
                actionButton(icon: "airplane.departure", title: "RPi Info", subtitle: "RAM, CPU, and more", action: viewModel.openRpiInfo)

                Button {
                    showingCredentialEditor = true
                } label: {
                    row(icon: "key.horizontal.fill", title: "CGI Credentials", subtitle: "Edit and verify X-Pi-Secret")
                }

                Button {
                    Task { await openCameraAfterStartingStream() }
                } label: {
                    HStack(spacing: 12) {
                        rowContent(icon: "camera.aperture", title: "Camera (Libcamera)", subtitle: isStartingCamera ? "Starting camera stream…" : "HLS + snapshot controls")
                        if isStartingCamera {
                            ProgressView()
                        } else {
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .disabled(isStartingCamera)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 10) {
                    let triple = devicesVM.serviceStatuses[viewModel.device.id] ?? ServiceTriple()
                    LabeledTripleStatusDots(ssh: triple.ssh, hls: triple.hls, http: triple.http, size: 10, spacing: 4)
                    Text(viewModel.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .onAppear {
            viewModel.attachRouterIfNeeded(router)
        }
        .sheet(isPresented: $showingCredentialEditor) {
            DeviceCredentialsEditorView(device: viewModel.device)
        }
        .alert("Camera Could Not Start", isPresented: cameraErrorIsPresented) {
            Button("OK", role: .cancel) { cameraErrorMessage = nil }
        } message: {
            Text(cameraErrorMessage ?? "Unknown camera startup error.")
        }
    }

    private var cameraErrorIsPresented: Binding<Bool> {
        Binding(
            get: { cameraErrorMessage != nil },
            set: { if !$0 { cameraErrorMessage = nil } }
        )
    }

    @MainActor
    private func openCameraAfterStartingStream() async {
        guard !isStartingCamera else { return }
        isStartingCamera = true
        defer { isStartingCamera = false }

        print("[DeviceDetail][CAMERA] startup begin device=\(viewModel.device.id) lan=\(viewModel.device.host) web=\(viewModel.device.webHost)")

        do {
            let result = try await CameraCGI.startStream(device: viewModel.device)
            print("[DeviceDetail][CAMERA] startup success endpoint=\(result.endpointURL.absoluteString) status=\(result.statusCode)")
            viewModel.openCamera()
        } catch {
            print("[DeviceDetail][CAMERA] startup failed error=\(error.localizedDescription)")
            cameraErrorMessage = error.localizedDescription
        }
    }

    private var deviceHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            rowLine("SSH Host", value: viewModel.device.host)
            rowLine("SSH Port", value: String(viewModel.device.port))
            rowLine("User", value: viewModel.device.username)
            rowLine("Web Host", value: viewModel.device.webHost)
            rowLine("Web Port", value: String(viewModel.device.webPort))
            rowLine("Web Scheme", value: viewModel.device.webScheme)
            if let when = viewModel.device.lastSeen {
                rowLine("Last Seen", value: when.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .padding(.vertical, 6)
    }

    private func actionButton(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            row(icon: icon, title: title, subtitle: subtitle)
        }
    }

    private func row(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            rowContent(icon: icon, title: title, subtitle: subtitle)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func rowContent(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(.systemGray6))
                    .frame(width: 34, height: 34)
                Image(systemName: icon).font(.subheadline)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private func rowLine(_ key: String, value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(.body, design: .monospaced))
        }
    }
}
*/

import SwiftUI

struct DeviceDetailView: View {
    @EnvironmentObject private var devicesVM: DevicesViewModel
    @EnvironmentObject private var router: NavigationRouter

    @StateObject private var viewModel: DeviceDetailViewModel

    @State private var showingCredentialEditor = false
    @State private var showingSSHHostKeyPin = false

    init(device: Device) {
        _viewModel = StateObject(
            wrappedValue: DeviceDetailViewModel(
                device: device,
                router: nil
            )
        )
    }

    var body: some View {
        List {
            Section {
                deviceHeader
                    .contentShape(Rectangle())
                    .onTapGesture(count: 3) {
                        presentSSHHostKeyPin()
                    }
            }

            Section("Actions") {
                actionButton(
                    icon: "terminal.fill",
                    title: "SSH Shell",
                    subtitle: viewModel.device.sshEndpointDescription,
                    action: viewModel.openShell
                )

                actionButton(
                    icon: "gauge.with.dots.needle.67percent",
                    title: "RPI Metrics",
                    subtitle: "System / CPU / Memory / Network",
                    action: viewModel.openMetrics
                )

                actionButton(
                    icon: "antenna.radiowaves.left.and.right",
                    title: "4G / LTE",
                    subtitle: "Sixfab modem, routing, and tunnel status",
                    action: viewModel.openSixfab
                )

                actionButton(
                    icon: "folder.fill",
                    title: "File Manager",
                    subtitle: "Browse and manage remote files",
                    action: viewModel.openFileManager
                )

                actionButton(
                    icon: "fan.fill",
                    title: "Noctua PWM",
                    subtitle: "Fan speed, temperature, voltage, and mode",
                    action: viewModel.openNoctuaPWM
                )

                // RPi Relay
                actionButton(
                    icon: "switch.2",
                    title: "RPI Relay",
                    subtitle: "Relay state and remote controls",
                    action: viewModel.openRPiRelay
                )

                // Processes
                Button {
                    viewModel.openProcesses()
                } label: {
                    row(
                        icon: "list.bullet.rectangle",
                        title: "Processes",
                        subtitle: "Running processes and system usage"
                    )
                }

                actionButton(
                    icon: "airplane.departure",
                    title: "RPi Info",
                    subtitle: "RAM, CPU, and more",
                    action: viewModel.openRpiInfo
                )
                
                Button {
                    showingCredentialEditor = true
                } label: {
                    row(
                        icon: "key.horizontal.fill",
                        title: "CGI Credentials",
                        subtitle: "Edit and verify X-Pi-Secret"
                    )
                }

                actionButton(
                    icon: "camera.aperture",
                    title: "Camera (Libcamera)",
                    subtitle: "Live stream, snapshots, and recording",
                    action: viewModel.openCamera
                )
                
                Divider()
                
                Button {
                    print(
                        "[DeviceDetailView] SMS Emergency Control tapped " +
                        "device=\(viewModel.device.name)"
                    )
                    viewModel.openSMSControl()
                } label: {
                    Label(
                        "SMS Emergency Control",
                        systemImage: "message.badge.waveform"
                    )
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
                        devicesVM.serviceStatuses[viewModel.device.id] ??
                        ServiceTriple()

                    LabeledTripleStatusDots(
                        ssh: triple.ssh,
                        hls: triple.hls,
                        http: triple.http,
                        size: 10,
                        spacing: 4
                    )

                    Text(viewModel.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 3) {
                    presentSSHHostKeyPin()
                }
            }
        }
        .onAppear {
            viewModel.attachRouterIfNeeded(router)
        }
        .sheet(isPresented: $showingCredentialEditor) {
            DeviceCredentialsEditorView(
                device: viewModel.device
            )
        }
        .sheet(isPresented: $showingSSHHostKeyPin) {
            SSHHostKeyPinView(
                device: viewModel.device
            )
        }
    }

    private var deviceHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            rowLine(
                "SSH Host",
                value: viewModel.device.host
            )

            rowLine(
                "SSH Port",
                value: String(viewModel.device.port)
            )

            rowLine(
                "User",
                value: viewModel.device.username
            )

            rowLine(
                "Web Host",
                value: viewModel.device.webHost
            )

            rowLine(
                "Web Port",
                value: String(viewModel.device.webPort)
            )

            rowLine(
                "Web Scheme",
                value: viewModel.device.webScheme
            )

            if let when = viewModel.device.lastSeen {
                rowLine(
                    "Last Seen",
                    value: when.formatted(
                        date: .abbreviated,
                        time: .shortened
                    )
                )
            }
        }
        .padding(.vertical, 6)
    }

    private func presentSSHHostKeyPin() {
        print(
            "[DeviceDetailView][SSHHostKeyPin][Present] " +
            "deviceID=\(viewModel.device.id) " +
            "host=\(viewModel.device.host) " +
            "port=\(viewModel.device.port) " +
            "username=\(viewModel.device.username)"
        )

        showingSSHHostKeyPin = true
    }

    private func actionButton(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            row(
                icon: icon,
                title: title,
                subtitle: subtitle
            )
        }
    }

    private func row(
        icon: String,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 12) {
            rowContent(
                icon: icon,
                title: title,
                subtitle: subtitle
            )

            Image(systemName: "chevron.right")
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func rowContent(
        icon: String,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(
                    cornerRadius: 8,
                    style: .continuous
                )
                .fill(Color(.systemGray6))
                .frame(width: 34, height: 34)

                Image(systemName: icon)
                    .font(.subheadline)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private func rowLine(
        _ key: String,
        value: String
    ) -> some View {
        HStack {
            Text(key)
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(
                    .system(
                        .body,
                        design: .monospaced
                    )
                )
        }
    }
    
    
}
