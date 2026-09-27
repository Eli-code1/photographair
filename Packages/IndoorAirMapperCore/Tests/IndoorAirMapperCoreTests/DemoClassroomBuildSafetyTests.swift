import XCTest
import simd
@testable import IndoorAirMapperCore

/// Regression coverage for a silent-fallback bug: `DemoClassroom`'s internal `transform(...)` helper
/// used to swallow a `SpatialTransform` validation failure and substitute `.identity` (position
/// (0,0,0)), and `fixedUUID(...)` used to swallow a bad UUID string and substitute a random UUID. Both
/// violate the app-wide rule that a fallback position is never invented (spec: `(0,0,0)` is never
/// written as a fallback). Every literal in `DemoClassroom` today is known-good, so neither path is
/// reachable in practice, but nothing previously stopped a future bad literal from shipping a wrong
/// demo room with no signal that anything had gone wrong.
final class DemoClassroomBuildSafetyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testBuildDoesNotThrowForTheRealFixedLiterals() {
        XCTAssertNoThrow(try DemoClassroom.build(now: now))
    }

    func testFixedUUIDThrowsRatherThanSubstitutingARandomID() {
        XCTAssertThrowsError(try DemoClassroom.fixedUUID("not-a-valid-uuid"))
    }

    func testNoDemoTransformEqualsIdentity() throws {
        let bundle = try DemoClassroom.build(now: now)

        for surface in bundle.geometry.surfaces {
            XCTAssertNotEqual(surface.transform, .identity, "surface \(surface.kind) has an identity transform")
        }
        for object in bundle.geometry.objects {
            XCTAssertNotEqual(object.transform, .identity, "object \(object.category) has an identity transform")
        }
        for sampler in bundle.annotations.samplers {
            XCTAssertNotEqual(sampler.transform, .identity, "sampler \(sampler.samplerID) has an identity transform")
        }
        for hvac in bundle.annotations.hvac {
            XCTAssertNotEqual(hvac.transform, .identity, "HVAC \(hvac.type) has an identity transform")
        }
    }

    func testEveryDemoPositionDiffersFromTheOrigin() throws {
        let bundle = try DemoClassroom.build(now: now)
        let origin = SIMD3<Float>(0, 0, 0)

        // The floor is the one deliberate exception: the brief centers the whole room on the world
        // origin at y = 0, so the floor rectangle's own center is genuinely (0,0,0) by design, not a
        // fallback artifact. `testNoDemoTransformEqualsIdentity` still catches a fallback here, since
        // the floor's real transform carries a 90 degree rotation and is never equal to `.identity`.
        for surface in bundle.geometry.surfaces where surface.kind != .floor {
            XCTAssertNotEqual(surface.transform.position, origin, "surface \(surface.kind) sits at the origin")
        }
        for object in bundle.geometry.objects {
            XCTAssertNotEqual(object.transform.position, origin, "object \(object.category) sits at the origin")
        }
        for sampler in bundle.annotations.samplers {
            XCTAssertNotEqual(sampler.transform.position, origin, "sampler \(sampler.samplerID) sits at the origin")
        }
        for hvac in bundle.annotations.hvac {
            XCTAssertNotEqual(hvac.transform.position, origin, "HVAC \(hvac.type) sits at the origin")
        }
    }

    /// `make(now:)` must stay non-throwing (the contract fixes that signature), so the fallback it
    /// would use if `build(now:)` ever threw is tested directly here: it must have no geometry
    /// surfaces or objects and no annotations, never a bundle full of misplaced (0,0,0) objects.
    func testEmptyFallbackBundleHasNoGeometryOrAnnotations() {
        let bundle = DemoClassroom.emptyFallbackBundle(now: now)

        XCTAssertTrue(bundle.geometry.surfaces.isEmpty)
        XCTAssertTrue(bundle.geometry.objects.isEmpty)
        XCTAssertTrue(bundle.annotations.samplers.isEmpty)
        XCTAssertTrue(bundle.annotations.hvac.isEmpty)
        XCTAssertNil(bundle.room.geometrySource)
    }

    func testMakeStillProducesTheRealRoomForTheKnownGoodLiterals() {
        // Guards against a fix that accidentally makes `make(now:)` always return the empty fallback.
        let bundle = DemoClassroom.make(now: now)
        XCTAssertFalse(bundle.geometry.surfaces.isEmpty)
        XCTAssertEqual(bundle.annotations.samplers.count, 2)
    }
}
