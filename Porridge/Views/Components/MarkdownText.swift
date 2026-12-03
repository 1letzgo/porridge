import SwiftUI

/// Minimal block-level Markdown renderer for summaries (headings, bullets, checkboxes, paragraphs).
struct MarkdownText: View {
    let markdown: String
    /// Called with the line index when a checkbox is tapped; nil shows the checkboxes without a tap.
    var onToggleTask: ((Int) -> Void)?
    /// Whether a task line (its text) was taken over as a to-do: it wears a green mark at its end.
    var isTakenTask: ((String) -> Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private enum Block {
        case heading(String)
        case bullet(String)
        case task(String, done: Bool, line: Int)
        case paragraph(String)
    }

    private var blocks: [Block] {
        markdown.components(separatedBy: "\n").enumerated().compactMap { index, rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            // "## Title" is a heading; "#budget #q3" is a line of tags.
            let marks = line.prefix(while: { $0 == "#" })
            if !marks.isEmpty, marks.count <= 6, line.dropFirst(marks.count).first?.isWhitespace == true {
                return .heading(line.dropFirst(marks.count).trimmingCharacters(in: .whitespaces))
            }
            for (prefix, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true)] where line.hasPrefix(prefix) {
                return .task(String(line.dropFirst(prefix.count)), done: done, line: index)
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                return .bullet(String(line.dropFirst(2)))
            }
            return .paragraph(line)
        }
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .heading(let text):
            Text(inline(text))
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .padding(.top, Space.s)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("•").foregroundStyle(Color.brandSkyText).fontWeight(.semibold)
                Text(inline(text))
            }
        case .task(let text, let done, let line):
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                if let onToggleTask {
                    Button { onToggleTask(line) } label: {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(Color.brandTaskText)
                            // 44 pt to tap without pushing the lines apart.
                            .contentShape(Rectangle().inset(by: -12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(inline(text)))
                    .accessibilityValue(done ? String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet") : String(localized: "Not Done"))
                    .accessibilityAddTraits(.isToggle)
                } else {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .foregroundStyle(Color.brandTaskText)
                        .accessibilityLabel(done ? String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet") : String(localized: "Not Done"))
                }
                Text(inline(text))
                    .strikethrough(done, color: .secondary)
                    .foregroundStyle(done ? .secondary : .primary)
                    .accessibilityHidden(onToggleTask != nil)
                if let isTakenTask, isTakenTask(text) {
                    Spacer(minLength: Space.xs)
                    Image(systemName: "checklist")
                        .font(.subheadline)
                        .foregroundStyle(Color.brandTaskText)
                        .accessibilityLabel("Taken over as a to-do")
                }
            }
        case .paragraph(let text):
            Text(inline(text))
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
