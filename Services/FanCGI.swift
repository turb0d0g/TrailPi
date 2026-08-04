//
//  FanCGI.swift
//  SSHSwiftUIDemo
//

//
//  FanCGI.swift
//  SSHSwiftUIDemo
//

//
//  FanCGI.swift
//  SSHSwiftUIDemo
//

import Foundation

enum FanCGIError: LocalizedError, Equatable {
    case invalidBaseURL(String)
    case invalidURL(String)
    case badHTTPStatus(endpoint: String, statusCode: Int, body: String)
    case emptyBody(endpoint: String)
    case decodeFailed(endpoint: String, underlying: String, body: String)
    case transportFailed(endpoint: String, underlying: String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value):
            return "Invalid FanCGI base URL: \(value)"
        case .invalidURL(let value):
            return "Invalid FanCGI endpoint URL: \(value)"
        case .badHTTPStatus(let endpoint, let statusCode, let body):
            return "HTTP \(statusCode) from \(endpoint) | body=\(body)"
        case .emptyBody(let endpoint):
            return "Empty response body from \(endpoint)"
        case .decodeFailed(let endpoint, let underlying, let body):
            return "Decode failed \(endpoint) | err=\(underlying) | body=\(body)"
        case .transportFailed(let endpoint, let underlying):
            return "Transport failed \(endpoint) | err=\(underlying)"
        }
    }
}

struct FanControlResponse: Decodable, Equatable {
    let ok: Bool
    let action: String?
    let mode: NoctuaMode?
    let duty: Int?
    let dutyPercent: Int?
    let manualDuty: Int?
    let timestamp: String?
    let source: String?
    let errors: [String]

    enum CodingKeys: String, CodingKey {
        case ok, action, mode, duty, dutyPercent, manualDuty
        case timestamp, source, errors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeLossyBool(.ok, default: false)
        action = c.decodeLossyStringIfPresent(.action)
        mode = try? c.decodeIfPresent(NoctuaMode.self, forKey: .mode)
        duty = c.decodeLossyIntIfPresent(.duty)
        dutyPercent = c.decodeLossyIntIfPresent(.dutyPercent)
        manualDuty = c.decodeLossyIntIfPresent(.manualDuty)
        timestamp = c.decodeLossyStringIfPresent(.timestamp)
        source = c.decodeLossyStringIfPresent(.source)
        errors = (try? c.decodeIfPresent([String].self, forKey: .errors)) ?? []
    }

    var effectiveDutyPercent: Int? { dutyPercent ?? duty ?? manualDuty }

    var debugSummary: String {
        "ok=\(ok) action=\(action ?? "nil") mode=\(mode?.rawValue ?? "nil") " +
        "duty=\(effectiveDutyPercent.map(String.init) ?? "nil") " +
        "errors=\(errors.isEmpty ? "[]" : errors.joined(separator: " | "))"
    }
}

