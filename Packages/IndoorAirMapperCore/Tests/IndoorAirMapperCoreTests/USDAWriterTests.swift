import XCTest
import simd
@testable import IndoorAirMapperCore

final class USDAWriterTests: XCTestCase {
    private func translation(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(x, y, z, 1)
        return matrix
    }

    private let green = USDMaterial(name: "Marker", color: SIMD3(0.1, 0.65, 0.35))

    // MARK: The whole text

    func testTinySceneIsWrittenExactly() {
        let scene = USDScene(
            displayName: "Room 214",
            documentation: "A test.",
            layerData: [USDAttribute(name: "creator", value: "Indoor Air Mapper")],
            children: [
                USDNode(name: "Marker_1", displayName: "AE-104", transform: translation(0.5, 1.2, -1), shape: .sphere(radius: 0.025), material: green, attributes: [USDAttribute(name: "samplerID", value: "AE-104")]),
            ]
        )

        let expected = """
        #usda 1.0
        (
            defaultPrim = "Room"
            doc = "A test."
            metersPerUnit = 1
            upAxis = "Y"
            customLayerData = {
                string creator = "Indoor Air Mapper"
            }
        )

        def Xform "Room" (
            kind = "component"
            displayName = "Room 214"
        )
        {
            def Scope "Materials"
            {
                def Material "Marker"
                {
                    token outputs:surface.connect = </Room/Materials/Marker/Shader.outputs:surface>

                    def Shader "Shader"
                    {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor = (0.1, 0.65, 0.35)
                        float inputs:metallic = 0
                        float inputs:opacity = 1
                        float inputs:roughness = 0.9
                        token outputs:surface
                    }
                }
            }

            def Sphere "Marker_1" (
                prepend apiSchemas = ["MaterialBindingAPI"]
                displayName = "AE-104"
            )
            {
                double radius = 0.025
                float3[] extent = [(-0.025, -0.025, -0.025), (0.025, 0.025, 0.025)]
                color3f[] primvars:displayColor = [(0.1, 0.65, 0.35)]
                rel material:binding = </Room/Materials/Marker>
                custom string indoorAirMapper:samplerID = "AE-104"
                matrix4d xformOp:transform = ( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0.5, 1.2, -1, 1) )
                uniform token[] xformOpOrder = ["xformOp:transform"]
            }
        }

        """
        XCTAssertEqual(USDAWriter.text(for: scene), expected)
    }

    func testSameSceneGivesTheSameText() {
        let scene = USDScene(documentation: "x", children: [USDNode(name: "A", shape: .box(size: SIMD3(1, 2, 3), center: .zero), material: green)])
        XCTAssertEqual(USDAWriter.text(for: scene), USDAWriter.text(for: scene))
    }

    // MARK: Poses and shapes

