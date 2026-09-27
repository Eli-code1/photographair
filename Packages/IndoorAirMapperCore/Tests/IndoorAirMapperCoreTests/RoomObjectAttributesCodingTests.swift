import XCTest
@testable import IndoorAirMapperCore

/// Object attributes were added after room geometry files already existed, so an old file with no
/// attributes key must still load, and the key is left out when there is nothing to write.
final class RoomObjectAttributesCodingTests: XCTestCase {
    func testOldFileWithoutAttributesStillDecodes() throws {
        let json = """
        {"id":"B3D13A10-0000-4000-8000-000000000099","category":"chair","confidence":"high",
         "dimensions":{"x":0.5,"y":0.9,"z":0.5},
         "transform":{"matrix":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]}}
        """
        let object = try JSONCoding.decoder().decode(RoomObject.self, from: Data(json.utf8))
        XCTAssertNil(object.attributes)
        XCTAssertEqual(object.category, "chair")
    }

    func testAttributesRoundTripAndNilIsOmitted() throws {
        var object = RoomObject(category: "chair", transform: .identity, dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5))
        let plain = String(decoding: try JSONCoding.encoder().encode(object), as: UTF8.self)
        XCTAssertFalse(plain.contains("attributes"))
        object.attributes = ["ChairLegType.star"]
        let decoded = try JSONCoding.decoder().decode(RoomObject.self, from: try JSONCoding.encoder().encode(object))
        XCTAssertEqual(decoded.attributes, ["ChairLegType.star"])
    }
}
