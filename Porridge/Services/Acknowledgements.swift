import Foundation

/// The third-party packages and models the app uses, from `Acknowledgements.json` (built by
/// scripts/acknowledgements.py): name, version, license and the full license text.
struct Acknowledgements: Decodable {
    struct Entry: Decodable, Identifiable {
        let name: String
        let version: String
        let license: String
        let url: String
        /// Key into `licenses`: the same text is stored once.
        let text: String

        var id: String { name }
    }

    struct Section: Decodable, Identifiable {
        let title: String
        let entries: [Entry]

        var id: String { title }

        /// The title in the app's language; the file keeps the English one.
        var shownTitle: String {
            switch title {
            case "Libraries": String(localized: "acknowledgements.libraries", defaultValue: "Libraries", comment: "Heading in Acknowledgements: the software packages the app uses")
            case "Models": String(localized: "acknowledgements.models", defaultValue: "Models", comment: "Heading in Acknowledgements: the AI models the app uses")
            default: title
            }
        }
    }

    let licenses: [String: String]
    let sections: [Section]

    static let bundled: Acknowledgements = {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(Acknowledgements.self, from: data)
        else { return Acknowledgements(licenses: [:], sections: []) }
        return list
    }()
}