    func testPositionIsInTheLastRowAndTheAxesAreTheRowsBefore() {
        // A quarter turn about Y: local X points along world -Z.
        var pose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        pose.columns.3 = SIMD4(3, 2, 1, 1)
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: [USDNode(name: "A", transform: pose)]))
        XCTAssertTrue(text.contains("matrix4d xformOp:transform = ( (0, 0, -1, 0), (0, 1, 0, 0), (1, 0, 0, 0), (3, 2, 1, 1) )"), text)
    }

    func testRectangleIsFlatInItsXYPlaneAndSeenFromBothSides() {
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: [USDNode(name: "Wall_1", shape: .rectangle(width: 4, height: 3), material: green)]))
        XCTAssertTrue(text.contains("def Mesh \"Wall_1\""))
        XCTAssertTrue(text.contains("uniform bool doubleSided = 1"))
        XCTAssertTrue(text.contains("point3f[] points = [(-2, -1.5, 0), (2, -1.5, 0), (2, 1.5, 0), (-2, 1.5, 0)]"), text)
        XCTAssertTrue(text.contains("float3[] extent = [(-2, -1.5, 0), (2, 1.5, 0)]"))
        XCTAssertTrue(text.contains("int[] faceVertexCounts = [4]"))
    }

    func testBoxHasSixFlatFacesOfItsSizeAroundItsCenter() {
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: [USDNode(name: "Box", shape: .box(size: SIMD3(2, 4, 6), center: SIMD3(0, -2, 0)), material: green)]))
        XCTAssertTrue(text.contains("float3[] extent = [(-1, -4, -3), (1, 0, 3)]"), text)
        XCTAssertTrue(text.contains("int[] faceVertexCounts = [4, 4, 4, 4, 4, 4]"))
        XCTAssertTrue(text.contains("int[] faceVertexIndices = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23]"))
        XCTAssertTrue(text.contains("uniform token subdivisionScheme = \"none\""))
        XCTAssertFalse(text.contains("doubleSided"))
    }

    func testCylinderStandsAlongY() {
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: [USDNode(name: "Rod", shape: .cylinder(radius: 0.005, height: 2), material: green)]))
        XCTAssertTrue(text.contains("uniform token axis = \"Y\""))
        XCTAssertTrue(text.contains("double height = 2"))
        XCTAssertTrue(text.contains("float3[] extent = [(-0.005, -1, -0.005), (0.005, 1, 0.005)]"))
    }

    func testGroupWithoutAShapeIsAPlainNodeWithItsChildrenInside() {
        let group = USDNode(name: "Samplers", children: [USDNode(name: "Sampler_1", shape: .sphere(radius: 1), material: green)])
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: [group]))
        XCTAssertTrue(text.contains("    def Xform \"Samplers\"\n    {"))
        XCTAssertTrue(text.contains("        def Sphere \"Sampler_1\""))
    }

    func testOneMaterialIsWrittenOnceHoweverManyShapesUseIt() {
        let nodes = (1...3).map { USDNode(name: "S_\($0)", shape: .sphere(radius: 1), material: green) }
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: nodes))
        XCTAssertEqual(text.components(separatedBy: "def Material \"Marker\"").count - 1, 1)
        XCTAssertEqual(text.components(separatedBy: "rel material:binding = </Room/Materials/Marker>").count - 1, 3)
    }

    // MARK: Text that could break the file

    func testTextTheUserTypedIsEscaped() {
        XCTAssertEqual(USDAWriter.quoted("AE-104"), "\"AE-104\"")
        XCTAssertEqual(USDAWriter.quoted("the \"left\" one"), "\"the \\\"left\\\" one\"")
        XCTAssertEqual(USDAWriter.quoted("C:\\lab"), "\"C:\\\\lab\"")
        XCTAssertEqual(USDAWriter.quoted("line one\nline two\ttab"), "\"line one\\nline two\\ttab\"")
        XCTAssertEqual(USDAWriter.quoted("bell\u{07}gone"), "\"bellgone\"")
        XCTAssertEqual(USDAWriter.quoted("Café 3 m²"), "\"Café 3 m²\"")
        XCTAssertEqual(USDAWriter.quoted(""), "\"\"")
    }

    func testNamesAreMadePlain() {
        XCTAssertEqual(USDAWriter.identifier("Sampler_1"), "Sampler_1")
        XCTAssertEqual(USDAWriter.identifier("AE-104 \"left\""), "AE_104__left_")
        XCTAssertEqual(USDAWriter.identifier("214"), "_214")
        XCTAssertEqual(USDAWriter.identifier(""), "_")
        XCTAssertEqual(USDAWriter.identifier("Café"), "Caf_")
        XCTAssertEqual(USDAWriter.identifier("a/b</Room>"), "a_b__Room_")
    }

    func testTwoNodesWithTheSameNameBothStayInTheFile() {
        let nodes = [USDNode(name: "Vent", shape: .sphere(radius: 1), material: green), USDNode(name: "Vent", shape: .sphere(radius: 2), material: green), USDNode(name: "Materials")]
        let text = USDAWriter.text(for: USDScene(documentation: "x", children: nodes))
        XCTAssertTrue(text.contains("def Sphere \"Vent\""))
        XCTAssertTrue(text.contains("def Sphere \"Vent_2\""))
        XCTAssertTrue(text.contains("def Xform \"Materials_2\""), "a node must not take the place of the materials")
    }

    func testNumbersAreTheSameOnEveryDeviceAndNeverBreakTheFile() {
        XCTAssertEqual(USDAWriter.number(0), "0")
        XCTAssertEqual(USDAWriter.number(-0.0), "0")
        XCTAssertEqual(USDAWriter.number(-0.0000001), "0")
        XCTAssertEqual(USDAWriter.number(1.5), "1.5")
        XCTAssertEqual(USDAWriter.number(-2.25), "-2.25")
        XCTAssertEqual(USDAWriter.number(0.1105), "0.1105")
        XCTAssertEqual(USDAWriter.number(1234567), "1234567")
        XCTAssertEqual(USDAWriter.number(0.000001), "0.000001")
        XCTAssertEqual(USDAWriter.number(.nan), "0")
        XCTAssertEqual(USDAWriter.number(.infinity), "0")
        for value: Float in [0.1, 1e-5, 123456.78, -3.3333333] {
            let text = USDAWriter.number(value)
            XCTAssertFalse(text.contains("e") || text.contains(","), text)
        }
    }

    // MARK: The independent judge

    func testApplesToolsAcceptTheText() throws {
        let scene = USDScene(
            displayName: "Room \"214\"",
            documentation: "A test with a \"quote\" and a\nline break.",
            layerData: [USDAttribute(name: "creator", value: "Indoor Air Mapper")],
            children: [
                USDNode(name: "Wall_1", transform: translation(0, 1.5, -3), shape: .rectangle(width: 4, height: 3), material: USDMaterial(name: "Wall", color: SIMD3(0.8, 0.8, 0.8), opacity: 0.35)),
                USDNode(name: "Group", children: [
                    USDNode(name: "Box", displayName: "AE-104 \"left\" \\ </Room>", shape: .box(size: SIMD3(0.1, 0.2, 0.3), center: SIMD3(0, -0.1, 0)), material: green, attributes: [USDAttribute(name: "samplerID", value: "line\nbreak \"q\"")]),
                    USDNode(name: "Rod", shape: .cylinder(radius: 0.005, height: 1), material: green),
                    USDNode(name: "Ball", shape: .sphere(radius: 0.03), material: green),
                ]),
            ]
        )
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("USDAWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scene.usda")
        try Data(USDAWriter.text(for: scene).utf8).write(to: file)

        let check = try USDToolRunner.run("usdchecker", [file.path])
        XCTAssertEqual(check.status, 0, check.text)
        XCTAssertTrue(check.text.contains("Success"), check.text)

        let tree = try USDToolRunner.run("usdtree", [file.path])
        XCTAssertEqual(tree.status, 0, tree.text)
        for prim in ["Room [def Xform]", "Wall_1 [def Mesh]", "Box [def Mesh]", "Rod [def Cylinder]", "Ball [def Sphere]", "Wall [def Material]"] {
            XCTAssertTrue(tree.text.contains(prim), "\(prim) is missing from:\n\(tree.text)")
        }
    }
}
