import Foundation

/// Input rules shared by `InMemoryProjectStore` and `ProjectStore`, so both stores accept and
/// refuse exactly the same names and file types.
enum StoreInputValidation {
    /// Returns the name trimmed of surrounding whitespace, or throws when nothing is left.
    static func requiredName(_ name: String, what: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PersistenceError.invalidData(reason: "\(what) name is required.") }
        return trimmed
    }

    /// Accepts "heic" or ".heic". ASCII letters and digits only, so the extension cannot smuggle in a path.
    static func validatedExtension(_ fileExtension: String) throws -> String {
        let trimmed = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII }) else {
            throw PersistenceError.invalidData(reason: "The file type \"\(fileExtension)\" is not supported.")
        }
        return trimmed
    }
}

/// Names of the per-room photo and training files, shared by both stores so a photo path handed
/// out by one store means the same file in the other and in exports.
enum StoreFileNaming {
    static let photosFolder = "photos"
    static let trainingFolder = "training"
    static let candidateThumbnailsFolder = "candidate-thumbnails"
    static let candidateThumbnailExtension = "jpg"
    static let trainingPrefix = "candidate-"
    /// Three digits, growing past 999 without truncation.
    static let photoNumberFormat = "%03ld"
    static let trainingNumberFormat = "%04ld"

    /// "photos/001.heic"
    static func photoPath(number: Int, fileExtension: String) -> String {
        photosFolder + "/" + String(format: photoNumberFormat, number) + "." + fileExtension
    }

    /// "candidate-0001", without an extension.
    static func trainingBaseName(number: Int) -> String {
        trainingPrefix + String(format: trainingNumberFormat, number)
    }
}
