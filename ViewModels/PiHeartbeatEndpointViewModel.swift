//
//  PiHeartbeatEndpointViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  PiHeartbeatEndpointViewModel.swift
//  SSHSwiftUIDemo
//
//  Polls the dedicated HairPi heartbeat endpoint.
//  This does not read or depend on monitoring_v12.py.
//
//  The hostname supplied by monitoring_v12.py may be lowercase (`susan`),
//  while the heartbeat service may store the identity with different casing
//  (`Susan`). The client dynamically probes casing candidates once, retains
//  the successful identity, and uses only that identity for subsequent polls.
//

import Foundation

@MainActor
final class PiHeartbeatEndpointViewModel: ObservableObject {

    // MARK: - Published State

    @Published private(set) var status: PiHeartbeatEKGView.Status = .disconnected
    @Published private(set) var lastHeartbeat: Date?
    @Published private(set) var errorMessage: String?

    // MARK: - Configuration

    private static let heartbeatBaseURL = URL(
        string: "https://heartbeat.remote.hairpi.org/api/v1/pi-heartbeat"
    )!

    private let keychainAccounts: [String]
    private let pollInterval: TimeInterval

    // MARK: - Dynamic Identity Resolution

    /// Hostname received from the metrics endpoint, such as `susan`.
    private var sourceHostname: String?

    /// Candidate heartbeat identities generated from the metrics hostname.
    ///
    /// For `susan`, this is normally:
    ///
    ///     ["susan", "Susan", "SUSAN"]
    ///
    private var candidateDeviceIdentities: [String] = []

    /// The exact case-sensitive identity that returned a successful response.
    ///
    /// Once resolved, later polls use only this value.
    private var resolvedDeviceIdentity: String?

    // MARK: - Task Ownership

    private var pollingTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    // MARK: - Initialization

    init(
        endpointURL: URL? = nil,
        pollInterval: TimeInterval = 15,
        keychainAccounts: [String]
    ) {
        self.pollInterval = pollInterval
        self.keychainAccounts = keychainAccounts

        if let endpointURL {
            let initialIdentity = endpointURL.lastPathComponent
                .removingPercentEncoding?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                ?? endpointURL.lastPathComponent.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )

            if !initialIdentity.isEmpty {
                sourceHostname = initialIdentity
                candidateDeviceIdentities = Self.makeIdentityCandidates(
                    from: initialIdentity
                )
            }
        }

