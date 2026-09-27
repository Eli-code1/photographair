import Synchronization
import XCTest
@testable import IndoorAirMapperCore

/// A clock tests can move forward, so `updatedAt` changes are observable.
final class TestClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date = PersistenceFixtures.start) {
        current = Mutex(start)
    }

    var now: Date { current.withLock { $0 } }

    func advance(seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }

    var function: @Sendable () -> Date { { [self] in self.now } }
}

enum PersistenceFixtures {
    /// Whole seconds, because JSON dates are stored with whole-second precision.
    static let start = Date(timeIntervalSince1970: 1_790_000_000)

    static let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, trackingQualityAtPlacement: .normal)

    static func sampler(_ samplerID: String, at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: samplerID,
            samplerType: "AerosolSense",
            transform: try SpatialTransform(translation: position).rotatedAboutWorldY(radians: position.x),
            surfaceNormal: CodableVector3(x: 0, y: 1, z: 0),
            intakeHeightMeters: Double(position.y),
            cartridgeID: "CART-\(samplerID)",
            notes: "Near the window, \"left\" side",
            createdAt: start,
            updatedAt: start,
            provenance: provenance
        )
    }

    static func threeSamplers() throws -> [SamplerAnnotation] {
        [
            try sampler("TEST-001", at: SIMD3(0.5, 1.2, -1.0)),
            try sampler("TEST-002", at: SIMD3(2.25, 0.9, -3.5)),
            try sampler("TEST-003", at: SIMD3(-1.75, 1.5, 0.25))
        ]
    }

    static func hvac() throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform(translation: SIMD3(1, 2.7, -2)),
            widthMeters: 0.6,
            heightMeters: 0.6,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: start,
            updatedAt: start,
            provenance: provenance
        )
    }

    static func geometry() throws -> RoomGeometry {
        RoomGeometry(
            source: .fixture,
            surfaces: [RoomSurface(kind: .wall, transform: try SpatialTransform(translation: SIMD3(0, 1.35, -4)), dimensions: CodableVector3(x: 6, y: 2.7, z: 0))],
            capturedAt: start
        )
    }

    static func trainingSample() -> HVACTrainingSample {
        HVACTrainingSample(accepted: true, assignedType: .supply, boundingBox: [0.1, 0.2, 0.3, 0.4], widthMeters: 0.6, heightMeters: 0.6, surfaceContext: "ceiling", capturedAt: start)
    }
}
