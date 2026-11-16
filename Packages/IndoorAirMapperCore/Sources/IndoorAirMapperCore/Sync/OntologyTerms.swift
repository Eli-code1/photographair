import Foundation

/// Task b102: the lab's term map, `OntologyTerms.json`, which `Tools/ontology-terms.py` makes from the
/// lab's ontology (`dholab/lungfish-ontology`, `lungfish.owl.ttl`). LabKey stays as it is: no list or
/// column changes. The map rides beside the data, in every export ZIP and once per device per version
/// in the lab's file area (`OntologyLabRecord`), and says which term of the ontology each list column,
/// export field and saved word means. A null entry means "no term, on purpose" (upload bookkeeping,
/// an app detail). The app ships the file as a resource and never changes its bytes.
public struct OntologyTerms: Decodable, Equatable, Sendable {
    public static let fileName = "OntologyTerms.json"

    /// One term: its IRI, its rdfs:label, and how it was matched (the ontology's own `labkeyTable`,
    /// `labkeyField`, `labkeyValue`, or the mapping document).
    public struct Term: Codable, Equatable, Sendable {
        public var iri: String
        public var label: String
        public var matchedBy: String
    }

    public struct Info: Decodable, Equatable, Sendable {
        public var iri: String
        public var name: String
        public var version: String
        public var modified: String?
        public var source: String?
        /// The commit of the ontology the map was made from.
        public var commit: String?
    }

    /// One LabKey list: the class its rows are, and the term of each column.
    public struct ListEntry: Decodable, Equatable, Sendable {
        public var termClass: Term?
        public var columns: [String: Term?]

        enum CodingKeys: String, CodingKey {
            case termClass = "class", columns
        }
    }

    /// One file of the export: the class it describes, and the term of each field or column.
    public struct FileEntry: Decodable, Equatable, Sendable {
        public var termClass: Term?
        public var fields: [String: Term?]

        enum CodingKeys: String, CodingKey {
            case termClass = "class", fields
        }
    }

    /// The words the app saves for one choice, each with its term.
    public struct ValueGroup: Decodable, Equatable, Sendable {
        public var property: Term
        public var termClass: Term?
        public var values: [String: Term?]

        enum CodingKeys: String, CodingKey {
            case property, termClass = "class", values
        }
    }

    /// The groups of saved words the map holds, by their key in the file.
    public enum Group: String, CaseIterable, Sendable {
        case ventType, ventShape, openingState, openingKind, ventDetectionMethod, pictureKind
        case co2ReadingSource, airChangeMethod, airChangeQuality, samplerModel, hvacOperatingState
    }

    public var ontology: Info
    public var lists: [String: ListEntry]
    public var files: [String: FileEntry]
    public var values: [String: ValueGroup]

    public static func decode(_ data: Data) throws -> OntologyTerms {
        try JSONDecoder().decode(OntologyTerms.self, from: data)
    }

    /// The ontology's label for a word the app saves, nil when it has no term.
    public func label(_ group: Group, _ word: String) -> String? {
        values[group.rawValue]?.values[word]??.label
    }

    /// The value of the Vocabulary row in Settings, About: "Lungfish Environmental Monitoring 4.18.0".
    public var screenValue: String {
        Self.screenValue(name: ontology.name, version: ontology.version)
    }

    /// The name without the word "ontology" (a screen never says it), then the version.
    public static func screenValue(name: String, version: String) -> String {
        let words = name.split(separator: " ").filter { $0.lowercased() != "ontology" }
        return (words.map(String.init) + [version]).joined(separator: " ")
    }
}