        print(
            """
            [PiHeartbeat][Init]
            endpoint=\(endpointURL?.absoluteString ?? "unresolved")
            sourceHostname=\(sourceHostname ?? "unresolved")
            candidates=\(candidateDeviceIdentities.joined(separator: ","))
            pollInterval=\(pollInterval)s
            keychainCandidates=\(keychainAccounts.count)
            """
        )
    }

    deinit {
        pollingTask?.cancel()
        refreshTask?.cancel()
    }

    // MARK: - Dynamic Configuration

    /// Configures the heartbeat lookup using the hostname dynamically returned
    /// by the Pi metrics endpoint.
    ///
    /// This method does not assume the heartbeat service is case-insensitive.
    /// It generates casing candidates and resolves the exact server identity
    /// during the next heartbeat request.
    func configure(hostname: String) {
        let normalizedHostname = hostname
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalizedHostname.isEmpty else {
            print(
                "[PiHeartbeat][Configure][ERROR] " +
                "Rejected empty hostname"
            )
            return
        }

        let newCandidates = Self.makeIdentityCandidates(
            from: normalizedHostname
        )

        guard !newCandidates.isEmpty else {
            print(
                "[PiHeartbeat][Configure][ERROR] " +
                "No identity candidates generated " +
                "hostname=\(normalizedHostname)"
            )
            return
        }

        if sourceHostname == normalizedHostname,
           candidateDeviceIdentities == newCandidates {
            print(
                "[PiHeartbeat][Configure] UNCHANGED " +
                "hostname=\(normalizedHostname) " +
                "resolvedIdentity=\(resolvedDeviceIdentity ?? "unresolved")"
            )
            return
        }

        let previousHostname = sourceHostname
        let previousIdentity = resolvedDeviceIdentity

        sourceHostname = normalizedHostname
        candidateDeviceIdentities = newCandidates
        resolvedDeviceIdentity = nil

        lastHeartbeat = nil
        status = .disconnected
        errorMessage = nil

        print(
            """
            [PiHeartbeat][Configure]
            previousHostname=\(previousHostname ?? "nil")
            currentHostname=\(normalizedHostname)
            previousResolvedIdentity=\(previousIdentity ?? "nil")
            candidates=\(newCandidates.joined(separator: ","))
            pollingActive=\(pollingTask != nil)
            """
        )

        // If polling is already sleeping, do not wait for the next interval.
        // Immediately resolve the newly supplied hostname.
        if pollingTask != nil {
            Task { [weak self] in
                await self?.refreshOnce()
            }
        }
    }

    private static func makeIdentityCandidates(
        from hostname: String
    ) -> [String] {
        let trimmed = hostname.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !trimmed.isEmpty else {
            return []
        }

        let capitalizedFirstCharacter: String = {
            guard let first = trimmed.first else {
                return trimmed
            }

            return first.uppercased() + String(trimmed.dropFirst())
        }()

        let candidates = [
            trimmed,
            capitalizedFirstCharacter,
            trimmed.lowercased(),
            trimmed.uppercased()
        ]

        // Preserve order while removing exact duplicates. This must remain
        // case-sensitive because the heartbeat API lookup is case-sensitive.
        var seen = Set<String>()

        return candidates.filter { candidate in
            seen.insert(candidate).inserted
        }
    }

    // MARK: - Polling

    func startPolling() async {
        guard pollingTask == nil else {
            print(
                "[PiHeartbeat][Polling] START_SKIPPED " +
                "reason=already-running"
            )
            return
        }

        print(
            """
            [PiHeartbeat][Polling] START
            sourceHostname=\(sourceHostname ?? "unresolved")
            resolvedIdentity=\(resolvedDeviceIdentity ?? "unresolved")
            candidates=\(candidateDeviceIdentities.joined(separator: ","))
            interval=\(pollInterval)s
            """
        )

        let interval = pollInterval

        pollingTask = Task { [weak self] in
            guard let self else {
                return
            }

            while !Task.isCancelled {
                if self.hasConfiguredIdentity {
                    await self.refreshOnce()
                } else {
                    print(
                        "[PiHeartbeat][Polling] WAIT " +
                        "reason=hostname-unresolved"
                    )
                }

                do {
                    try await Task.sleep(
                        for: .seconds(interval)
                    )
                } catch is CancellationError {
                    break
                } catch {
                    print(
                        "[PiHeartbeat][Polling][ERROR] " +
                        "sleepError=\(error.localizedDescription)"
                    )
                    break
                }
            }

            print("[PiHeartbeat][Polling] LOOP_EXIT")
        }

        await pollingTask?.value
    }

    func stopPolling() {
        let hadPollingTask = pollingTask != nil
        let hadRefreshTask = refreshTask != nil

        pollingTask?.cancel()
        pollingTask = nil

        refreshTask?.cancel()
        refreshTask = nil

        print(
            "[PiHeartbeat][Polling] STOP " +
            "hadPollingTask=\(hadPollingTask) " +
            "hadRefreshTask=\(hadRefreshTask)"
        )
    }

    private var hasConfiguredIdentity: Bool {
        resolvedDeviceIdentity != nil ||
        !candidateDeviceIdentities.isEmpty
    }

    // MARK: - Refresh

    func refreshOnce() async {
        guard hasConfiguredIdentity else {
            print(
                "[PiHeartbeat][Request] SKIPPED " +
                "reason=hostname-unresolved"
            )
            return
        }

        refreshTask?.cancel()

        let identities: [String]

        if let resolvedDeviceIdentity {
            identities = [resolvedDeviceIdentity]
        } else {
            identities = candidateDeviceIdentities
        }

        refreshTask = Task { [weak self] in
            guard let self else {
                return
            }

            do {
                let secret = try self.loadPiSecret()

                print(
                    "[PiHeartbeat][Resolution] BEGIN " +
                    "sourceHostname=\(self.sourceHostname ?? "nil") " +
                    "resolvedIdentity=\(self.resolvedDeviceIdentity ?? "nil") " +
                    "attempts=\(identities.joined(separator: ","))"
                )

                let result = try await self.requestHeartbeat(
                    identities: identities,
                    secret: secret
                )

                try Task.checkCancellation()

                if self.resolvedDeviceIdentity != result.identity {
                    print(
                        "[PiHeartbeat][Identity] RESOLVED " +
                        "previous=\(self.resolvedDeviceIdentity ?? "nil") " +
                        "current=\(result.identity)"
                    )

                    self.resolvedDeviceIdentity = result.identity
                }

                self.apply(
                    result.payload,
                    identity: result.identity
                )
            } catch is CancellationError {
                print("[PiHeartbeat][Request] CANCELLED")
            } catch {
                self.errorMessage = error.localizedDescription

                // Preserve a previously known heartbeat and status during a
                // temporary network failure. Only show disconnected when this
                // client has never received a valid heartbeat.
                if self.lastHeartbeat == nil {
                    self.status = .disconnected
                }

                print(
                    """
                    [PiHeartbeat][Request][ERROR]
                    error=\(error.localizedDescription)
                    sourceHostname=\(self.sourceHostname ?? "nil")
                    resolvedIdentity=\(self.resolvedDeviceIdentity ?? "nil")
                    candidates=\(self.candidateDeviceIdentities.joined(separator: ","))
                    retainedLastHeartbeat=\(self.lastHeartbeat?.description ?? "nil")
                    retainedStatus=\(String(describing: self.status))
                    """
                )
            }
        }

        await refreshTask?.value
    }

    // MARK: - Identity Probing

    private func requestHeartbeat(
        identities: [String],
        secret: String
    ) async throws -> HeartbeatAttemptResult {
        guard !identities.isEmpty else {
            throw HeartbeatError.missingDeviceIdentity
        }

        var attemptedIdentities: [String] = []

        for identity in identities {
            try Task.checkCancellation()

            attemptedIdentities.append(identity)

            do {
                let payload = try await requestHeartbeat(
                    identity: identity,
                    secret: secret
                )

                return HeartbeatAttemptResult(
                    identity: identity,
                    payload: payload
                )
            } catch let error as HeartbeatError {
                switch error {
                case .heartbeatNotFound:
                    print(
                        "[PiHeartbeat][Identity] NOT_FOUND " +
                        "identity=\(identity) " +
                        "remaining=\(max(identities.count - attemptedIdentities.count, 0))"
                    )

                    continue

                case .invalidResponse,
                     .emptyResponse,
                     .httpStatus,
                     .endpointFailure,
                     .missingHeartbeatTimestamp,
                     .missingPiSecret,
                     .missingDeviceIdentity,
                     .allIdentityCandidatesNotFound:
                    throw error
                }
            }
        }

        throw HeartbeatError.allIdentityCandidatesNotFound(
            hostname: sourceHostname ?? "unknown",
            attemptedIdentities: attemptedIdentities
        )
    }

    // MARK: - Network Request

    private func requestHeartbeat(
        identity: String,
        secret: String
    ) async throws -> HeartbeatResponse {
        let endpointURL = Self.heartbeatBaseURL
            .appendingPathComponent(
                identity,
                isDirectory: false
            )

        guard var components = URLComponents(
            url: endpointURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw HeartbeatError.endpointFailure(
                "Could not construct heartbeat URL for \(identity)."
            )
        }

        components.queryItems = [
            URLQueryItem(
                name: "nonce",
                value: String(
                    Int(Date().timeIntervalSince1970)
                )
            )
        ]

        guard let requestURL = components.url else {
            throw HeartbeatError.endpointFailure(
                "Could not construct heartbeat request URL for \(identity)."
            )
        }

        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        request.setValue(
            "no-cache",
            forHTTPHeaderField: "Cache-Control"
        )

        request.setValue(
            secret,
            forHTTPHeaderField: "X-Pi-Secret"
        )

        print(
            "[PiHeartbeat][Request] START " +
            "identity=\(identity) " +
            "url=\(requestURL.absoluteString) " +
            "secretPresent=true"
        )

        let clock = ContinuousClock()
        let startedAt = clock.now

        let (data, response) = try await URLSession.shared.data(
            for: request
        )

        let duration = startedAt.duration(to: clock.now)

        try Task.checkCancellation()

        guard let httpResponse = response as? HTTPURLResponse else {
            throw HeartbeatError.invalidResponse
        }

        let responseBody = String(
            decoding: data.prefix(4_096),
            as: UTF8.self
        )

        print(
            "[PiHeartbeat][Request] RESPONSE " +
            "identity=\(identity) " +
            "status=\(httpResponse.statusCode) " +
            "bytes=\(data.count) " +
            "duration=\(duration)"
        )

        guard !data.isEmpty else {
            throw HeartbeatError.emptyResponse
        }

        if httpResponse.statusCode == 404 {
            print(
                "[PiHeartbeat][Request] HEARTBEAT_NOT_FOUND " +
                "identity=\(identity) " +
                "body=\(responseBody)"
            )

            throw HeartbeatError.heartbeatNotFound(
                identity: identity,
                body: responseBody
            )
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            print(
                "[PiHeartbeat][Request] HTTP_FAILURE " +
                "identity=\(identity) " +
                "status=\(httpResponse.statusCode) " +
                "body=\(responseBody)"
            )

            throw HeartbeatError.httpStatus(
                code: httpResponse.statusCode,
                body: responseBody
            )
        }

        let payload: HeartbeatResponse

        do {
            payload = try JSONDecoder.heartbeatDecoder.decode(
                HeartbeatResponse.self,
                from: data
            )
        } catch {
            print(
                "[PiHeartbeat][Decode][ERROR] " +
                "identity=\(identity) " +
                "error=\(error.localizedDescription) " +
                "body=\(responseBody)"
            )

            throw error
        }

        guard payload.ok else {
            throw HeartbeatError.endpointFailure(
                payload.error ??
                "Heartbeat endpoint returned ok=false."
            )
        }

        return payload
    }

    // MARK: - Response Application

    private func apply(
        _ payload: HeartbeatResponse,
        identity: String
    ) {
        switch payload.status.lowercased() {
        case "live":
            status = .live

        case "stale", "delayed":
            status = .stale

        default:
            status = .disconnected
        }

        lastHeartbeat =
            payload.sample?.resolvedHeartbeatDate
            ?? Date().addingTimeInterval(-payload.ageSeconds)

        errorMessage = nil

        print(
            """
            [PiHeartbeat][Request] SUCCESS
            requestedIdentity=\(identity)
            responseDevice=\(payload.sample?.device ?? "unknown")
            status=\(payload.status)
            ageSeconds=\(payload.ageSeconds)
            lastHeartbeat=\(lastHeartbeat?.description ?? "nil")
            """
        )
    }

    // MARK: - Authentication

    private func loadPiSecret() throws -> String {
        for account in keychainAccounts {
            do {
                guard let secret =
                        try KeychainService.password(account: account)?
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines
                            ),
                      !secret.isEmpty else {
                    print(
                        "[PiHeartbeat][Auth] KEYCHAIN_MISS " +
                        "account=\(account)"
                    )
                    continue
                }

                print(
                    "[PiHeartbeat][Auth] KEYCHAIN_HIT " +
                    "account=\(account)"
                )

                return secret
            } catch {
                print(
                    "[PiHeartbeat][Auth][ERROR] " +
                    "account=\(account) " +
                    "error=\(error.localizedDescription)"
                )
            }
        }

        throw HeartbeatError.missingPiSecret(
            attemptedAccounts: keychainAccounts
        )
    }
}

