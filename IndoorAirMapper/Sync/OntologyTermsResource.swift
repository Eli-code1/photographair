import Foundation
import IndoorAirMapperCore

/// Task b102: the lab's term map as the app ships it (`Resources/OntologyTerms.json`, made by
/// `Tools/ontology-terms.py`). The export puts these bytes in every ZIP, sync sends them once per
/// device per ontology version, and Settings, About names the ontology's version.
enum OntologyTermsResource {
    /// The file's bytes, unchanged. Nil only when the build lacks the file.
    static let data: Data? = Bundle.main.url(forResource: "OntologyTerms", withExtension: "json").flatMap { try? Data(contentsOf: $0) }

    /// The map read once, for the Vocabulary row.
    static let terms: OntologyTerms? = data.flatMap { try? OntologyTerms.decode($0) }
}