actor FanCGI {
    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let piSecretProvider: @Sendable () throws -> String?

    private let statusTimeout: TimeInterval = 8.0
    private let controlTimeout: TimeInterval = 5.0

    init(
        baseURL: URL,
        session: URLSession = .shared,
        piSecretProvider: (@Sendable () throws -> String?)? = nil
    ) {
        self.baseURL = baseURL
        self.session = session

        self.piSecretProvider = piSecretProvider ?? {
            try PiSecretStore.load(for: baseURL)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .useDefaultKeys
        self.decoder = decoder

        print(
            "[FanCGI] INIT baseURL=\(baseURL.absoluteString) " +
            "secretSource=Keychain-per-request"
        )
    }

    init(
        baseURLString: String,
        session: URLSession = .shared,
        piSecret: String? = FanCGI.loadStoredPiSecret()
    ) throws {
        guard let url = URL(string: baseURLString) else {
            throw FanCGIError.invalidBaseURL(baseURLString)
        }
        self.init(baseURL: url, session: session)
    }

    func status() async throws -> NoctuaFanStatus {
        let status = try await getJSON(
            endpoint: "fan_status",
            cgiName: "fan_status.cgi",
            queryItems: [],
            timeout: statusTimeout,
            responseType: NoctuaFanStatus.self
        )
        print("[FanCGI] Ã¢ÂÂ status decoded \(status.debugSummary)")
        return status
    }

    func setAuto() async throws -> FanControlResponse {
        let response = try await getJSON(
            endpoint: "fan_control:auto",
            cgiName: "fan_control.cgi",
            queryItems: [URLQueryItem(name: "action", value: "auto")],
            timeout: controlTimeout,
            responseType: FanControlResponse.self
        )
        print("[FanCGI] Ã¢ÂÂ setAuto \(response.debugSummary)")
        return response
    }

    func setManual(duty: Int) async throws -> FanControlResponse {
        let clamped = min(100, max(0, duty))
        let response = try await getJSON(
            endpoint: "fan_control:set",
            cgiName: "fan_control.cgi",
            queryItems: [
                URLQueryItem(name: "action", value: "set"),
                URLQueryItem(name: "duty", value: String(clamped))
            ],
            timeout: controlTimeout,
            responseType: FanControlResponse.self
        )
        print("[FanCGI] Ã¢ÂÂ setManual duty=\(clamped) \(response.debugSummary)")
        return response
    }

    func stopFan() async throws -> FanControlResponse {
        let response = try await getJSON(
            endpoint: "fan_control:stop",
            cgiName: "fan_control.cgi",
            queryItems: [URLQueryItem(name: "action", value: "stop")],
            timeout: controlTimeout,
            responseType: FanControlResponse.self
        )
        print("[FanCGI] Ã¢ÂÂ stopFan \(response.debugSummary)")
        return response
    }

    func probe() async throws -> NoctuaFanStatus {
        print("[FanCGI] probe begin")
        let value = try await status()
        print("[FanCGI] probe complete rpm=\(value.rpm)")
        return value
    }

    private func getJSON<T: Decodable>(
        endpoint: String,
        cgiName: String,
        queryItems: [URLQueryItem],
        timeout: TimeInterval,
        responseType: T.Type
    ) async throws -> T {
        let url = try makeURL(cgiName: cgiName, queryItems: queryItems)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeout
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            if let piSecret = try piSecretProvider(),
               !piSecret.isEmpty {
                request.setValue(
                    piSecret,
                    forHTTPHeaderField: "X-Pi-Secret"
                )

                print(
                    "[FanCGI][Security] Attached X-Pi-Secret " +
                    "length=\(piSecret.count) " +
                    "fingerprint=\(PiSecretStore.fingerprint(piSecret))"
                )
            } else {
                print(
                    "[FanCGI][Security] WARNING no Pi secret stored " +
                    "host=\(baseURL.host ?? "nil")"
                )
            }
        } catch {
            print(
                "[FanCGI][Security] ERROR loading Pi secret " +
                "host=\(baseURL.host ?? "nil") " +
                "error=\(error.localizedDescription)"
            )
            throw error
        }
        let started = ContinuousClock.now
 /*
        print(
            "[HTTP] Ã¢ÂÂ¢ GET \(endpoint) url=\(url.absoluteString) " +
            "timeout=\(String(format: "%.3f", timeout))s " +
            "secretPresent=\(!(piSecretProvider()?.isEmpty ?? true))"
        )
*/
        print("""
        [FanCGI]
        URL = \(request.url?.absoluteString ?? "nil")
        Host = \(request.url?.host ?? "nil")
        Headers = \(request.allHTTPHeaderFields ?? [:])
        """)
        
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
           
        } catch {
            let pretty = Self.describe(error)
            
            print("[HTTP] ! transport \(endpoint) url=\(url.absoluteString) err=\(pretty)")
            throw FanCGIError.transportFailed(endpoint: endpoint, underlying: pretty)
        }

        
        
        let elapsed = started.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000.0 +
            Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        let body = String(data: data, encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"

        guard let http = response as? HTTPURLResponse else {
            throw FanCGIError.transportFailed(
                endpoint: endpoint,
                underlying: "Response was not HTTPURLResponse"
            )
        }

        guard (200...299).contains(http.statusCode) else {
            print(
                "[HTTP] Ã¢ÂÂ  GET \(endpoint) HTTP \(http.statusCode) " +
                "latencyMs=\(String(format: "%.1f", milliseconds)) body=\(body)"
            )
            throw FanCGIError.badHTTPStatus(
                endpoint: endpoint,
                statusCode: http.statusCode,
                body: body
            )
        }

        guard !data.isEmpty else {
            throw FanCGIError.emptyBody(endpoint: endpoint)
        }

        print(
            "[HTTP] Ã¢ÂÂ  GET \(endpoint) ok status=\(http.statusCode) " +
            "bytes=\(data.count) latencyMs=\(String(format: "%.1f", milliseconds))"
        )

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let pretty = Self.describeDecoding(error)
            print("[HTTP] ! decode \(endpoint) err=\(pretty) body=\(body)")
            throw FanCGIError.decodeFailed(
                endpoint: endpoint,
                underlying: pretty,
                body: body
            )
        }
    }

    private func makeURL(
        cgiName: String,
        queryItems: [URLQueryItem]
    ) throws -> URL {
        var url = baseURL

        // Accept either a site root or an already-suffixed /cgi-bin base.
        if url.lastPathComponent.lowercased() != "cgi-bin" {
            url.appendPathComponent("cgi-bin", isDirectory: true)
        }
        url.appendPathComponent(cgiName, isDirectory: false)

        guard var components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ) else {
            throw FanCGIError.invalidURL(url.absoluteString)
        }

        var finalItems = queryItems
        finalItems.append(
            URLQueryItem(
                name: "_ts",
                value: String(Int(Date().timeIntervalSince1970 * 1000))
            )
        )
        components.queryItems = finalItems

        guard let finalURL = components.url else {
            throw FanCGIError.invalidURL(components.string ?? url.absoluteString)
        }
        return finalURL
    }

    private nonisolated static func loadStoredPiSecret() -> String? {
        let defaults = UserDefaults.standard
        let candidateKeys = [
            "X-Pi-Secret",
            "X_PI_SECRET",
            "piSecret",
            "pi_secret"
        ]

        for key in candidateKeys {
            if let value = defaults.string(forKey: key)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return "NSURLErrorDomain code=\(nsError.code) " +
                "description=\(nsError.localizedDescription) " +
                "failingURL=\(nsError.userInfo[NSURLErrorFailingURLErrorKey] ?? "nil") " +
                "failingURLString=\(nsError.userInfo[NSURLErrorFailingURLStringErrorKey] ?? "nil")"
        }
        return String(describing: error)
    }

    private static func describeDecoding(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return String(describing: error)
        }

        switch decodingError {
        case .keyNotFound(let key, let context):
            return "keyNotFound key=\(key.stringValue) path=\(codingPath(context.codingPath)) debug=\(context.debugDescription)"
        case .typeMismatch(let type, let context):
            return "typeMismatch type=\(type) path=\(codingPath(context.codingPath)) debug=\(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "valueNotFound type=\(type) path=\(codingPath(context.codingPath)) debug=\(context.debugDescription)"
        case .dataCorrupted(let context):
            return "dataCorrupted path=\(codingPath(context.codingPath)) debug=\(context.debugDescription)"
        @unknown default:
            return String(describing: decodingError)
        }
    }

    private static func codingPath(_ path: [CodingKey]) -> String {
        path.map(\.stringValue).joined(separator: ".")
    }
}