// MARK: - Attempt Result

private struct HeartbeatAttemptResult {
    let identity: String
    let payload: HeartbeatResponse
}

// MARK: - Dedicated Heartbeat Response

private struct HeartbeatResponse: Decodable {
    let ok: Bool
    let status: String
    let ageSeconds: TimeInterval
    let liveAfterSeconds: TimeInterval?
    let disconnectedAfterSeconds: TimeInterval?
    let sample: HeartbeatSample?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case ok
        case status
        case ageSeconds = "age_seconds"
        case liveAfterSeconds = "live_after_seconds"
        case disconnectedAfterSeconds = "disconnected_after_seconds"
        case sample
        case error
    }
}

// MARK: - Heartbeat Sample

private struct HeartbeatSample: Decodable {
    let device: String?

    let sampledAtEpoch: TimeInterval?
    let sampledAt: Date?

    let receivedAtEpoch: TimeInterval?
    let receivedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case device
        case sampledAtEpoch = "sampled_at_epoch"
        case sampledAt = "sampled_at"
        case receivedAtEpoch = "received_at_epoch"
        case receivedAt = "received_at"
    }

    var resolvedHeartbeatDate: Date? {
        if let receivedAtEpoch {
            return Date(timeIntervalSince1970: receivedAtEpoch)
        }

        if let receivedAt {
            return receivedAt
        }

        if let sampledAtEpoch {
            return Date(timeIntervalSince1970: sampledAtEpoch)
        }

        return sampledAt
    }
}

