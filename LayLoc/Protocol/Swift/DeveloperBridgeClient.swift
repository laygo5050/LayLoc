// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public struct BridgeStatusResponse: Codable, Equatable, Sendable {
    public let backend_name: String
    public let device_attached: Bool
    public let system_wide_capable: Bool
    public let reported_source_flag: String
    public let active: Bool
    public let latitude: Double?
    public let longitude: Double?
    public let altitude: Double?
    public let udid: String?
    public let detail: String
}

public struct PairingClaimResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let token: String
    public let host_name: String?
    public let device_attached: Bool
    public let backend_name: String?
    public let detail: String?
}

public enum BridgeClientError: LocalizedError {
    case invalidEndpoint
    case missingBearerToken
    case unauthorized
    case transportError(String)
    case serverError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Invalid Developer Host Bridge URL."
        case .missingBearerToken: return "Companion bridge Bearer token is required."
        case .unauthorized: return "Bridge rejected Bearer token (HTTP 401)."
        case .transportError(let msg): return "Bridge transport failure: \(msg)"
        case .serverError(let code, let msg): return "Bridge returned HTTP \(code): \(msg)"
        }
    }
}

public final class DeveloperBridgeClient: Sendable {
    private let session: URLSession

    public init(timeoutSeconds: TimeInterval = 5.0) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = timeoutSeconds + 2.0
        self.session = URLSession(configuration: cfg)
    }

    public func probeHealth(baseURL: URL) async throws -> Bool {
        let url = baseURL.appendingPathComponent("v1/health")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let (_, resp) = try await session.data(for: req)
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    public func claimPairingToken(baseURL: URL) async throws -> PairingClaimResponse {
        let url = baseURL.appendingPathComponent("v1/pair/claim")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw BridgeClientError.transportError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw BridgeClientError.transportError("Non-HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw BridgeClientError.serverError(http.statusCode, text)
        }
        return try JSONDecoder().decode(PairingClaimResponse.self, from: data)
    }

    public func fetchStatus(baseURL: URL, token: String) async throws -> BridgeStatusResponse {
        try await sendRequest(
            baseURL: baseURL,
            path: "v1/status",
            method: "GET",
            token: token,
            body: nil
        )
    }

    public func setLocation(
        baseURL: URL,
        token: String,
        target: SimulatedTargetLocation
    ) async throws -> BridgeStatusResponse {
        let payload: [String: Double] = [
            "latitude": target.latitude,
            "longitude": target.longitude,
            "altitude": target.altitude,
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        return try await sendRequest(
            baseURL: baseURL,
            path: "v1/location/set",
            method: "POST",
            token: token,
            body: body
        )
    }

    public func clearLocation(baseURL: URL, token: String) async throws -> BridgeStatusResponse {
        try await sendRequest(
            baseURL: baseURL,
            path: "v1/location/clear",
            method: "POST",
            token: token,
            body: nil
        )
    }

    private func sendRequest(
        baseURL: URL,
        path: String,
        method: String,
        token: String,
        body: Data?
    ) async throws -> BridgeStatusResponse {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw BridgeClientError.missingBearerToken }

        let url = baseURL.appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw BridgeClientError.transportError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw BridgeClientError.transportError("Non-HTTP response")
        }
        if http.statusCode == 401 {
            throw BridgeClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw BridgeClientError.serverError(http.statusCode, text)
        }
        return try JSONDecoder().decode(BridgeStatusResponse.self, from: data)
    }
}
