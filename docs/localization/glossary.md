# Glossary for translations

The words of the app in every language. Tool: `scripts/translations.py` (export, import, check). How texts are written in the code: DESIGN.md, Controls.

## All languages

- **Context first.** Read the comment, then look at the place in the code (`git grep`). A word with two meanings has two keys; when one key turns out to need two words, the code gets a key of its own, the translation does not guess.
- **The system's words exactly as Apple writes them** in that language: the menu bar, Settings, Privacy & Security, Reminders, Calendar, Files, Recently Deleted, Undo, Quick Look. Look them up in the `.loctable` files of macOS (`/System/Applications/*.app`, AppKit).
- **Not translated:** Porridge, Bowl, Inbox, Smart, Triage, To-do, Briefing, names of brands and models (Parakeet, pyannote, Apple Intelligence, Nextcloud), file formats, Markdown marks, `{{placeholders}}`, keys (⌘K, Esc). Languages with another script may write Bowl and Inbox as they write foreign names.
- **Placeholders** stay, in kind and number; the order may change with positions (`%2$@ … %1$@`). A name put in stands where no ending or article depends on it; if it would, put it after a colon ("Fällig: %@").
- **What is put in for %@** can be a day ("Today", "Fri", "12 Dec"), a bowl, a person or a title. The sentence has to work with all of them.
- **Plural:** every form of the language (`PLURALS` in the script), each with the number.
- **Short:** tabs, buttons, segments and widgets at most about 1.3 times the English length where the language allows it. The labels of an entry's Details have room for about 11 letters.
- **Labels never end in "…"**, progress texts may where the English one does. No dashes between sentences or parts of them, no advertising tone. The language's own quotation marks; also for the English «…».
- **Case** as the system does it in that language, not English Title Case.
- **Siri phrases** (AppShortcuts) are what people say, each with `${applicationName}` exactly once. Two shortcuts never share a phrase.
- **Permission texts** (InfoPlist) say what is read and why, nothing more and nothing less than the English ones.
- **Data stays English** where it is stored; only the shown word is translated: Me, Others, Speaker 2.

| English | What it is |
|---|---|
| Bowl | The place for everything about one topic |
| Inbox | Where everything new lands until it is filed |
| Smart, Smart Filter | A saved search over all bowls, and their page |
| Triage | Going through the Inbox one entry at a time |
| File (verb) | Put an entry into a bowl |
| Entry | A note, to-do, meeting, link, image or file |
| Meeting / Appointment | What is recorded / what stands in the calendar |
| Alert / Hint / Reminder | Before an appointment / the tip of the day / of a to-do |
| Enhance / Rewrite / Polish | AI on the whole note / on a selection / on dictated text |
| Merge / Split / Split Off | Documents, recordings, voices / into parts / pages out of a document |

## German

- **Address:** "du", as little as possible; questions and hints may use it. No "bitte".
- **Buttons and menus** in the infinitive with the object first: "Notiz hinzufügen", "Löschen". Sentences that tell what to do use the imperative: "Prüfe die Verbindung".
- **States and progress:** "Wird geladen…", "Zusammengefasst", "Fehlgeschlagen".
- **Quotation marks** „…“, also around names of settings, apps and pages in a sentence: „Einstellungen“ › „Allgemein“, in „Erinnerungen“, in „Heute“.
- **Compounds** with a foreign word take a hyphen: Smart-Filter, Meeting-Hinweis, CalDAV-Account, iCloud-Sync.
- **Gender:** die Bowl (Mehrzahl Bowls), die Inbox, das To-do (des To-dos), das Meeting, das Briefing, das Tag (a label; der Tag is the day), das PDF, das Transkript.

| English | German |
|---|---|
| Entry, Note, Meeting, Appointment | Eintrag, Notiz, Meeting, Termin |
| Transcript, Transcription, Transcribe | Transkript, Transkription, transkribieren |
| Summary, Summarize, Template | Zusammenfassung, zusammenfassen, Vorlage |
| Archive (noun / verb), Unarchive | Archiv / archivieren, aus Archiv holen |
| Me, Others, Speaker %lld | Ich, Andere, Sprecher %lld |
| Subtask, Due, Due Date | Unteraufgabe, fällig, Fälligkeit |
| Done (closes / state) | Fertig / Erledigt |
| File (menu / verb / noun) | Ablage / ablegen / Datei |
| Edit, View (menu / noun), Window, Help | Bearbeiten, Darstellung / Ansicht, Fenster, Hilfe |
| Settings, System Settings, Accessibility | Einstellungen, Systemeinstellungen, Bedienungshilfen |
| Undo, Redo, Retry and Try Again | Widerrufen, Wiederholen, Erneut versuchen |
| Cut, Copy, Paste, Paste and Match Style | Ausschneiden, Kopieren, Einsetzen, Einsetzen und Stil anpassen |
| Insert (into a text) | Einfügen |
| Save, Cancel, Discard and Dismiss | Sichern, Abbrechen, Verwerfen |
| Move (entry / to-do to a day) | bewegen / auf … verschieben |
| Merge, Split, Split Off, Share | zusammenführen, aufteilen, abtrennen, teilen |
| Link (noun / verb), Linked From | Link / verknüpfen, Verlinkt in |
| Show, Hide (bars, calendars) | einblenden, ausblenden |
| Pin, Unpin | Anpinnen, Loslösen |
| Reminders (app), Reminder, Alert, Hint | Erinnerungen, Erinnerung, Hinweis, Tipp |
| Notifications, Recently Deleted, Sidebar, Quick Look | Mitteilungen, Zuletzt gelöscht, Seitenleiste, Übersicht |
| Inspector, Rail | Informationen, Leiste |
| Recording, Record, Recover | Aufnahme, aufnehmen, wiederherstellen |
| AI, Enhance, Rewrite, Polishing | KI, verbessern, umformulieren, Feinschliff |
| Follow-up (question) | Nachfragen |
| Speech Model | Spracherkennung |
| Download, Loading (a model) | laden, vorbereiten |
| Sync (noun / verb) | Sync, iCloud-Sync / synchronisieren |
| Callout, Divider, Code Block | Hinweisblock, Trennlinie, Codeblock |
| None (a value; a row that lists several) | Ohne; Keine |
| Shortcut (keys) | Kurzbefehl |
| Server, Account, API Key, App Password | Server, Account, API-Schlüssel, App-Passwort |
