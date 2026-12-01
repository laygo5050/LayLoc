// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum PrivacyGuard {
    public static func isAuthorizedBridgeURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "ws" || scheme == "wss",
              let host = url.host?.lowercased() else {
            return false
        }
        if scheme == "http" || scheme == "ws" {
            return host == "127.0.0.1"
                || host == "localhost"
                || host == "::1"
                || host.hasSuffix(".local")
                || isPrivateLANIPv4(host)
        }
        return true
    }

    private static func isPrivateLANIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }

    public static func redactSensitiveText(_ input: String) -> String {
        var output = input
        let pemPattern = "-----BEGIN [A-Z0-9 ]+-----[\\s\\S]*?-----END [A-Z0-9 ]+-----"
        if let regex = try? NSRegularExpression(pattern: pemPattern, options: []) {
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: "[REDACTED_PEM_BLOCK]")
        }
        let bearerPattern = "(Bearer\\s+)[A-Za-z0-9._\\-]+"
        if let regex = try? NSRegularExpression(pattern: bearerPattern, options: [.caseInsensitive]) {
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: "$1[REDACTED_TOKEN]")
        }
        return output
    }
}
