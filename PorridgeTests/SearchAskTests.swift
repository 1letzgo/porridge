import XCTest
@testable import Porridge

/// Search & Ask (`SearchAsk`): the order of the rows (where to go, then the entries by date), how the Go To rows are
/// ranked, the scope of a search and a chat, the entries that fit, the recent searches and chats in one list, where
/// "Ask" puts a question and the answer's sources as the results (owner, 2026-12-01, design A).
@MainActor
final class SearchAskTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func note(_ title: String, text: String = "", bowl: String? = nil, tags: [String] = [], daysAgo: Double = 0) -> Note {
        let note = Note()
        note.title = title
        note.text = text
        note.projectIDs = bowl.map { [$0] } ?? []
        note.labels = tags
        note.updatedAt = now.addingTimeInterval(-daysAgo * 86_400)
        return note
    }

    private func bowl(_ name: String, archived: Bool = false) -> NoteFolder {
        let bowl = NoteFolder(name: name)
        if archived { bowl.archivedAt = now }
        return bowl
    }

    // MARK: Rows

    /// The words of the app's language find a place, and the English ones in every language; in English nothing is twice.
    func testWordsOfTheAppsLanguage() throws {
        if Bundle.main.preferredLocalizations.first == "en" { XCTAssertEqual(SearchAsk.keywords("trash, bin"), "trash bin") }
        let german = try XCTUnwrap(Bundle(url: try XCTUnwrap(Bundle.main.url(forResource: "de", withExtension: "lproj"))))
        let words = SearchAsk.keywords(LocalizedStringResource("trash, bin", bundle: .atURL(german.bundleURL)))
        for query in ["Papierkorb", "papier", "trash", "bin"] {
            XCTAssertNotNil(SearchAsk.score(query, title: "Zuletzt gelöscht", keywords: words), query)
        }
        XCTAssertNil(SearchAsk.score("korb", title: "Zuletzt gelöscht", keywords: words), "only at the start of a word")
    }

    func testGoToThenEntriesByDateAndNoAskRow() {
        let bills = bowl("House & Bills")
        let filter = SmartFilter(name: "Unpaid Invoices", criteria: SmartFilterCriteria())
        let old = note("Invoice 1098", daysAgo: 20)
        let new = note("Invoice 1142", daysAgo: 1)
        let targets = SearchAsk.targets(bowls: [bills], filters: [filter], notes: [old, new])
        let entries = SearchAsk.entries([old, new], query: "invoice", indexMatches: nil)
        let rows = SearchAsk.rows(query: " invoice ", targets: targets, entries: entries)
        // Typing never asks (owner, 2026-12-01): no "Ask Porridge" row, only "Ask" in the field asks.
        XCTAssertEqual(rows.first, .goTo(targets.first { $0.title == "Unpaid Invoices" }!))
        XCTAssertEqual(Array(rows.suffix(2)), [.entry(new.id), .entry(old.id)], "entries come last, the newest first")
    }

    func testNothingTypedMeansNoAskAndNoGoTo() {
        let entry = note("Anything")
        let rows = SearchAsk.rows(query: "   ", targets: SearchAsk.places(), entries: [entry])
        XCTAssertEqual(rows, [.entry(entry.id)], "a search by tag or kind alone asks nothing and goes nowhere")
        XCTAssertNil(SearchAsk.question("  \n"))
        XCTAssertTrue(SearchAsk.goTo("", in: SearchAsk.places()).isEmpty)
    }

    // MARK: Go To

    func testSettingsIsAGoToRowAndFoundByItsWords() {
        XCTAssertEqual(SearchAsk.goTo("settings", in: SearchAsk.places()).first?.destination, .settings)
        XCTAssertEqual(SearchAsk.goTo("preferences", in: SearchAsk.places()).first?.destination, .settings, "found by a keyword too")
        // Smart where To-dos was (owner, 2026-12-02); "to-dos" goes to Today, where the open to-dos are.
        XCTAssertEqual(SearchAsk.goTo("recipes", in: SearchAsk.places()).first?.destination, .smart)
        XCTAssertEqual(SearchAsk.goTo("recipe", in: SearchAsk.places()).first?.destination, .smart, "found by a keyword too")
        XCTAssertEqual(SearchAsk.goTo("smart", in: SearchAsk.places()).first?.destination, .smart, "the old name still finds it")
        XCTAssertEqual(SearchAsk.goTo("filters", in: SearchAsk.places()).first?.destination, .smart, "found by a keyword too")
        XCTAssertEqual(SearchAsk.goTo("to-dos", in: SearchAsk.places()).first?.destination, .today)
        XCTAssertFalse(SearchAsk.places().contains { $0.title == "To-dos" }, "no place To-dos any more")
    }

    func testAMatchInTheNameBeatsOneInTheKeywords() {
        // Settings has "options" among its words; a bowl named "Options" matches by its name.
        let targets = SearchAsk.targets(bowls: [bowl("Options")], filters: [], notes: [])
        XCTAssertEqual(SearchAsk.goTo("options", in: targets).first?.title, "Options")
    }

    func testEqualMatchesPutPlacesBeforeSmartFiltersBeforeBowlsAndArchivedLast() {
        let filter = SmartFilter(name: "Inbox", criteria: SmartFilterCriteria())
        let targets = SearchAsk.targets(bowls: [bowl("Inbox", archived: true), bowl("Inbox")], filters: [filter], notes: [])
        let all = SearchAsk.goTo("inbox", in: targets)
        // "Triage Inbox" (a command since stage 6) matches only at its second word: after every name that starts so.
        XCTAssertEqual(all.last?.destination, .triage)
        let found = all.filter { $0.destination != .triage }
        XCTAssertEqual(found.map(\.kind), [.place, .smartFilter, .bowl, .bowl])
        XCTAssertEqual(found.last?.isArchived, true, "an archived bowl comes after the others")
    }

    func testTargetsCountTheirEntries() {
        let bills = bowl("Bills")
        let key = Projects.key(bills)
        let deleted = note("Gone", bowl: key)
        deleted.deletedAt = now
        let targets = SearchAsk.targets(bowls: [bills], filters: [], notes: [note("A", bowl: key), note("B", bowl: key), deleted], places: false)
        XCTAssertEqual(targets.map(\.subtitle), ["Bowl · 2 entries"])
        XCTAssertEqual(SearchAsk.entriesText(1), "1 entry")
    }

    func testGoToIsLimited() {
        let targets = SearchAsk.targets(bowls: (1...9).map { bowl("Trip \($0)") }, filters: [], notes: [], places: false)
        XCTAssertEqual(SearchAsk.goTo("trip", in: targets, limit: 5).count, 5)
    }

    func testGoToNeedsWordStartsNotScatteredLetters() {
        let targets = SearchAsk.targets(
            bowls: [bowl("Kitchen Renovation"), bowl("Q4 Planning"), bowl("Chk")], filters: [], notes: [], places: false
        )
        XCTAssertTrue(SearchAsk.goTo("cha", in: targets).isEmpty, "c…h…a scattered through Kitchen Renovation is no match")
        XCTAssertEqual(SearchAsk.goTo("q4", in: targets).map(\.title), ["Q4 Planning"])
        XCTAssertEqual(SearchAsk.goTo("chk", in: targets).map(\.title), ["Chk"])
        XCTAssertEqual(SearchAsk.goTo("reno", in: targets).map(\.title), ["Kitchen Renovation"], "the start of a later word")
        XCTAssertEqual(SearchAsk.goTo("vation", in: targets).map(\.title), ["Kitchen Renovation"], "a longer run inside a word")
        XCTAssertTrue(SearchAsk.goTo("vat", in: targets).isEmpty, "three letters inside a word are not enough")
    }

    /// The Mac's commands are matched by `SearchAsk.score` (title and extra words) — the findings that made "design"
    /// preselect Record Meeting and "Chk" New Chat.
    func testCommandsMatchByNameAndWordStartsOnly() throws {
        XCTAssertNil(SearchAsk.score("design", title: "Record Meeting", keywords: "start recording calendar appointment"))
        XCTAssertNil(SearchAsk.score("chk", title: "New Chat", keywords: "ask question chat"))
        XCTAssertNil(SearchAsk.score("bow", title: "Export Everything", keywords: "backup markdown"))
        XCTAssertNil(SearchAsk.score("bow", title: "Go to Archive", keywords: "show archived"))
        XCTAssertNil(SearchAsk.score("cha", title: "Kitchen Renovation"))
        XCTAssertNotNil(SearchAsk.score("bow", title: "Go to Bowls", keywords: "show all bowls"))
        XCTAssertNotNil(SearchAsk.score("rm", title: "Record Meeting"), "first letters of the words")
        XCTAssertNotNil(SearchAsk.score("chat", title: "New Chat"))
        XCTAssertNotNil(SearchAsk.score("preferences", title: "Settings", keywords: "open preferences options"), "an extra word")
        XCTAssertNil(SearchAsk.score("pr", title: "Settings", keywords: "open preferences options"), "extra words only from three letters")
        let byName = try XCTUnwrap(SearchAsk.score("settings", title: "Settings", keywords: "preferences"))
        let byWord = try XCTUnwrap(SearchAsk.score("preferences", title: "Settings", keywords: "preferences"))
        XCTAssertGreaterThan(byName, byWord, "the name beats an extra word")
    }

    func testFitOfANameToWhatWasTyped() {
        XCTAssertEqual(SearchAsk.fit("chk", name: "Chk"), .exact)
        XCTAssertEqual(SearchAsk.fit(" Design ", name: "Design Review"), .start)
        XCTAssertEqual(SearchAsk.fit("review", name: "Design Review"), .words)
        XCTAssertEqual(SearchAsk.fit("q4", name: "Q4 Planning"), .start)
        XCTAssertEqual(SearchAsk.fit("view", name: "Design Review"), .loose)
        XCTAssertEqual(SearchAsk.fit("rm", name: "Record Meeting"), .loose)
    }

    func testReturnNeverRunsAnActionOverAnEntryOrBowlThatFitsAsWell() {
        // "design": Record Meeting (found loosely) and the entry "Design Review".
        XCTAssertEqual(SearchAsk.best([(.loose, .action), (.start, .entry)]), 1)
        // "Chk": the bowl, its entries, New Chat (loosely).
        XCTAssertEqual(SearchAsk.best([(.loose, .action), (.exact, .bowl), (.start, .entry)]), 1)
        // "new note" typed: the command fits exactly, an entry only by its text.
        XCTAssertEqual(SearchAsk.best([(.exact, .action), (.loose, .entry)]), 0)
        // An entry named exactly like the command wins the tie.
        XCTAssertEqual(SearchAsk.best([(.exact, .action), (.exact, .entry)]), 1)
        // "bow": Go to Bowls (a place) over a loosely found entry.
        XCTAssertEqual(SearchAsk.best([(.start, .place), (.loose, .entry)]), 0)
        // Only an action found loosely: nothing is chosen (Show All Results is).
        XCTAssertNil(SearchAsk.best([(.loose, .action)]))
        XCTAssertEqual(SearchAsk.best([(.loose, .action), (.loose, .entry)]), 1)
    }

    // MARK: Entries

    func testEntriesFitScopeKindTagsAndText() {
        let inbox = note("Telekom invoice", tags: ["bills"])
        let filed = note("Telekom contract", bowl: "house", tags: ["Bills"])
        let other = note("Holiday", bowl: "house")
        let todo = note("Pay Telekom", bowl: "house")
        todo.todoState = .open
        let gone = note("Telekom old")
        gone.deletedAt = now
        let all = [inbox, filed, other, todo, gone]
        XCTAssertEqual(Set(SearchAsk.entries(all, query: "telekom", indexMatches: nil).map(\.title)), ["Telekom invoice", "Telekom contract", "Pay Telekom"])
        XCTAssertEqual(SearchAsk.entries(all, query: "telekom", scope: .inbox, indexMatches: nil).map(\.title), ["Telekom invoice"])
        XCTAssertEqual(Set(SearchAsk.entries(all, query: "", scope: .bowl("house"), indexMatches: nil).map(\.title)), ["Telekom contract", "Holiday", "Pay Telekom"])
        XCTAssertEqual(Set(SearchAsk.entries(all, query: "", tags: ["BILLS"], indexMatches: nil).map(\.title)), ["Telekom invoice", "Telekom contract"])
        XCTAssertEqual(SearchAsk.entries(all, query: "telekom", kind: { $0.isTodo }, indexMatches: nil).map(\.title), ["Pay Telekom"])
    }

    func testTheIndexFindsWordsInsideAnEntry() {
        let meeting = note("Weekly", text: "")
        let unrelated = note("Shopping")
        let found = SearchAsk.entries([meeting, unrelated], query: "budget", indexMatches: [meeting.id])
        XCTAssertEqual(found.map(\.id), [meeting.id])
    }

    func testDateGroupsKeepTheirOrder() {
        let notes = [note("a", daysAgo: 0), note("b", daysAgo: 1), note("c", daysAgo: 3), note("d", daysAgo: 20)]
        let groups = SearchAsk.dateGroups(notes, now: now)
        XCTAssertEqual(groups.map(\.title), ["Today", "Yesterday", "Previous 7 Days", "Previous 30 Days"])
    }

    // MARK: Scope

    func testScopeIsKeptAsTheChatsBowlKey() {
        for scope in [SearchAsk.Scope.everywhere, .inbox, .bowl("B1")] {
            XCTAssertEqual(SearchAsk.Scope(chatKey: scope.chatKey), scope)
        }
        XCTAssertNil(SearchAsk.Scope.everywhere.chatKey)
        XCTAssertEqual(SearchAsk.chatName(nil, bowls: []), "All Bowls")
        XCTAssertEqual(SearchAsk.chatName(SearchAsk.inboxKey, bowls: []), "Inbox")
        XCTAssertEqual(SearchAsk.searchName(.everywhere, bowls: []), "Everywhere")
        let bills = bowl("Bills")
        XCTAssertEqual(SearchAsk.askSubtitle(.bowl(Projects.key(bills)), bowls: [bills]), "Answers with sources · Bills")
        XCTAssertEqual(SearchAsk.askTitle("telekom invoice"), "Ask Porridge: “telekom invoice”")
    }

    // MARK: Recent

    func testRecentSearchesKeepTenLatestFirstEachOnce() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SearchAskTests"))
        defer { defaults.removePersistentDomain(forName: "SearchAskTests") }
        SearchAsk.RecentSearches.clear(in: defaults)
        for index in 1...12 { SearchAsk.RecentSearches.add("query \(index)", in: defaults) }
        SearchAsk.RecentSearches.add("Query 5", in: defaults)
        SearchAsk.RecentSearches.add("   ", in: defaults)
        SearchAsk.RecentSearches.add("unpaid", tags: ["bills"], in: defaults)
        let all = SearchAsk.RecentSearches.all(in: defaults)
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(Array(all.prefix(2)), ["#bills unpaid", "Query 5"])
        XCTAssertEqual(all.filter { $0.lowercased() == "query 5" }.count, 1)
        let parsed = SearchAsk.RecentSearches.parse("#Bills unpaid #nosuchtag", known: ["bills"])
        XCTAssertEqual(parsed.tags, ["bills"])
        XCTAssertEqual(parsed.text, "unpaid #nosuchtag")
    }

    func testRecentChatsAreTheLatestThree() {
        let chats = (0..<5).map { index -> ChatThread in
            let chat = ChatThread()
            chat.title = "\(index)"
            chat.updatedAt = now.addingTimeInterval(Double(index))
            return chat
        }
        XCTAssertEqual(SearchAsk.recentChats(chats).map(\.title), ["4", "3", "2"])
    }

    func testRecentMixesSearchesAndChatsLatestFirst() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SearchAskRecentTests"))
        defer { defaults.removePersistentDomain(forName: "SearchAskRecentTests") }
        SearchAsk.RecentSearches.clear(in: defaults)
        SearchAsk.RecentSearches.add("invoice", in: defaults, now: now.addingTimeInterval(-300))
        SearchAsk.RecentSearches.add("garden", in: defaults, now: now.addingTimeInterval(-100))
        let dated = SearchAsk.RecentSearches.dated(in: defaults)
        XCTAssertEqual(dated.map(\.line), ["garden", "invoice"])
        XCTAssertEqual(dated.first?.date, now.addingTimeInterval(-100))
        let (older, newer) = (UUID(), UUID())
        let recent = SearchAsk.recent(
            searches: dated,
            chats: [(older, now.addingTimeInterval(-400)), (newer, now.addingTimeInterval(-200))]
        )
        XCTAssertEqual(recent, [.search("garden"), .chat(newer), .search("invoice"), .chat(older)])
        XCTAssertEqual(SearchAsk.recent(searches: dated, chats: [(older, now), (newer, now)], limit: 3).count, 3)
        // A search kept before the dates were counts as long ago, in its order.
        defaults.removeObject(forKey: SearchAsk.RecentSearches.datesKey)
        let undated = SearchAsk.RecentSearches.dated(in: defaults)
        XCTAssertEqual(SearchAsk.recent(searches: undated, chats: [(older, now)]), [.chat(older), .search("garden"), .search("invoice")])
    }

    // MARK: Answer

    func testOnlyFollowUpOrTheConversationContinueAChat() {
        let open = UUID()
        XCTAssertEqual(SearchAsk.askTarget(openID: nil, showsConversation: false, followsUp: false), .newChat)
        XCTAssertEqual(SearchAsk.askTarget(openID: open, showsConversation: false, followsUp: false), .newChat,
                       "Ask with a card above the results is a new question")
        XCTAssertEqual(SearchAsk.askTarget(openID: open, showsConversation: false, followsUp: true), .continueChat(open))
        XCTAssertEqual(SearchAsk.askTarget(openID: open, showsConversation: true, followsUp: false), .continueChat(open))
        XCTAssertEqual(SearchAsk.askTarget(openID: nil, showsConversation: true, followsUp: false), .newChat,
                       "a new chat's start makes a new chat")
    }

    func testSourcesAreExactlyTheAnswersEntriesStillHere() {
        let first = note("Kitchen meeting"), second = note("Order tiles"), gone = note("Old offer"), other = note("Tiles colours")
        gone.deletedAt = now
        let sources = [second, first, gone, second].map { ChatSource(noteID: $0.id, title: $0.title, date: now) }
            + [ChatSource(noteID: UUID(), title: "Left bowl", date: now)]
        XCTAssertEqual(SearchAsk.sourceEntries([first, second, gone, other], sources: sources).map(\.title), ["Order tiles", "Kitchen meeting"])
    }

    /// The card belongs to its question (found by the test run on 6b70239): another search afterwards lets the card
    /// wait as one line and the results stand on top; the same search (ends, case and accents aside) keeps it open.
    func testTheCardBelongsToItsQuestion() {
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: "kitchen tiles?", search: "kitchen tiles?"))
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: "Küche ", search: " kuche"), "ends, case and accents do not count")
        XCTAssertTrue(SearchAsk.cardWaits(cardSearch: "kitchen tiles?", search: "kitchen"))
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: nil, search: ""), "a chat opened on the empty field belongs to it")
        XCTAssertTrue(SearchAsk.cardWaits(cardSearch: nil, search: "kitchen"))

        // Asked in the conversation (the search empty), then Search's tab and "kitchen" typed: the card waits.
        let nav = ChatNavigation()
        let chat = UUID()
        nav.openConversation(nil)
        nav.asked(in: chat, search: "")
        nav.showResults()
        XCTAssertEqual(nav.openID, chat, "the chat stays on the card")
        XCTAssertTrue(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: "kitchen"))
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: ""), "the field emptied again: the card is back")
        // Its line tapped: the card belongs to this search now.
        nav.showAnswer(for: "kitchen")
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: "kitchen"))
        // Asked from the search field: the card belongs to that text, also after Open Chat and back.
        nav.asked(in: chat, search: "tiles")
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: "tiles"))
        XCTAssertTrue(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: "tiles red"))
        nav.openConversation(chat)
        nav.back()
        XCTAssertFalse(SearchAsk.cardWaits(cardSearch: nav.cardSearch, search: "tiles"), "Open Chat and back lost the card's search")
        // Another chat (Recent, a link) belongs to the empty field.
        nav.openConversation(UUID())
        XCTAssertNil(nav.cardSearch)
    }

    /// Typing changes nothing of the answer; only Ask, Follow-up, Open Chat and the card's buttons do.
    func testTheAnswersStateOnSearch() {
        let nav = ChatNavigation()
        XCTAssertFalse(nav.fieldAsks, "the field searches until Follow-up or the conversation")
        XCTAssertEqual(nav.askTarget, .newChat)
        nav.followUp(true)
        XCTAssertFalse(nav.followsUp, "no Follow-up without a chat on the card")
        let chat = UUID()
        nav.asked(in: chat)
        XCTAssertEqual(nav.openID, chat)
        XCTAssertFalse(nav.showsConversation, "the answer comes on the card above the results")
        nav.followUp(true)
        XCTAssertTrue(nav.fieldAsks)
        XCTAssertEqual(nav.askTarget, .continueChat(chat))
        nav.toggleSources()
        nav.asked(in: chat)
        XCTAssertFalse(nav.followsUp)
        XCTAssertFalse(nav.sourcesOnly, "a new answer shows the results again")
        nav.openConversation(chat)
        XCTAssertTrue(nav.fieldAsks)
        XCTAssertTrue(nav.canGoBack)
        nav.back()
        XCTAssertFalse(nav.showsConversation)
        XCTAssertEqual(nav.openID, chat, "back from the conversation keeps the chat on the card")
        // All Chats: a chat picked there goes back to the list, then to the results.
        nav.showsList = true
        nav.openFromList(chat)
        XCTAssertTrue(nav.showsConversation)
        nav.back()
        XCTAssertTrue(nav.showsList)
        nav.back()
        XCTAssertFalse(nav.canGoBack)
        nav.closeAnswer()
        XCTAssertNil(nav.openID)
        // Ask About This Bowl: the bowl's last chat, else a new chat's start.
        let bowlChat = ChatThread(projectID: "B1")
        nav.open(from: "B1", threads: [bowlChat])
        XCTAssertEqual(nav.openID, bowlChat.id)
        XCTAssertTrue(nav.showsConversation)
        nav.open(from: "B2", threads: [bowlChat])
        XCTAssertNil(nav.openID)
        XCTAssertEqual(nav.askTarget, .newChat)
    }
}
