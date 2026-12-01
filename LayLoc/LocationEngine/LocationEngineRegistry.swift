// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

@MainActor
public final class LocationEngineRegistry {
    private var engines: [EngineKind: any LocationSimulationEngine] = [:]

    public init(engines: [any LocationSimulationEngine]) {
        for engine in engines {
            self.engines[engine.kind] = engine
        }
    }

    public func engine(for kind: EngineKind) -> (any LocationSimulationEngine)? {
        engines[kind]
    }

    public var allEngines: [any LocationSimulationEngine] {
        EngineKind.allCases.compactMap { engines[$0] }
    }
}
