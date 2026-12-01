import SwiftData
import SwiftUI

/// Where Search's answer is (owner, 2026-12-01, design A: Chat and Search are one page): the chat on the answer card
/// above the results or in the conversation (Open Chat), All Chats, Follow-up and the source filter. Kept while the app
/// runs, so the bar of the page (its back pill and New Chat) and the page itself see the same. Typing changes nothing
/// here: only "Ask" asks (`SearchAsk.askTarget`).
@MainActor
@Observable
final class ChatNavigation {
    /// The chat on the card or in the conversation; nil: no answer (a new chat starts with the next Ask).
    var openID: UUID?
    /// All Chats shows on Search.
    var showsList = false
    /// The open chat was picked in All Chats: going back returns there.
    var returnsToList = false
    /// Open Chat: the whole conversation shows on Search in place of the results, and the field asks in it.
    var showsConversation = false
    /// Follow-up on the card: the field asks in the open chat (the search text waits).
    var followsUp = false
    /// "N Sources" on the card: the results are exactly the answer's sources.
    var sourcesOnly = false
    /// The search text the card belongs to: what the field held when the question was asked (nil: the empty field,
    /// for a chat opened from Recent, a link or a bowl). Once the search is another, the card waits as one line
    /// (`SearchAsk.cardWaits`) and the results are on top again.
    var cardSearch: String?

    /// The field is the question field (Follow-up, the conversation), not the search's.
    var fieldAsks: Bool { showsConversation || followsUp }

    /// Where the next "Ask" goes.
    var askTarget: SearchAsk.AskTarget {
        SearchAsk.askTarget(openID: openID, showsConversation: showsConversation, followsUp: followsUp)
    }

    /// A chat was asked in (or a new one made with the question): it is on the card (or stays in the conversation).
    func asked(in id: UUID, search: String = "") {
        openID = id
        followsUp = false
        sourcesOnly = false
        showsList = false
        cardSearch = search
    }

    /// The card's line, tapped while another search shows: the card belongs to this search now and opens again.
    func showAnswer(for search: String) {
        cardSearch = search
    }

    /// Open Chat, a recent chat, a chat link, Ask About This Bowl: the conversation on Search (nil: a new chat's start).
    func openConversation(_ id: UUID?) {
        // Open Chat on the card keeps the card's search; another chat belongs to the field as it is (empty).
        if id != openID { cardSearch = nil }
        openID = id
        showsConversation = true
        showsList = false
        returnsToList = false
        followsUp = false
        sourcesOnly = false
    }

    /// The card's close button: no answer any more, the results as they were.
    func closeAnswer() {
        openID = nil
        followsUp = false
        sourcesOnly = false
    }

    func toggleSources() { sourcesOnly.toggle() }

    /// Follow-up on the card, and leaving it (the field's clear button) for the search again.
    func followUp(_ on: Bool) { followsUp = on && openID != nil }

    /// Opening the chat from a bowl: the last chat about it is taken up again, otherwise a new one starts.
    func open(from project: String?, threads: [ChatThread]) {
        openConversation(threads.first { $0.projectID == project }?.id)
    }

    /// New Chat: the conversation's start (about what the scope chip says).
    func startNew() {
        openID = nil
        showsList = false
        returnsToList = false
        followsUp = false
        sourcesOnly = false
    }

    /// All Chats, picked: that chat opens; going back returns to the list.
    func openFromList(_ id: UUID) {
        openConversation(id)
        returnsToList = true
    }

    /// Search's tab pressed in front, a search link, ⌘F: the results again (the chat stays on the card).
    func showResults() {
        showsConversation = false
        showsList = false
        returnsToList = false
        followsUp = false
    }

    /// Whether the back pill on Search steps back inside the answer (the conversation or All Chats).
    var canGoBack: Bool { showsConversation || showsList }

    /// The back pill on Search: from a chat picked in All Chats back to the list, from All Chats and from the
    /// conversation to the results (the chat stays on the card).
    func back() {
        if showsConversation, returnsToList {
            returnsToList = false
            showsConversation = false
            showsList = true
        } else {
            showsConversation = false
            showsList = false
        }
    }
}