// MARK: - Flexible Date Decoding

private extension JSONDecoder {
    static var heartbeatDecoder: JSONDecoder {
        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()

            if let seconds = try? container.decode(Double.self) {
                return Self.heartbeatDate(
                    fromUnixValue: seconds
                )
            }

            let rawValue = try container.decode(String.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let seconds = Double(rawValue) {
                return Self.heartbeatDate(
                    fromUnixValue: seconds
                )
            }

            for formatter in ISO8601DateFormatter.heartbeatFormatters {
                if let date = formatter.date(from: rawValue) {
                    return date
                }
            }

            // The Pi currently emits sampled_at values such as:
            //
            //     2026-07-28T00:59:55-0500
            //
            // ISO8601DateFormatter behavior for offsets without a colon can
            // vary, so explicitly support that server format.
            for formatter in DateFormatter.heartbeatFormatters {
                if let date = formatter.date(from: rawValue) {
                    return date
                }
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription:
                    "Unsupported heartbeat date: \(rawValue)"
            )
        }

        return decoder
    }

    private static func heartbeatDate(
        fromUnixValue value: TimeInterval
    ) -> Date {
        // Values this large are milliseconds, not seconds.
        if value > 10_000_000_000 {
            return Date(
                timeIntervalSince1970: value / 1_000
            )
        }

        return Date(timeIntervalSince1970: value)
    }
}

