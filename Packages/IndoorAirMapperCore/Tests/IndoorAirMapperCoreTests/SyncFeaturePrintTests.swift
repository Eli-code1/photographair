import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88 (code audit PIPE-2): every candidate picture is a crop of the camera picture that can show a person beside a
/// grille, and never passes the picture check because it never leaves the iPad. Its feature print (Vision's numbers for
/// the likeness on the iPad) went to the lab inside hvac-candidates.json and hvac-answers.json all the same, while the
/// export leaves it out. Now the upload leaves it out too, and keeps everything else.
final class SyncFeaturePrintTests: XCTestCase {
    private let withPrint = #"{"schemaVersion":2,"thumbnails":[{"candidateID":"A","featurePrint":{"revision":1,"count":2,"values":[0.5,0.25]},"visionLabels":[{"identifier":"grille","confidence":0.9}]}],"candidates":[]}"#
    private let answersWithPrint = #"{"schemaVersion":1,"entries":[{"id":"B","facts":{"featurePrint":{"revision":1,"count":1,"values":[1]},"colorfulness":0.2}}]}"#

    func testTheUploadLeavesTheFeaturePrintOutAndKeepsTheRest() throws {
        let room = try SyncTestFixtures.temporaryDirectory("feature-print")
        try Data(withPrint.utf8).write(to: room.appendingPathComponent("hvac-candidates.json"))
        try Data(answersWithPrint.utf8).write(to: room.appendingPathComponent(HVACAnswerLog.fileName))
        let files = SyncTestFixtures.roomFiles(in: room)
        for name in ["hvac-candidates.json", HVACAnswerLog.fileName] {
            let file = try XCTUnwrap(files.first { $0.relativePath == name }, name)
            let data = try XCTUnwrap(file.uploadData, "\(name) goes with bytes of its own")
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains("featurePrint"), "\(name): \(text)")
            XCTAssertTrue(file.labKeyPath.hasSuffix(SyncManifest.labFileName(for: name, sha256: file.sha256)), "named by what is sent")
            XCTAssertEqual(file.sha256, SyncManifest.sha256(of: data))
        }
        let candidates = try XCTUnwrap(files.first { $0.relativePath == "hvac-candidates.json" }?.uploadData)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: candidates) as? [String: Any])
        let thumbnail = try XCTUnwrap((object["thumbnails"] as? [[String: Any]])?.first)
        XCTAssertEqual(thumbnail["candidateID"] as? String, "A")
        XCTAssertNotNil(thumbnail["visionLabels"], "the labels stay: the owner's call (code audit PIPE-2)")
        let answers = try XCTUnwrap(files.first { $0.relativePath == HVACAnswerLog.fileName }?.uploadData)
        XCTAssertTrue(String(decoding: answers, as: UTF8.self).contains("colorfulness"))
    }

    func testTheSameFileGivesTheSameBytesEveryRun() throws {
        let room = try SyncTestFixtures.temporaryDirectory("feature-print-again")
        try Data(withPrint.utf8).write(to: room.appendingPathComponent("hvac-candidates.json"))
        let first = SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == "hvac-candidates.json" }
        let second = SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == "hvac-candidates.json" }
        XCTAssertEqual(first?.sha256, second?.sha256, "so the record knows it was sent")
    }
}
