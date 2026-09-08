import Foundation
import Darwin

public enum ParakeetModelFiles {
    public static let modelNames = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc"]
    public static let vocabularyName = "parakeet_v3_vocab.json"

    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MeetingAssist/Models/parakeet-tdt-0.6b-v3", isDirectory: true)
    }
    public static var legacyDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3", isDirectory: true)
    }
    public static var candidates: [URL] { [directory, legacyDirectory] }

    /// A fast completeness check. The installer additionally opens every model with Core ML.
    public static func isPresent(at directory: URL) -> Bool {
        for name in modelNames {
            let file = directory.appendingPathComponent(name).appendingPathComponent("coremldata.bin")
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { return false }
        }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(vocabularyName)),
              let vocabulary = try? JSONDecoder().decode([String: String].self, from: data),
              !vocabulary.isEmpty, vocabulary.keys.allSatisfy({ Int($0) != nil }) else { return false }
        return true
    }

    public static func installed(in candidates: [URL] = ParakeetModelFiles.candidates) -> URL? {
        candidates.first(where: { isPresent(at: $0) })
    }

    /// Publish only a validated staging directory, on the same volume. An existing incomplete
    /// destination is swapped into staging; a working installation is never replaced.
    public static func publish(staged: URL, to destination: URL) throws {
        guard isPresent(at: staged) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Модель скачана не полностью."])
        }
        if isPresent(at: destination) { return }
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) {
            guard renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } else {
            try manager.moveItem(at: staged, to: destination)
        }
    }
}