private extension ISO8601DateFormatter {
    static let heartbeatFormatters: [ISO8601DateFormatter] = {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [
            .withInternetDateTime
        ]

        return [
            fractional,
            standard
        ]
    }()
}

private extension DateFormatter {
    static let heartbeatFormatters: [DateFormatter] = {
        let locale = Locale(identifier: "en_US_POSIX")
        let timeZone = TimeZone(secondsFromGMT: 0)

        let offsetWithoutColon = DateFormatter()
        offsetWithoutColon.locale = locale
        offsetWithoutColon.timeZone = timeZone
        offsetWithoutColon.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"

        let offsetWithoutColonFractional = DateFormatter()
        offsetWithoutColonFractional.locale = locale
        offsetWithoutColonFractional.timeZone = timeZone
        offsetWithoutColonFractional.dateFormat =
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ"

        return [
            offsetWithoutColonFractional,
            offsetWithoutColon
        ]
    }()
}

// MARK: - Errors

private enum HeartbeatError: LocalizedError {
    case invalidResponse
    case emptyResponse

    case heartbeatNotFound(
        identity: String,
        body: String
    )

    case allIdentityCandidatesNotFound(
        hostname: String,
        attemptedIdentities: [String]
    )

    case httpStatus(
        code: Int,
        body: String
    )

    case endpointFailure(String)
    case missingHeartbeatTimestamp
    case missingDeviceIdentity

    case missingPiSecret(
        attemptedAccounts: [String]
    )

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The heartbeat endpoint returned an invalid response."

        case .emptyResponse:
            return "The heartbeat endpoint returned an empty response."

        case let .heartbeatNotFound(identity, body):
            let normalizedBody = body.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

            if normalizedBody.isEmpty {
                return "No heartbeat exists for \(identity)."
            }

            return "No heartbeat exists for \(identity): \(normalizedBody)"

        case let .allIdentityCandidatesNotFound(
            hostname,
            attemptedIdentities
        ):
            return """
            No heartbeat record matched hostname \(hostname). Attempted: \
            \(attemptedIdentities.joined(separator: ", ")).
            """

        case let .httpStatus(code, body):
            let normalizedBody = body.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

            if normalizedBody.isEmpty {
                return "Heartbeat request failed with HTTP \(code)."
            }

            return """
            Heartbeat request failed with HTTP \(code): \
            \(normalizedBody)
            """

        case let .endpointFailure(message):
            return message

        case .missingHeartbeatTimestamp:
            return """
            The heartbeat response did not contain a heartbeat timestamp.
            """

        case .missingDeviceIdentity:
            return """
            The Pi hostname has not been resolved, so the heartbeat endpoint \
            cannot be queried.
            """

        case let .missingPiSecret(accounts):
            return """
            No Pi secret was found in Keychain. Attempted accounts: \
            \(accounts.joined(separator: ", "))
            """
        }
    }
}
