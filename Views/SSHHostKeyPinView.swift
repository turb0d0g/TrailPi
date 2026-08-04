//
//  SSHHostKeyPinView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  SSHHostKeyPinView.swift
//  SSHSwiftUIDemo
//
//  Hidden SSH host-key diagnostics presented from a triple tap.
//

import SwiftUI

struct SSHHostKeyPinView: View {
    let device: Device

    @Environment(\.dismiss) private var dismiss

    @State private var pin: SSHHostKeyPin?
    @State private var loadError: String?
    @State private var isShowingResetConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                statusSection
                endpointSection
                fingerprintSection
                metadataSection
                resetSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("SSH Host Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task(id: pinIdentity) {
                loadPin()
            }
            .confirmationDialog(
                "Remove SSH host-key pin?",
                isPresented: $isShowingResetConfirmation,
                titleVisibility: .visible
            ) {
                Button(
                    "Remove Pin",
                    role: .destructive
                ) {
                    removePin()
                }

                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "The next SSH connection will trust and pin whichever server answers at this host and port. Only remove the pin after independently verifying that the Raspberry Pi SSH host key was intentionally changed."
                )
            }
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(
                    systemName: pin == nil
                        ? "lock.open.trianglebadge.exclamationmark"
                        : "checkmark.shield.fill"
                )
                .font(.title2)
                .foregroundStyle(
                    pin == nil ? .orange : .green
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        pin == nil
                            ? "No Host Key Pinned"
                            : "Host Key Verified"
                    )
                    .font(.headline)

                    Text(statusSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Status")
        } footer: {
            Text(
                "The first successful SSH connection pins the server key. Later connections are rejected if the key changes."
            )
        }
    }

    private var endpointSection: some View {
        Section {
            valueRow(
                title: "Device",
                value: device.name.isEmpty
                    ? device.host
                    : device.name
            )

            valueRow(
                title: "Host",
                value: SSHHostKeyPinStore.normalizeHost(
                    device.host
                )
            )

            valueRow(
                title: "Port",
                value: String(device.port)
            )

            valueRow(
                title: "User",
                value: device.username
            )
        } header: {
            Text("Endpoint")
        }
    }

    private var fingerprintSection: some View {
        Section {
            if let pin {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SHA-256 Fingerprint")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(
                        "SHA256:\(pin.sha256Fingerprint)"
                    )
                    .font(
                        .system(
                            .body,
                            design: .monospaced
                        )
                    )
                    .textSelection(.enabled)
                    .fixedSize(
                        horizontal: false,
                        vertical: true
                    )
                }
                .padding(.vertical, 4)

                ShareLink(
                    item: "SHA256:\(pin.sha256Fingerprint)"
                ) {
                    Label(
                        "Share Fingerprint",
                        systemImage: "square.and.arrow.up"
                    )
                }
            } else {
                Text(
                    "Connect to the device over SSH once to establish the first-use pin."
                )
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Fingerprint")
        }
    }

    private var metadataSection: some View {
        Section {
            if let pin {
                valueRow(
                    title: "Pinned",
                    value: pin.pinnedAt.formatted(
                        date: .abbreviated,
                        time: .standard
                    )
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("Key Type")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(pin.algorithmDescription)
                        .font(
                            .system(
                                .footnote,
                                design: .monospaced
                            )
                        )
                        .textSelection(.enabled)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                }
                .padding(.vertical, 4)

                DisclosureGroup("Serialized Public Key") {
                    Text(pin.keyBlobBase64)
                        .font(
                            .system(
                                .caption,
                                design: .monospaced
                            )
                        )
                        .textSelection(.enabled)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                        .padding(.vertical, 6)
                }
            } else {
                Text("No pin metadata is available.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Pin Details")
        }
    }

    private var resetSection: some View {
        Section {
            Button(
                role: .destructive
            ) {
                isShowingResetConfirmation = true
            } label: {
                Label(
                    "Remove Host-Key Pin",
                    systemImage: "trash"
                )
            }
            .disabled(pin == nil)
        } header: {
            Text("Maintenance")
        } footer: {
            Text(
                "Removing the pin is intentionally manual. The app never clears a mismatched host key automatically."
            )
        }
    }

    private var statusSubtitle: String {
        if pin != nil {
            return "Pinned for \(SSHHostKeyPinStore.normalizeHost(device.host)):\(device.port)"
        }

        return "Awaiting first verified SSH connection"
    }

    private var pinIdentity: String {
        "\(SSHHostKeyPinStore.normalizeHost(device.host)):\(device.port)"
    }

    private func loadPin() {
        do {
            pin = try SSHHostKeyPinStore.loadPin(
                host: device.host,
                port: device.port
            )
            loadError = nil

            print(
                "[SSHHostKeyPinView][Load] device=\(device.id) pinPresent=\(pin != nil)"
            )
        } catch {
            pin = nil
            loadError = error.localizedDescription

            print(
                "[SSHHostKeyPinView][Load] failed device=\(device.id) error=\(error.localizedDescription)"
            )
        }
    }

    private func removePin() {
        do {
            try SSHHostKeyPinStore.removePin(
                host: device.host,
                port: device.port
            )

            pin = nil
            loadError = nil

            print(
                "[SSHHostKeyPinView][Remove] device=\(device.id) success=true"
            )
        } catch {
            loadError = error.localizedDescription

            print(
                "[SSHHostKeyPinView][Remove] device=\(device.id) success=false error=\(error.localizedDescription)"
            )
        }
    }

    private func valueRow(
        title: String,
        value: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)

            Spacer(minLength: 16)

            Text(value)
                .font(
                    .system(
                        .body,
                        design: .monospaced
                    )
                )
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
