//
//  WittyPiTemperatureViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  WittyPiTemperatureCard.swift
//  SSHSwiftUIDemo
//
//  Dedicated authenticated Witty Pi 4 temperature client and card.
//  This does not depend on monitoring_v12.py.
//

import Foundation
import OSLog
import SwiftUI

// MARK: - View model

@MainActor
final class WittyPiTemperatureViewModel: ObservableObject {

    @Published private(set) var temperatureCelsius: Double?
    @Published private(set) var temperatureFahrenheit: Double?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false

    private let endpointURL: URL
    private let keychainAccounts: [String]
    private let session: URLSession
    private let pollInterval: TimeInterval

    private var pollingTask: Task<Void, Never>?

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SSHSwiftUIDemo",
        category: "WittyPiTemperature"
    )

    init(
        endpointURL: URL,
        keychainAccounts: [String],
        pollInterval: TimeInterval = 15,
        session: URLSession = .shared
    ) {
        self.endpointURL = endpointURL
        self.keychainAccounts = keychainAccounts
        self.pollInterval = pollInterval
        self.session = session

        Self.logger.notice(
            "Initialized endpoint=\(endpointURL.absoluteString, privacy: .public) pollInterval=\(pollInterval, format: .fixed(precision: 1), privacy: .public)s keychainCandidates=\(keychainAccounts.count, privacy: .public)"
        )
    }

    deinit {
        pollingTask?.cancel()
    }

    func startPolling() async {
        stopPolling()
        await refreshOnce()

        pollingTask = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(self.pollInterval))
                    try Task.checkCancellation()
                    await self.refreshOnce()
                } catch is CancellationError {
                    break
                } catch {
                    Self.logger.error(
                        "Polling sleep failed error=\(error.localizedDescription, privacy: .public)"
                    )
                }
            }

            Self.logger.notice("Polling stopped")
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshOnce() async {
        guard !isLoading else {
            Self.logger.debug("Request skipped because one is already active")
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let secret = try loadPiSecret()

            var request = URLRequest(url: endpointURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(secret, forHTTPHeaderField: "X-Pi-Secret")

            Self.logger.notice(
                "Request started url=\(self.endpointURL.absoluteString, privacy: .public)"
            )

            let started = ContinuousClock.now
            let (data, response) = try await session.data(for: request)
            let elapsed = started.duration(to: .now)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw WittyPiTemperatureError.invalidResponse
            }

            Self.logger.notice(
                "Response status=\(httpResponse.statusCode, privacy: .public) bytes=\(data.count, privacy: .public) duration=\(String(describing: elapsed), privacy: .public)"
            )

            guard (200..<300).contains(httpResponse.statusCode) else {
                let body = String(decoding: data.prefix(2_048), as: UTF8.self)
                throw WittyPiTemperatureError.httpStatus(
                    code: httpResponse.statusCode,
                    body: body
                )
            }

            guard !data.isEmpty else {
                throw WittyPiTemperatureError.emptyResponse
            }

            let payload = try JSONDecoder().decode(
                WittyPiTemperatureResponse.self,
                from: data
            )

            guard payload.ok else {
                throw WittyPiTemperatureError.endpointFailure(
                    payload.error ?? payload.message ?? "Witty Pi endpoint returned failure."
                )
            }

            guard let celsius = payload.resolvedCelsius else {
                throw WittyPiTemperatureError.missingTemperature
            }

            let fahrenheit = payload.resolvedFahrenheit
                ?? ((celsius * 9.0 / 5.0) + 32.0)

            temperatureCelsius = celsius
            temperatureFahrenheit = fahrenheit
            lastUpdated = payload.timestamp ?? Date()
            errorMessage = nil

            Self.logger.notice(
                "Decoded temperatureC=\(celsius, format: .fixed(precision: 3), privacy: .public) temperatureF=\(fahrenheit, format: .fixed(precision: 3), privacy: .public)"
            )
        } catch is CancellationError {
            Self.logger.debug("Request cancelled")
        } catch {
            errorMessage = error.localizedDescription
            Self.logger.error(
                "Request failed error=\(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func loadPiSecret() throws -> String {
        for account in keychainAccounts {
            do {
                guard let value = try KeychainService.password(account: account)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else {
                    Self.logger.debug(
                        "Pi-secret keychain miss account=\(account, privacy: .public)"
                    )
                    continue
                }

                Self.logger.notice(
                    "Pi-secret keychain hit account=\(account, privacy: .public)"
                )
                return value
            } catch {
                Self.logger.error(
                    "Pi-secret keychain read failed account=\(account, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }

        throw WittyPiTemperatureError.missingPiSecret(
            attemptedAccounts: keychainAccounts
        )
    }
}

// MARK: - Endpoint response

private struct WittyPiTemperatureResponse: Decodable {
    struct Temperature: Decodable {
        let celsius: Double?
        let fahrenheit: Double?
    }

    let ok: Bool
    let temperatureCelsius: Double?
    let temperatureFahrenheit: Double?
    let temperature: Temperature?
    let timestamp: Date?
    let message: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case temperatureCelsius = "temperature_c"
        case temperatureFahrenheit = "temperature_f"
        case temperature
        case timestamp
        case message
        case error
    }

    var resolvedCelsius: Double? {
        temperatureCelsius ?? temperature?.celsius
    }

    var resolvedFahrenheit: Double? {
        temperatureFahrenheit ?? temperature?.fahrenheit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        temperatureCelsius = try container.decodeIfPresent(
            Double.self,
            forKey: .temperatureCelsius
        )
        temperatureFahrenheit = try container.decodeIfPresent(
            Double.self,
            forKey: .temperatureFahrenheit
        )
        temperature = try container.decodeIfPresent(
            Temperature.self,
            forKey: .temperature
        )
        message = try container.decodeIfPresent(String.self, forKey: .message)
        error = try container.decodeIfPresent(String.self, forKey: .error)

        if let rawTimestamp = try container.decodeIfPresent(
            String.self,
            forKey: .timestamp
        ) {
            timestamp = Self.parseDate(rawTimestamp)
        } else if let seconds = try container.decodeIfPresent(
            Double.self,
            forKey: .timestamp
        ) {
            timestamp = Date(
                timeIntervalSince1970: seconds > 10_000_000_000
                    ? seconds / 1_000
                    : seconds
            )
        } else {
            timestamp = nil
        }
    }

    private static func parseDate(_ rawValue: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]

        if let date = fractional.date(from: rawValue) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: rawValue)
    }
}

// MARK: - Card

//
//  WittyPiTemperatureCard.swift
//  SSHSwiftUIDemo
//
//  Displays the supplied temperature with Fahrenheit as the primary value.
//  iOS 16+
//

import SwiftUI

struct WittyPiTemperatureCard: View {
    let temperatureCelsius: Double?
    let temperatureFahrenheit: Double?
    let lastUpdated: Date?
    let isLoading: Bool
    let errorMessage: String?

    private var displayColor: Color {
        guard let temperatureCelsius else {
            return .secondary
        }

        switch temperatureCelsius {
        case ..<0:
            return .blue

        case 0..<35:
            return .green

        case 35..<45:
            return .orange

        case 45..<55:
            return .red

        default:
            return .purple
        }
    }

    private var fahrenheitText: String? {
        guard let temperatureFahrenheit else {
            return nil
        }

        return temperatureFahrenheit.formatted(
            .number.precision(.fractionLength(1))
        )
    }

    private var celsiusText: String? {
        guard let temperatureCelsius else {
            return nil
        }

        return temperatureCelsius.formatted(
            .number.precision(.fractionLength(1))
        )
    }

    private var updatedText: String? {
        guard let lastUpdated else {
            return nil
        }

        return lastUpdated.formatted(
            date: .omitted,
            time: .standard
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            temperatureContent
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "thermometer.medium")
                .font(.headline)
                .foregroundStyle(displayColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("Raspberry Pi CPU Temperature")
                    .font(.headline)

                Text("Processor thermal sensor")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var temperatureContent: some View {
        if let fahrenheitText {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(fahrenheitText)
                    .font(
                        .system(
                            size: 34,
                            weight: .bold,
                            design: .rounded
                        )
                    )
                    .monospacedDigit()
                    .foregroundStyle(displayColor)

                Text("°F")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 12)

                if let celsiusText {
                    Text(celsiusText + " °C")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } else if let errorMessage,
                  !errorMessage.trimmingCharacters(
                    in: .whitespacesAndNewlines
                  ).isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(
                    systemName:
                        "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)

                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(
                        horizontal: false,
                        vertical: true
                    )
            }
        } else {
            Text(
                isLoading
                    ? "Reading sensor…"
                    : "No temperature sample"
            )
            .font(.body)
            .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            Label(
                "CPU core temperature",
                systemImage: "cpu"
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()

            if let updatedText {
                Text(updatedText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(
            cornerRadius: 18,
            style: .continuous
        )
        .fill(Color(uiColor: .secondarySystemBackground))
        .overlay {
            RoundedRectangle(
                cornerRadius: 18,
                style: .continuous
            )
            .stroke(
                displayColor.opacity(0.20),
                lineWidth: 1
            )
        }
    }

    private var accessibilityDescription: String {
        if let temperatureFahrenheit {
            return String(
                format:
                    "Raspberry Pi CPU temperature %.1f degrees Fahrenheit",
                temperatureFahrenheit
            )
        }

        if let errorMessage,
           !errorMessage.isEmpty {
            return "CPU temperature error. " + errorMessage
        }

        return isLoading
            ? "Reading CPU temperature"
            : "No CPU temperature sample"
    }
}

#if DEBUG
#Preview("Loaded") {
    WittyPiTemperatureCard(
        temperatureCelsius: 66.22,
        temperatureFahrenheit: 151.20,
        lastUpdated: Date(),
        isLoading: false,
        errorMessage: nil
    )
    .padding()
}

#Preview("Loading") {
    WittyPiTemperatureCard(
        temperatureCelsius: nil,
        temperatureFahrenheit: nil,
        lastUpdated: nil,
        isLoading: true,
        errorMessage: nil
    )
    .padding()
}

#Preview("Error") {
    WittyPiTemperatureCard(
        temperatureCelsius: nil,
        temperatureFahrenheit: nil,
        lastUpdated: nil,
        isLoading: false,
        errorMessage: "The processor temperature endpoint did not respond."
    )
    .padding()
}
#endif
// MARK: - Errors

private enum WittyPiTemperatureError: LocalizedError {
    case invalidResponse
    case emptyResponse
    case httpStatus(code: Int, body: String)
    case endpointFailure(String)
    case missingTemperature
    case missingPiSecret(attemptedAccounts: [String])

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The Witty Pi endpoint returned an invalid response."

        case .emptyResponse:
            return "The Witty Pi endpoint returned an empty response."

        case let .httpStatus(code, body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "Witty Pi request failed with HTTP \(code)."
                : "Witty Pi request failed with HTTP \(code): \(trimmed)"

        case let .endpointFailure(message):
            return message

        case .missingTemperature:
            return "The Witty Pi response did not contain a temperature."

        case let .missingPiSecret(accounts):
            return "No Pi secret was found in Keychain. Attempted accounts: \(accounts.joined(separator: ", "))"
        }
    }
}