// MARK: - Legacy Compatibility API
// MARK: - Fan RPM Compatibility API

extension FanCGI {

    struct FanRPMStatus: Decodable, Equatable, Sendable {

        let ok: Bool
        let rpm: Int
        let tachGPIO: Int?
        let pulsesPerRev: Int?
        let pulses: Int?
        let changes: Int?
        let high: Int?
        let low: Int?
        let elapsed: Double?
        let timestamp: String?
        let source: String?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case ok
            case rpm
            case tachGPIO
            case pulsesPerRev
            case pulses
            case changes
            case high
            case low
            case elapsed
            case timestamp
            case source
            case error
        }

        init(
            ok: Bool,
            rpm: Int,
            tachGPIO: Int?,
            pulsesPerRev: Int?,
            pulses: Int?,
            changes: Int?,
            high: Int?,
            low: Int?,
            elapsed: Double?,
            timestamp: String?,
            source: String?,
            error: String?
        ) {
            self.ok = ok
            self.rpm = rpm
            self.tachGPIO = tachGPIO
            self.pulsesPerRev = pulsesPerRev
            self.pulses = pulses
            self.changes = changes
            self.high = high
            self.low = low
            self.elapsed = elapsed
            self.timestamp = timestamp
            self.source = source
            self.error = error
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(
                keyedBy: CodingKeys.self
            )

            ok = container.decodeLossyBool(
                .ok,
                default: false
            )

            rpm = container.decodeLossyInt(
                .rpm,
                default: 0
            )

            tachGPIO = container.decodeLossyIntIfPresent(
                .tachGPIO
            )

            pulsesPerRev = container.decodeLossyIntIfPresent(
                .pulsesPerRev
            )

            pulses = container.decodeLossyIntIfPresent(
                .pulses
            )

            changes = container.decodeLossyIntIfPresent(
                .changes
            )

            high = container.decodeLossyIntIfPresent(
                .high
            )

            low = container.decodeLossyIntIfPresent(
                .low
            )

            elapsed = container.decodeLossyDoubleIfPresent(
                .elapsed
            )

            timestamp = container.decodeLossyStringIfPresent(
                .timestamp
            )

            source = container.decodeLossyStringIfPresent(
                .source
            )

            error = container.decodeLossyStringIfPresent(
                .error
            )
        }

