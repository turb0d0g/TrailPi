//
//  SMSControlView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


import SwiftUI

struct SMSControlView: View {
    let device: Device

    @StateObject private var viewModel:
        SMSControlViewModel

    @State private var isShowingSettings = false
    @State private var pendingPrivilegedCommand:
        HairPiSMSCommand?

    @State private var isShowingPrivilegedConfirmation =
        false

    private let columns = [
        GridItem(.flexible()),
        GridItem(.flexible())
    ]

    init(device: Device) {
        self.device = device

        _viewModel = StateObject(
            wrappedValue:
                SMSControlViewModel(device: device)
        )

        HairPiSMSLog.info(
            "SMSControlView init device=\(device.name)"
        )
    }

    var body: some View {
        ScrollView {
            VStack(
                alignment: .leading,
                spacing: 18
            ) {
                connectionCard
                routineCommandsCard
                privilegedCommandsCard
                resultCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(
            Color(.systemGroupedBackground)
        )
        .navigationTitle(
            "SMS Emergency Control"
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(
                placement: .topBarTrailing
            ) {
                Button {
                    HairPiSMSLog.info(
                        "SMS settings button tapped"
                    )
                    isShowingSettings = true
                } label: {
                    Image(
                        systemName: "gearshape"
                    )
                }
                .accessibilityLabel(
                    "SMS settings"
                )
            }
        }
        .sheet(
            isPresented: $isShowingSettings
        ) {
            settingsSheet
        }
        .sheet(
            isPresented: Binding(
                get: {
                    viewModel.isShowingComposer
                },
                set: { newValue in
                    HairPiSMSLog.info(
                        "Composer sheet state=\(newValue)"
                    )

                    if !newValue {
                        viewModel.dismissComposer()
                    }
                }
            )
        ) {
            HairPiMessageComposer(
                recipient:
                    viewModel.sanitizedPhoneNumber,
                body:
                    viewModel.pendingBody
            ) {
                viewModel.handleComposerResult($0)
            }
        }
        .alert(
            "Confirm Privileged Command",
            isPresented:
                $isShowingPrivilegedConfirmation
        ) {
            Button(
                "Cancel",
                role: .cancel
            ) {
                HairPiSMSLog.info(
                    "Privileged command cancelled"
                )
                pendingPrivilegedCommand = nil
            }

            Button(
                "Send",
                role: .destructive
            ) {
                guard let command =
                        pendingPrivilegedCommand else {
                    HairPiSMSLog.warning(
                        "No privileged command pending"
                    )
                    return
                }

                HairPiSMSLog.info(
                    "Privileged command confirmed " +
                    "command=\(command.rawValue)"
                )

                viewModel.prepare(
                    command: command
                )

                pendingPrivilegedCommand = nil
            }
        } message: {
            Text(
                "This command can change the Pi's power state."
            )
        }
        .alert(
            "SMS Error",
            isPresented: Binding(
                get: {
                    viewModel.errorMessage != nil
                },
                set: { newValue in
                    if !newValue {
                        viewModel.errorMessage = nil
                    }
                }
            )
        ) {
            Button(
                "OK",
                role: .cancel
            ) {}
        } message: {
            Text(
                viewModel.errorMessage ?? ""
            )
        }
        .onAppear {
            HairPiSMSLog.info(
                "SMSControlView appeared"
            )
        }
        .onDisappear {
            HairPiSMSLog.info(
                "SMSControlView disappeared"
            )
        }
    }

    private var connectionCard: some View {
        VStack(
            alignment: .leading,
            spacing: 10
        ) {
            Label(
                "Out-of-Band Control",
                systemImage:
                    "message.badge.waveform"
            )
            .font(.headline)

            Text(device.name)
                .font(.title3.weight(.semibold))

            Text(
                viewModel.sanitizedPhoneNumber
                    .isEmpty
                    ? "No EC25 phone number configured"
                    : viewModel.sanitizedPhoneNumber
            )
            .font(
                .system(
                    .body,
                    design: .monospaced
                )
            )

            Text(
                "Routine commands use the manual PIN. " +
                "Wake and shutdown use signed HMAC commands."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding()
        .background(
            .background,
            in: RoundedRectangle(
                cornerRadius: 16,
                style: .continuous
            )
        )
    }

    private var routineCommandsCard: some View {
        commandSection(
            title: "Routine Commands",
            commands:
                HairPiSMSCommand.routineCommands
        )
    }

    private var privilegedCommandsCard: some View {
        commandSection(
            title: "Privileged Commands",
            commands:
                HairPiSMSCommand.privilegedCommands
        )
    }

    private func commandSection(
        title: String,
        commands: [HairPiSMSCommand]
    ) -> some View {
        VStack(
            alignment: .leading,
            spacing: 12
        ) {
            Text(title)
                .font(.headline)

            LazyVGrid(
                columns: columns,
                spacing: 12
            ) {
                ForEach(commands) { command in
                    commandButton(command)
                }
            }
        }
    }

    private func commandButton(
        _ command: HairPiSMSCommand
    ) -> some View {
        Button {
            HairPiSMSLog.info(
                "SMS command button tapped " +
                "command=\(command.rawValue)"
            )

            if command.requiresHMAC {
                pendingPrivilegedCommand =
                    command

                isShowingPrivilegedConfirmation =
                    true
            } else {
                viewModel.prepare(
                    command: command
                )
            }
        } label: {
            VStack(spacing: 9) {
                Image(
                    systemName:
                        command.systemImage
                )
                .font(.title2)

                Text(command.title)
                    .font(
                        .subheadline.weight(
                            .semibold
                        )
                    )
                    .multilineTextAlignment(
                        .center
                    )
            }
            .frame(
                maxWidth: .infinity,
                minHeight: 86
            )
        }
        .buttonStyle(.borderedProminent)
        .tint(
            command.requiresHMAC
                ? .red
                : nil
        )
    }

    private var resultCard: some View {
        VStack(
            alignment: .leading,
            spacing: 8
        ) {
            Text("Last Result")
                .font(.headline)

            Text(viewModel.lastResult)
                .foregroundStyle(.secondary)

            if let command =
                viewModel.lastCommand {
                Text(
                    "Command: \(command.rawValue)"
                )
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            }
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding()
        .background(
            .background,
            in: RoundedRectangle(
                cornerRadius: 16,
                style: .continuous
            )
        )
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("EC25 SIM") {
                    TextField(
                        "Phone number",
                        text:
                            $viewModel.phoneNumber
                    )
                    .keyboardType(.phonePad)
                    .textContentType(
                        .telephoneNumber
                    )
                }

                Section(
                    "Manual SMS Authentication"
                ) {
                    SecureField(
                        "6–12 digit PIN",
                        text:
                            $viewModel.manualPIN
                    )
                    .keyboardType(.numberPad)

                    Text(
                        "Use the PIN configured in " +
                        "/etc/hairpi/sms-command-pin."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section(
                    "Privileged HMAC Authentication"
                ) {
                    SecureField(
                        "HMAC secret",
                        text:
                            $viewModel.hmacSecret
                    )
                    .textInputAutocapitalization(
                        .never
                    )
                    .autocorrectionDisabled()

                    Button(
                        "Save Secret to Keychain"
                    ) {
                        HairPiSMSLog.info(
                            "Save SMS HMAC button tapped"
                        )
                        viewModel.saveHMACSecret()
                    }

                    Text(
                        "Use the 64-character secret printed by the Pi receiver installer."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("SMS Settings")
            .navigationBarTitleDisplayMode(
                .inline
            )
            .toolbar {
                ToolbarItem(
                    placement:
                        .confirmationAction
                ) {
                    Button("Done") {
                        HairPiSMSLog.info(
                            "SMS settings closed"
                        )
                        isShowingSettings = false
                    }
                }
            }
        }
    }
}
