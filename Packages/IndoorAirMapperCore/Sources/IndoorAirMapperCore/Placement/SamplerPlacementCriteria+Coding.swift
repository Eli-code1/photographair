import Foundation

extension SamplerPlacementCriteria {
    /// A missing key keeps its `generalPractice` default, so a lab file that only overrides a few criteria, or a
    /// file written before a criterion was added, still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SamplerPlacementCriteria.generalPractice
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try container.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        self.init(
            name: try value(.name, defaults.name),
            version: try value(.version, defaults.version),
            preferredHeightRangeMeters: try value(.preferredHeightRangeMeters, defaults.preferredHeightRangeMeters),
            acceptableHeightRangeMeters: try value(.acceptableHeightRangeMeters, defaults.acceptableHeightRangeMeters),
            minimumDistanceFromSupplyMeters: try value(.minimumDistanceFromSupplyMeters, defaults.minimumDistanceFromSupplyMeters),
            supplyJetHalfAngleDegrees: try value(.supplyJetHalfAngleDegrees, defaults.supplyJetHalfAngleDegrees),
            supplyJetReachMeters: try value(.supplyJetReachMeters, defaults.supplyJetReachMeters),
            minimumDistanceFromReturnMeters: try value(.minimumDistanceFromReturnMeters, defaults.minimumDistanceFromReturnMeters),
            minimumDistanceFromDoorOrWindowMeters: try value(.minimumDistanceFromDoorOrWindowMeters, defaults.minimumDistanceFromDoorOrWindowMeters),
            minimumDistanceFromWallMeters: try value(.minimumDistanceFromWallMeters, defaults.minimumDistanceFromWallMeters),
            minimumSurfaceSideMeters: try value(.minimumSurfaceSideMeters, defaults.minimumSurfaceSideMeters),
            minimumSpacingBetweenSuggestionsMeters: try value(.minimumSpacingBetweenSuggestionsMeters, defaults.minimumSpacingBetweenSuggestionsMeters),
            maximumSuggestions: try value(.maximumSuggestions, defaults.maximumSuggestions),
            minimumDistanceFromExistingSamplerMeters: try value(.minimumDistanceFromExistingSamplerMeters, defaults.minimumDistanceFromExistingSamplerMeters),
            supportingSurfaceCategories: try value(.supportingSurfaceCategories, defaults.supportingSurfaceCategories),
            surfaceGridSpacingMeters: try value(.surfaceGridSpacingMeters, defaults.surfaceGridSpacingMeters),
            surfaceEdgeInsetMeters: try value(.surfaceEdgeInsetMeters, defaults.surfaceEdgeInsetMeters),
            intakeHeightAboveSurfaceMeters: try value(.intakeHeightAboveSurfaceMeters, defaults.intakeHeightAboveSurfaceMeters),
            standHeightMeters: try value(.standHeightMeters, defaults.standHeightMeters),
            standGridSpacingMeters: try value(.standGridSpacingMeters, defaults.standGridSpacingMeters),
            objectFootprintMarginMeters: try value(.objectFootprintMarginMeters, defaults.objectFootprintMarginMeters),
            supplyDistanceFullCreditMeters: try value(.supplyDistanceFullCreditMeters, defaults.supplyDistanceFullCreditMeters),
            returnPathFalloffMeters: try value(.returnPathFalloffMeters, defaults.returnPathFalloffMeters),
            clearanceFullCreditMeters: try value(.clearanceFullCreditMeters, defaults.clearanceFullCreditMeters),
            coverageFullCreditMeters: try value(.coverageFullCreditMeters, defaults.coverageFullCreditMeters),
            scoreWeights: try value(.scoreWeights, defaults.scoreWeights),
            highLevelMinimumScore: try value(.highLevelMinimumScore, defaults.highLevelMinimumScore),
            mediumLevelMinimumScore: try value(.mediumLevelMinimumScore, defaults.mediumLevelMinimumScore)
        )
    }
}
