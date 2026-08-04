//
//  SSHCommandResult.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  SSHCommandExecutor.swift
//  SSHSwiftUIDemo
//
//  Dedicated, non-PTY SSH command execution using SwiftNIO + NIOSSH.
//  This does not touch the interactive terminal SSHManager.
//

import Foundation
import NIO
import NIOSSH
import CryptoKit
import OSLog

struct SSHCommandResult {
    let stdout: Data
    let stderr: Data
    let exitStatus: Int
    let elapsed: TimeInterval
}

enum SSHCommandExecutorError: LocalizedError {
    case missingPassword(String)
    case unsupportedAuthentication
    case connectionFailed(String)
    case channelCreationFailed
    case timeout(TimeInterval)
    case commandFailed(status: Int, stderr: String)
    case noExitStatus

    var errorDescription: String? {
        switch self {
        case .missingPassword(let account):
            return "No cached SSH password found for \(account)"
        case .unsupportedAuthentication:
            return "SSH server did not offer password authentication"
        case .connectionFailed(let message):
            return "SSH connection failed: \(message)"
        case .channelCreationFailed:
            return "SSH exec channel creation failed"
        case .timeout(let seconds):
            return "SSH command timed out after \(seconds) seconds"
        case .commandFailed(let status, let stderr):
            return "SSH command exited \(status): \(stderr)"
        case .noExitStatus:
            return "SSH command channel closed without an exit status"
        }
    }
}

