import XCTest
@testable import MeetingCore

final class ParakeetModelFilesTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ModelFilesTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    // These are filesystem inventory fixtures, never passed to Core ML or used for inference.
    private func writeInventory(at root: URL, marker: String = "inventory") throws {
        for name in ParakeetModelFiles.modelNames {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(marker.utf8).write(to: folder.appendingPathComponent("coremldata.bin"))
        }
        try Data(#"{"0":"<blank>","1":"test"}"#.utf8).write(to: root.appendingPathComponent(ParakeetModelFiles.vocabularyName))
    }

    func testEmptyDirectoriesMissingFileAndInvalidVocabularyAreNotInstalled() throws {
        let root = try temporaryFolder()
        XCTAssertFalse(ParakeetModelFiles.isPresent(at: root))
        try writeInventory(at: root)
        XCTAssertTrue(ParakeetModelFiles.isPresent(at: root))
        let vocabulary = root.appendingPathComponent(ParakeetModelFiles.vocabularyName)
        for invalid in ["{}", "[]", #"{"word":"text"}"#, "unfinished"] {
            try Data(invalid.utf8).write(to: vocabulary)
            XCTAssertFalse(ParakeetModelFiles.isPresent(at: root))
        }
        try writeInventory(at: root)
        let encoder = root.appendingPathComponent("Encoder.mlmodelc/coremldata.bin")
        try Data().write(to: encoder)
        XCTAssertFalse(ParakeetModelFiles.isPresent(at: root))
        try FileManager.default.removeItem(at: encoder)
        XCTAssertFalse(ParakeetModelFiles.isPresent(at: root))
    }

    func testDiscoveryUsesExistingSharedModelUntilOwnInstallIsComplete() throws {
        let root = try temporaryFolder(), own = root.appendingPathComponent("own"), shared = root.appendingPathComponent("shared")
        try writeInventory(at: shared)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        XCTAssertEqual(ParakeetModelFiles.installed(in: [own, shared]), shared)
        try writeInventory(at: own)
        XCTAssertEqual(ParakeetModelFiles.installed(in: [own, shared]), own)
    }

    func testIncompleteStagingCannotReplaceAnyDestination() throws {
        let root = try temporaryFolder(), staged = root.appendingPathComponent("staged"), destination = root.appendingPathComponent("installed")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ParakeetModelFiles.publish(staged: staged, to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        try writeInventory(at: destination, marker: "existing")
        XCTAssertThrowsError(try ParakeetModelFiles.publish(staged: staged, to: destination))
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Encoder.mlmodelc/coremldata.bin"), encoding: .utf8), "existing")
    }

    func testPublishCreatesInstallationAndPreservesAnExistingCompleteOne() throws {
        let root = try temporaryFolder(), staged = root.appendingPathComponent("staged"), destination = root.appendingPathComponent("models/installed")
        try writeInventory(at: staged, marker: "first")
        try ParakeetModelFiles.publish(staged: staged, to: destination)
        XCTAssertTrue(ParakeetModelFiles.isPresent(at: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        try writeInventory(at: staged, marker: "second")
        try ParakeetModelFiles.publish(staged: staged, to: destination)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Encoder.mlmodelc/coremldata.bin"), encoding: .utf8), "first")
        XCTAssertTrue(ParakeetModelFiles.isPresent(at: staged))
    }

    func testPublishSwapsIncompleteDestinationWithoutLosingItsFiles() throws {
        let root = try temporaryFolder(), staged = root.appendingPathComponent("staged"), destination = root.appendingPathComponent("installed")
        try writeInventory(at: staged)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("old partial content".utf8).write(to: destination.appendingPathComponent("partial"))
        try ParakeetModelFiles.publish(staged: staged, to: destination)
        XCTAssertTrue(ParakeetModelFiles.isPresent(at: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("partial").path))
        XCTAssertEqual(try String(contentsOf: staged.appendingPathComponent("partial"), encoding: .utf8), "old partial content")
    }
}