        static func fromFanStatus(
            _ status: NoctuaFanStatus
        ) -> FanRPMStatus {
            let diagnostics = status.diagnostics
            let rpmDiagnostics = diagnostics?.rpmDiagnostics

            return FanRPMStatus(
                ok: status.ok,
                rpm: status.rpm,
                tachGPIO:
                    rpmDiagnostics?.tachGPIO ??
                    diagnostics?.tachGPIO,
                pulsesPerRev: diagnostics?.pulsesPerRev,
                pulses: rpmDiagnostics?.pulses,
                changes: rpmDiagnostics?.changes,
                high: rpmDiagnostics?.high,
                low: rpmDiagnostics?.low,
                elapsed: rpmDiagnostics?.elapsed,
                timestamp: status.timestamp,
                source: status.source,
                error: status.errors.isEmpty
                    ? nil
                    : status.errors.joined(separator: " | ")
            )
        }

        var debugSummary: String {
            let tachGPIOText: String

            if let tachGPIO {
                tachGPIOText = String(tachGPIO)
            } else {
                tachGPIOText = "nil"
            }

            let pulsesPerRevText: String

            if let pulsesPerRev {
                pulsesPerRevText = String(pulsesPerRev)
            } else {
                pulsesPerRevText = "nil"
            }

            let pulsesText: String

            if let pulses {
                pulsesText = String(pulses)
            } else {
                pulsesText = "nil"
            }

            let changesText: String

            if let changes {
                changesText = String(changes)
            } else {
                changesText = "nil"
            }

            let highText: String

            if let high {
                highText = String(high)
            } else {
                highText = "nil"
            }

            let lowText: String

            if let low {
                lowText = String(low)
            } else {
                lowText = "nil"
            }

            let elapsedText: String

            if let elapsed {
                elapsedText = String(
                    format: "%.6f",
                    elapsed
                )
            } else {
                elapsedText = "nil"
            }

            return """
            ok=\(ok) \
            rpm=\(rpm) \
            tachGPIO=\(tachGPIOText) \
            pulsesPerRev=\(pulsesPerRevText) \
            pulses=\(pulsesText) \
            changes=\(changesText) \
            high=\(highText) \
            low=\(lowText) \
            elapsed=\(elapsedText) \
            timestamp=\(timestamp ?? "nil") \
            source=\(source ?? "nil") \
            error=\(error ?? "nil")
            """
        }
    }

    func tachStatus() async throws -> FanRPMStatus {
        let fanStatus = try await status()
        let rpmStatus = FanRPMStatus.fromFanStatus(fanStatus)

        print(
            "[FanCGI] â tachStatus \(rpmStatus.debugSummary)"
        )

        return rpmStatus
    }
}