actor SSHCommandExecutor {
    private let log = Logger(
        subsystem: "com.SSHSwiftUIDemo",
        category: "SSHCommandExecutor"
    )

    func execute(
        device: Device,
        command: String,
        timeout: TimeInterval
    ) async throws -> SSHCommandResult {
        let account = "\(device.username)@\(normalizedHost(device.host))"
        let password = try loadPassword(account: account)
        let requestID = UUID().uuidString
        let started = Date()

        print("""
        [Cloudflared][SSH][Request]
          id=\(requestID)
          host=\(normalizedHost(device.host))
          port=\(device.port)
          username=\(device.username)
          command=\(command)
          timeout=\(timeout)
        """)

        let operation = Task {
            try await self.executeInternal(
                device: device,
                password: password,
                command: command,
                requestID: requestID,
                started: started
            )
        }

        do {
            return try await withThrowingTaskGroup(
                of: SSHCommandResult.self
            ) { group in
                group.addTask {
                    try await operation.value
                }

                group.addTask {
                    try await Task.sleep(
                        nanoseconds: UInt64(timeout * 1_000_000_000)
                    )
                    throw SSHCommandExecutorError.timeout(timeout)
                }

                guard let first = try await group.next() else {
                    throw SSHCommandExecutorError.noExitStatus
                }

                group.cancelAll()
                operation.cancel()
                return first
            }
        } catch {
            operation.cancel()
            log.error(
                "[Cloudflared][SSH] id=\(requestID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
            )
            throw error
        }
    }

    private func executeInternal(
        device: Device,
        password: String,
        command: String,
        requestID: String,
        started: Date
    ) async throws -> SSHCommandResult {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        var parentChannel: Channel?

        defer {
            if let parentChannel {
                try? parentChannel.close().wait()
            }
            try? group.syncShutdownGracefully()
        }

        let authDelegate = FixedPasswordAuthDelegate(
            username: device.username,
            password: password
        )

        let hostKeyDelegate = AcceptingHostKeyDelegate { key in
            let fingerprint = Self.sha256Fingerprint(of: key)
            print(
                "[Cloudflared][SSH][HostKey] id=\(requestID) fingerprint=\(fingerprint) trusted=true"
            )
        }

        let sshHandler = makeCommandSSHHandler(
            userAuthDelegate: authDelegate,
            serverAuthDelegate: hostKeyDelegate
        )

        let bootstrap = ClientBootstrap(group: group)
            .channelInitializer { channel in
                channel.pipeline.addHandler(sshHandler)
            }

        do {
            parentChannel = try await bootstrap.connect(
                host: normalizedHost(device.host),
                port: device.port
            ).get()
        } catch {
            throw SSHCommandExecutorError.connectionFailed(
                error.localizedDescription
            )
        }

        guard let parentChannel else {
            throw SSHCommandExecutorError.connectionFailed(
                "Parent channel was not created"
            )
        }

        let handler = try await parentChannel.pipeline.handler(
            type: NIOSSHHandler.self
        ).get()

        let completionPromise = parentChannel.eventLoop.makePromise(
            of: SSHCommandCapture.self
        )
        let childPromise = parentChannel.eventLoop.makePromise(
            of: Channel.self
        )

        handler.createChannel(childPromise) { child, channelType in
            guard channelType == .session else {
                return child.eventLoop.makeFailedFuture(
                    SSHCommandExecutorError.channelCreationFailed
                )
            }

            return child.pipeline.addHandler(
                SSHExecOutputHandler(completionPromise: completionPromise)
            )
        }

        let child = try await childPromise.futureResult.get()

        let request = SSHChannelRequestEvent.ExecRequest(
            command: command,
            wantReply: true
        )

        try await child.triggerUserOutboundEvent(request).get()
        let capture = try await completionPromise.futureResult.get()
        let elapsed = Date().timeIntervalSince(started)

        let stdoutString = String(
            decoding: capture.stdout,
            as: UTF8.self
        )
        let stderrString = String(
            decoding: capture.stderr,
            as: UTF8.self
        )

        print("""
        [Cloudflared][SSH][Response]
          id=\(requestID)
          exitStatus=\(capture.exitStatus)
          elapsed=\(String(format: "%.3f", elapsed))s
          stdoutBytes=\(capture.stdout.count)
          stderrBytes=\(capture.stderr.count)
          stdoutHead=\(String(stdoutString.prefix(1_400)))
          stderrHead=\(String(stderrString.prefix(1_400)))
        """)

        return SSHCommandResult(
            stdout: capture.stdout,
            stderr: capture.stderr,
            exitStatus: capture.exitStatus,
            elapsed: elapsed
        )
    }

    private func loadPassword(account: String) throws -> String {
        guard let password = try KeychainService.password(account: account),
              !password.isEmpty else {
            throw SSHCommandExecutorError.missingPassword(account)
        }
        return password
    }

    private func normalizedHost(_ value: String) -> String {
        if let url = URL(string: value), let host = url.host {
            return host
        }

        return value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func sha256Fingerprint(
        of key: NIOSSHPublicKey
    ) -> String {
        let representation = String(reflecting: key)

        guard let data = representation.data(using: .utf8) else {
            preconditionFailure(
                "Unable to encode NIOSSHPublicKey representation as UTF-8"
            )
        }

        let digest = SHA256.hash(data: data)
        let fingerprint = Data(digest).base64EncodedString()

        print(
            "[SSHHostKeyPinning][Fingerprint] " +
            "inputBytes=\(data.count) " +
            "sha256=\(fingerprint)"
        )

        return fingerprint
    }
}

private struct SSHCommandCapture {
    let stdout: Data
    let stderr: Data
    let exitStatus: Int
}

private final class SSHExecOutputHandler: ChannelInboundHandler {
    typealias InboundIn = SSHChannelData

    private let completionPromise: EventLoopPromise<SSHCommandCapture>
    private var stdout = Data()
    private var stderr = Data()
    private var exitStatus: Int?
    private var completed = false

    init(completionPromise: EventLoopPromise<SSHCommandCapture>) {
        self.completionPromise = completionPromise
    }

    func channelRead(
        context: ChannelHandlerContext,
        data: NIOAny
    ) {
        let channelData = unwrapInboundIn(data)

        switch channelData.data {
        case .byteBuffer(var buffer):
            guard let bytes = buffer.readBytes(
                length: buffer.readableBytes
            ) else {
                return
            }

            switch channelData.type {
            case .channel:
                stdout.append(contentsOf: bytes)
            case .stdErr:
                stderr.append(contentsOf: bytes)
            default:
                stdout.append(contentsOf: bytes)
            }
        case .fileRegion:
            break
        }
    }

    func userInboundEventTriggered(
        context: ChannelHandlerContext,
        event: Any
    ) {
        if let status = event as? SSHChannelRequestEvent.ExitStatus {
            exitStatus = Int(status.exitStatus)
        }

        context.fireUserInboundEventTriggered(event)
    }

    func channelInactive(context: ChannelHandlerContext) {
        finish()
        context.fireChannelInactive()
    }

    func errorCaught(
        context: ChannelHandlerContext,
        error: Error
    ) {
        guard !completed else {
            context.close(promise: nil)
            return
        }

        completed = true
        completionPromise.fail(error)
        context.close(promise: nil)
    }

    private func finish() {
        guard !completed else { return }
        completed = true

        completionPromise.succeed(
            SSHCommandCapture(
                stdout: stdout,
                stderr: stderr,
                exitStatus: exitStatus ?? -1
            )
        )
    }
}

private final class FixedPasswordAuthDelegate:
    NIOSSHClientUserAuthenticationDelegate {

    private let username: String
    private let password: String
    private var offered = false

    init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        guard !offered else {
            nextChallengePromise.succeed(nil)
            return
        }

        offered = true

        guard availableMethods.contains(.password) else {
            nextChallengePromise.fail(
                SSHCommandExecutorError.unsupportedAuthentication
            )
            return
        }

        nextChallengePromise.succeed(
            NIOSSHUserAuthenticationOffer(
                username: username,
                serviceName: "ssh-connection",
                offer: .password(.init(password: password))
            )
        )
    }
}

private struct AcceptingHostKeyDelegate:
    NIOSSHClientServerAuthenticationDelegate {

    let onKey: (NIOSSHPublicKey) -> Void

    func validateHostKey(
        hostKey: NIOSSHPublicKey,
        validationCompletePromise: EventLoopPromise<Void>
    ) {
        onKey(hostKey)
        validationCompletePromise.succeed(())
    }
}

#if NIOSSH_HANDLER_INIT_THREE
private func makeCommandSSHHandler(
    userAuthDelegate: NIOSSHClientUserAuthenticationDelegate,
    serverAuthDelegate: NIOSSHClientServerAuthenticationDelegate
) -> NIOSSHHandler {
    NIOSSHHandler(
        role: .client(
            .init(
                userAuthDelegate: userAuthDelegate,
                serverAuthDelegate: serverAuthDelegate
            )
        ),
        allocator: .init(),
        inboundChildChannelInitializer: nil
    )
}
#else
private func makeCommandSSHHandler(
    userAuthDelegate: NIOSSHClientUserAuthenticationDelegate,
    serverAuthDelegate: NIOSSHClientServerAuthenticationDelegate
) -> NIOSSHHandler {
    NIOSSHHandler(
        role: .client(
            .init(
                userAuthDelegate: userAuthDelegate,
                serverAuthDelegate: serverAuthDelegate
            )
        )
    )
}
#endif
