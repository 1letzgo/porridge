import Foundation

/// What a meeting summary looks at and which sections it has. Whatever the template, the summary starts with its
/// summary section and ends with the tasks and tags, because ticking a task and the tag field read those.
struct SummaryTemplate: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// Told to the model in its own words; empty for a plain summary.
    var focus: String
    /// The sections between summary and tasks, nil for key points and decisions (the default meeting summary:
    /// key points, decisions, then the action items with their owners). A custom template keeps what it was given.
    var sections: [String]?

    static let general = SummaryTemplate(id: "general", name: String(localized: "General", comment: "Summary template"), focus: "", sections: nil)

    static let builtIn: [SummaryTemplate] = [
        general,
        SummaryTemplate(
            id: "team", name: String(localized: "Team Meeting"),
            focus: "This is a team meeting. Pay attention to the status of the work, what is blocking it, what was decided and who does what next.",
            sections: ["Status", "Blockers", "Decisions"]
        ),
        SummaryTemplate(
            id: "oneOnOne", name: String(localized: "One-on-One"),
            focus: "This is a one-on-one conversation. Pay attention to how the person is doing, feedback in both directions, goals and what was agreed.",
            sections: ["Feedback", "Goals", "Agreements"]
        ),
        SummaryTemplate(
            id: "customer", name: String(localized: "Customer Call"),
            focus: "This is a call with a customer. Pay attention to what the customer needs, objections and open questions, what was decided, what was promised and the next steps.",
            sections: ["Customer Needs", "Objections and Questions", "Decisions", "Commitments"]
        ),
        SummaryTemplate(
            id: "lecture", name: String(localized: "Lecture", comment: "Summary template"),
            focus: "This is a lecture or talk. Pay attention to the content: concepts, definitions, examples and how they connect, not to who said what.",
            sections: ["Key Concepts", "Examples"]
        ),
        SummaryTemplate(
            id: "interview", name: String(localized: "Interview", comment: "Summary template"),
            focus: "This is an interview. Pay attention to what the person says: key statements, their reasons and memorable quotes in their own words. List a task only if someone explicitly committed to it.",
            sections: ["Key Statements", "Quotes"]
        ),
    ]

    static var custom: [SummaryTemplate] {
        get {
            guard let text = UserDefaults.standard.string(forKey: AppSettings.customTemplatesKey),
                  let list = try? JSONDecoder().decode([SummaryTemplate].self, from: Data(text.utf8)) else { return [] }
            return list
        }
        set {
            let data = (try? JSONEncoder().encode(newValue)) ?? Data()
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: AppSettings.customTemplatesKey)
        }
    }

    static var all: [SummaryTemplate] { builtIn + custom }
}
