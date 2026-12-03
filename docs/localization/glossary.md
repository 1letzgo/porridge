# Glossary for translations

The words of the app in every language. Tool: `scripts/translations.py` (export, import, check). How texts are written in the code: DESIGN.md, Controls.

## All languages

- **Context first.** Read the comment, then look at the place in the code (`git grep`). A word with two meanings has two keys; when one key turns out to need two words, the code gets a key of its own, the translation does not guess.
- **The system's words exactly as Apple writes them** in that language: the menu bar, Settings, Privacy & Security, Reminders, Calendar, Files, Recently Deleted, Undo, Quick Look. Look them up in the `.loctable` files of macOS (`/System/Applications/*.app`, AppKit).
- **Not translated:** Porridge, Bowl, Triage, To-do, Briefing, names of brands and models (Parakeet, pyannote, Apple Intelligence, Nextcloud), file formats, Markdown marks, `{{placeholders}}`, keys (⌘K, Esc). Languages with another script may write Bowl as they write foreign names.
- **Inbox, Recipes and Recipe are translated** (owner, 2026-12-03: "Übersetze Recipe in die Sprachen", "Inbox ebenfalls"): the words are in each language's list below. Inbox takes the name Apple's Mail gives it in that language, or a short form of it that fits a sidebar row; Spanish takes Recibidos because Entrada is an entry. Search keywords keep the English words (inbox, recipes, recipe, smart, filters) beside the language's own, so both find the place. Stored values, internal names and texts for models stay English.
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
| Recipes, Recipe | The page of the saved filters, and one of them: a saved search over all bowls (was Smart, Smart Filter; owner, 2026-12-03). What a recipe asks for keeps its words, no "ingredients" |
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
- **Compounds** with a foreign word take a hyphen: Meeting-Hinweis, CalDAV-Account, iCloud-Sync.
- **Gender:** die Bowl (Mehrzahl Bowls), der Eingang (im Eingang, in den Eingang, Eingangsleiste), das Rezept (Mehrzahl Rezepte: Neues Rezept, Alle Rezepte, Keine Rezepte; the page is „Rezepte“), das To-do (des To-dos), das Meeting, das Briefing, das Tag (a label; der Tag is the day), das PDF, das Transkript.

| English | German |
|---|---|
| Inbox, Recipes, Recipe | Eingang, Rezepte, Rezept |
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

## French

- **Address:** "vous", as little as possible. Buttons and menus in the infinitive ("Ajouter une note", "Supprimer"); sentences that tell what to do use the imperative ("Vérifiez la connexion").
- **Typography:** « … » with a no-break space inside, and a no-break space before : ; ! ? and before %. Apostrophe ’. Case as Apple: only the first letter of a label is a capital.
- **Plural:** `one` (0 and 1), `many` (millions: "%lld de fichiers") and `other`.
- **Inbox and Recipe:** Réception (short for Apple Mail's « Boîte de réception », which is too long for a sidebar row; a name without article, like Aujourd’hui: dans Réception, à Réception, de Réception), recette (feminine: une recette, Nouvelle recette, Toutes les recettes; the page is Recettes).
- **Not translated:** Bowl (masculine: un bowl), Triage, To-do (un to-do, des to-dos), Briefing, Tag (un tag).
- **Chat:** the feature is "Chat"; a single chat is a "conversation".

| English | French |
|---|---|
| Inbox, Recipes, Recipe | Réception, Recettes, recette |
| Entry, Note, Meeting, Appointment | élément, note, réunion, rendez-vous |
| Transcript, Transcribe, Summary, Summarize, Template | transcription, transcrire, résumé, résumer, modèle |
| Archive (noun / verb), Unarchive | Archives / archiver, désarchiver |
| Me, Others, Speaker %lld | Moi, Autres, Intervenant %lld |
| Subtask, Due, Due Date | sous-tâche, échéance, Échéance |
| Done (closes / state) | Terminé / Terminé |
| File (menu / verb / noun) | Fichier / classer / fichier |
| Edit (menu / button), View, Window, Help | Édition / Modifier, Présentation, Fenêtre, Aide |
| Settings, System Settings, Accessibility | Réglages, Réglages Système, Accessibilité |
| Undo, Redo, Retry | Annuler, Rétablir, Réessayer |
| Cut, Copy, Paste, Paste and Match Style | Couper, Copier, Coller, Coller et adapter le style |
| Insert, Save, Cancel, Discard, Dismiss | Insérer, Enregistrer, Annuler, Abandonner, Ignorer |
| Move, Merge, Split, Split Off, Share | Déplacer, Fusionner, Diviser, Séparer, Partager |
| Link (noun / verb), Linked From | lien / lier, Lié depuis |
| Show, Hide, Pin, Unpin | Afficher, Masquer, Épingler, Détacher |
| Reminders (app), Reminder, Alert, Hint | Rappels, rappel, Alerte, Astuce |
| Notifications, Recently Deleted, Sidebar, Quick Look | Notifications, Suppressions récentes, Barre latérale, Coup d’œil |
| Inspector, Rail | Inspecteur, Barre |
| Recording, Record, Recover | Enregistrement, enregistrer, récupérer |
| AI, Enhance, Rewrite, Polish | IA, améliorer, reformuler, peaufiner |
| Follow-up (question) | Question complémentaire |
| Speech Model | Reconnaissance vocale |
| Sync (noun / verb) | Synchronisation / synchroniser |
| Callout, Divider, Code Block | Encadré, Séparateur, Bloc de code |
| None (a value) | Aucun |
| Shortcut (keys) | Raccourci |
| Server, Account, API Key, App Password | Serveur, Compte, Clé d’API, Mot de passe d’app |
| Title, Heading, Subheading, Heading 4 (text styles) | Titre, Sous-titre, Titre secondaire, Sous-section 4 |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Supprimer, Retour, Tabulation, Espace, Esc |

## Spanish

- **Address:** "tú", as little as possible, no "por favor". Buttons and menus in the infinitive with the object first ("Añadir nota", "Eliminar"); sentences that tell what to do use the imperative ("Comprueba la conexión"). Sentence case, not English Title Case.
- **Quotation marks** “…” as Apple writes them in Spanish, also for the English «…»; questions with ¿ ?.
- **Plural:** `one`, `many`, `other`. `many` (millions) takes "de": "%lld de entradas".
- **Inbox:** Recibidos, a name without article like Hoy (en Recibidos, a Recibidos, de Recibidos); not "Entrada", which is an entry.
- **Gender:** el bowl (los bowls), el to-do (los to-dos), el briefing, la receta (las recetas: Nueva receta, Todas las recetas; the page is Recetas), la entrada, la cita, la reunión.
- **Dates after a colon:** "Vence: %@" because a day may be "Today" or "12 Dec" and an article would not fit both.

| English | Spanish |
|---|---|
| Inbox, Recipes, Recipe | Recibidos, Recetas, receta |
| Entry, Note, Meeting, Appointment | Entrada, Nota, Reunión, Cita |
| Transcript, Transcription, Transcribe | Transcripción, Transcripción, transcribir |
| Summary, Summarize, Template | Resumen, resumir, Plantilla |
| Archive (noun / verb), Unarchive | Archivados / archivar, Desarchivar |
| Me, Others, Speaker %lld | Yo, Otros, Hablante %lld |
| Subtask, Due, Due Date | Subtarea, Vence, Fecha de vencimiento |
| Done (closes / state) | Listo / Completado |
| File (menu / verb / noun) | Archivo / Clasificar / archivo |
| Edit, View (menu), Window, Help | Edición, Visualización, Ventana, Ayuda |
| Settings, System Settings, Accessibility | Ajustes, Ajustes del Sistema, Accesibilidad |
| Undo, Redo, Retry and Try Again | Deshacer, Rehacer, Reintentar y Volver a intentar |
| Cut, Copy, Paste, Paste and Match Style | Cortar, Copiar, Pegar, Pegar con el mismo estilo |
| Insert (into a text) | Insertar |
| Save, Cancel, Discard and Dismiss | Guardar, Cancelar, Descartar |
| Move, Merge, Split, Split Off, Share | Mover, Combinar, Dividir, Separar, Compartir |
| Link (noun / verb), Linked From | Enlace / Vincular, Vinculado desde |
| Pin, Unpin | Fijar, Desfijar |
| Reminders (app), Reminder, Alert, Hint | Recordatorios, Recordatorio, Aviso, Consejo |
| Notifications, Recently Deleted, Sidebar, Quick Look | Notificaciones, Recién eliminado, Barra lateral, Vista rápida |
| Rail | Barra |
| Recording, Record, Recover | Grabación, grabar, Recuperar |
| AI, Enhance, Rewrite, Polishing | IA, Mejorar, Reescribir, Pulido |
| Speech Model | Modelo de voz |
| None (a value) | Ninguno |
| Shortcut (keys) | Atajo |
| Quote (text style / offer) | Cita textual / Presupuesto |
| Callout, Divider, Code Block | Bloque destacado, Separador, Bloque de código |
| Server, Account, API Key, App Password | Servidor, Cuenta, Clave de API, Contraseña de aplicación |
| Title, Heading, Subheading, Heading 4 (text styles) | Título, Encabezamiento, Subtítulo, Encabezamiento 4 |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Suprimir, Retorno, Tabulador, Espacio, Esc |

## Italian

- **Address:** "tu", as little as possible, as Apple does. Buttons and menus in the imperative ("Elimina", "Annulla", "Salva", "Aggiungi nota"); states and progress as in Apple's apps ("Download in corso…", "Completato", "Non riuscito").
- **Quotation marks** “…” (also for the English «…»), around names of buttons and settings inside a sentence: “Chiedi”, “Conserva audio”. Paths and app names stay plain: Impostazioni › Generali, in Promemoria.
- **Inbox and Recipe:** Entrata, as Apple's Mail writes it in its menus (the mailbox is “In entrata”), a name without article (in Entrata, a Entrata, di Entrata: "Sposta in Entrata"); ricetta (la ricetta, le ricette: Nuova ricetta, Tutte le ricette; the page is Ricette). Bowl, Triage, To-do and Briefing are not translated; "bowl" and "to-do" do not change in the plural; "meeting" and "link" likewise. Gender: la bowl, la ricetta, il to-do, il meeting.
- **Plural:** one, many (as "%lld di elementi", the form for millions) and other.
- **Apple's words:** Impostazioni, Impostazioni di Sistema, Promemoria, Calendario, File, Eliminati di recente, Barra laterale, Notifiche, Accessibilità, Elenco applicazioni, Visualizzazione rapida (Quick Look), Contrai, Ridimensiona (Zoom), Annulla, Ripristina (Redo), Taglia, Copia, Incolla, Incolla e adegua lo stile, Vista (menu), Finestra, Aiuto, Trattini e Virgolette smart.

| English | Italian |
|---|---|
| Inbox, Recipes, Recipe | Entrata, Ricette, ricetta |
| Entry, Note, Meeting, Appointment | elemento, nota, meeting, appuntamento |
| Transcript, Transcription, Transcribe | trascrizione (both), trascrivere |
| Summary, Summarize, Template | riassunto, riassumere, modello |
| Archive (noun / verb), Unarchive | Archivio / archivia, rimuovi dall'archivio |
| Me, Others, Speaker %lld | Io, Altri, Interlocutore %lld |
| Subtask, Due, Due Date | sottoattività, scadenza (also the date) |
| Done (closes / state) | Fine / Completato |
| File (menu / verb / noun) | File / classifica, classificato / file |
| Move (entry / to a day) | sposta |
| Merge, Split, Split Off | unisci, dividi, separa |
| Link (noun / verb), Linked From | link / collega, Collegato da |
| Pin, Unpin | Fissa, Non fissare |
| Reminder, Alert, Hint, Tip | promemoria, avviso, suggerimento, consiglio |
| Recording, Record, Recover | registrazione, registra, recupera |
| AI, Enhance, Rewrite, Polish | IA, migliora, riscrivi, rifinisci |
| Follow-up (question) | approfondisci |
| Speech Model | Riconoscimento vocale |
| Sync | sincronizzazione / sincronizza |
| Callout, Divider, Code Block | riquadro, separatore, blocco di codice |
| None (a value) | nessuno |
| Shortcut (keys) | scorciatoia |
| API Key, App Password | chiave API, password per app |
| Title, Heading, Subheading, Heading 4 (text styles) | Titolo, Intestazione, Sottointestazione, Intestazione 4 |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Elimina, Invio, Tabulatore, Spazio, Esc |

## Dutch

- **Address:** "je" as Apple writes it, as little as possible; no "u". Buttons and menus are imperatives without "je", as Apple does: "Verwijder", "Annuleer", "Bewaar", "Voeg toe". Questions in alerts use the infinitive: "Opname verwijderen?".
- **Quotation marks** “…” (also for the English «…»), around names of settings, apps and pages in a sentence.
- **Case:** sentence case; page and app names capitalised (Vandaag, Herinneringen, Instellingen).
- **Inbox and Recipe:** Inkomend, as Apple's Mail names it, a name without article like Vandaag (in Inkomend, naar Inkomend); het recept (recepten: Nieuw recept, Alle recepten; the page is Recepten).
- **Not translated:** Bowl (de bowl, bowls), Triage, To-do (to-do's, to-dolijst), Meeting (meetings), Briefing, Tag.
- **System terms as Apple writes them:** Instellingen, Systeeminstellingen, Herinneringen, Agenda (agenda's), Bestanden, Recent verwijderd, Meldingen, Toegankelijkheid, Navigatiekolom, Infovenster, Archief (File menu), Wijzig (Edit menu), Weergave, Venster, Help, Voorzieningen, Herstel and Opnieuw (Undo, Redo), Knip, Kopieer, Plak, Plak en pas stijl aan, Geef snel weer (Quick Look), Opmaak (Format), Vergroot/verklein (Zoom), Menubalk.

| English | Dutch |
|---|---|
| Inbox, Recipes, Recipe | Inkomend, Recepten, recept |
| Entry, Note, Meeting, Appointment | Item, Notitie, Meeting, Afspraak |
| Transcript, Transcribe | Transcriptie, transcriberen |
| Summary, Summarize, Template | Samenvatting, samenvatten, Sjabloon |
| Archive (noun / verb), Unarchive | Archief / Archiveer, Haal uit archief |
| Me, Others, Speaker %lld | Ik, Anderen, Spreker %lld |
| Subtask, Due, Overdue | Subtaak, Deadline, Te laat |
| Done (closes / state) | Gereed / Voltooid |
| File (verb / noun) | Rangschik / Bestand |
| Recover (Recently Deleted) | Zet terug |
| Rename, Turn On, Turn Off | Wijzig naam, Schakel in, Schakel uit |
| Delete, Remove | Verwijder (both) |
| Enhance, Rewrite, Polish | Verbeter, Herschrijf, Verfijn |
| Merge, Split, Split Off | Voeg samen, Splits, Splits af |
| Link (noun / verb), Linked From | Link / Koppel, Gekoppeld vanuit |
| Show, Hide | Toon, Verberg |
| Pin, Unpin | Maak vast, Maak los |
| Alert, Hint, Reminder | Melding, Tip, Herinnering |
| Recording, Record | Opname, Neem op |
| Follow-up | Vervolgvraag |
| Speech Model, Sync | Spraakmodel, Synchronisatie / Synchroniseer |
| Callout, Divider, Code Block | Aandachtsblok, Scheidingslijn, Codeblok |
| None, Shortcut | Geen, Toetscombinatie |
| Title, Heading, Subheading, Heading 4 (text styles) | Titel, Koptekst, Subkop, Koptekst 4 |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Verwijder, Return, Tab, Spatie, Esc |

## Portuguese

- **Code `pt`:** Brazilian Portuguese; devices set to pt-PT fall back on it, so where it makes no difference the words are ones that are also understood in Portugal.
- **Address:** "você", as little as possible; no "por favor". Buttons and menus in the infinitive ("Apagar", "Cancelar", "Salvar"), sentences that tell what to do in the imperative ("Verifique a conexão").
- **Case:** Title Case with the small words (de, para, a, da, do, em, e, com) in lower case where English has Title Case; sentences in sentence case. Quotation marks “…” (also for the English «…»).
- **Plural:** `one` also covers 0; `many` (millions) is the `other` text with "de" after the number ("1 milhão de itens"); the import tool's text for it is made from `other`.
- **Inbox and Recipe:** a Entrada (na Entrada, para a Entrada; short for Apple Mail's Caixa de Entrada), a receita (as receitas: Nova Receita, Todas as Receitas; the page is Receitas).
- **Kept English:** Bowl (a bowl, as bowls), To-do (o to-do, os to-dos), Triage, Briefing, Tag, Link, chat, app.

| English | Portuguese |
|---|---|
| Inbox, Recipes, Recipe | Entrada, Receitas, receita |
| Entry, Note, Meeting, Appointment | item, nota, reunião, compromisso |
| Transcript, Transcription, Transcribe | transcrição, transcrição, transcrever |
| Summary, Summarize, Template | resumo, resumir, modelo (an AI model is "modelo" too, with "de IA", "de chat" or "de fala") |
| Archive (noun / verb), Unarchive | Arquivadas / arquivar, desarquivar |
| Me, Others, Speaker %lld | Eu, Outros, Falante %lld |
| Subtask, Due, Due Date | subtarefa, vence, vencimento |
| Done (closes / state) | Concluído / concluído |
| File (menu / verb / noun) | Arquivo / guardar / arquivo |
| Edit, View, Window, Help | Editar, Visualizar, Janela, Ajuda |
| Settings, System Settings, Accessibility | Ajustes, Ajustes do Sistema, Acessibilidade |
| Undo, Redo, Retry and Try Again | Desfazer, Refazer, Tentar Novamente |
| Cut, Copy, Paste, Paste and Match Style | Cortar, Copiar, Colar, Colar com o Mesmo Estilo |
| Insert (into a text) | Inserir |
| Save, Cancel, Discard and Dismiss | Salvar, Cancelar, Descartar, Dispensar |
| Move (entry / to-do to a day) | mover / mover para |
| Merge, Split, Split Off, Share | unir, dividir, separar, compartilhar |
| Link (noun / verb), Linked From | link / vincular, Vinculado em |
| Show, Hide | mostrar, ocultar |
| Pin, Unpin | Fixar, Desafixar |
| Reminders (app), Reminder, Alert, Hint | Lembretes, lembrete, alerta, dica |
| Notifications, Recently Deleted, Sidebar, Quick Look | Notificações, Apagados, Barra Lateral, Visualização Rápida |
| Inspector, Rail | Inspetor, Barra |
| Recording, Record, Recover | gravação, gravar, recuperar |
| AI, Enhance, Rewrite, Polishing | IA, melhorar, reescrever, refinar |
| Follow-up (question) | Aprofundar |
| Speech Model | Modelo de Fala |
| Download, Loading (a model) | baixar, carregar |
| Sync (noun / verb) | sincronização / sincronizar |
| Heading, Subheading, Title, Header | Cabeçalho, Subtítulo, Título, Título da Coluna |
| Search (tab, verb), Ask | Buscar, Perguntar |
| None (a value) | Nenhum |
| Shortcut (keys) | Atalho |
| Server, Account, API Key, App Password | servidor, conta, chave de API, senha de app |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Delete, Return, Tab, Espaço, Esc |

## Polish

- **Address:** impersonal, else the second person singular, as Apple. "Twój", "Ci", "Ciebie" with a capital. No past forms that name the user's gender: "Dodano", "Masz", "Czy wydarzenie zostało dodane", never "dodałeś/aś".
- **Buttons and menus** in the imperative: "Usuń", "Dodaj notatkę". Questions in titles in the infinitive: "Usunąć nagranie?"
- **States and progress:** "Wczytuję…", "Pobieram…" as Apple; "Podsumowane", "Błąd importu"; "Nie można …", "Nie można było …".
- **Quotation marks** „…”, also around settings and pages in a sentence: „Ustawienia” › „Ogólne”, w „Dziś”. Names of apps without them, inflected: w Przypomnieniach, w Ustawieniach systemowych.
- **Bowl** is inflected: bowl, bowla, w bowlu, bowle, bowli. **Inbox** is Przychodzące, as Apple's Mail names it, plural: do Przychodzących, w Przychodzących, Przychodzące są puste. **Recipe** is przepis (masculine: nowy przepis, wszystkie przepisy, brak przepisów, tego przepisu; the page is Przepisy). Not inflected: to-do (neuter, the same in the plural: 5 otwartych to-do), Triage, Porridge.
- **Names put in** stand after a colon, in „…” or after a noun that carries the case: "Termin: %@", "hasło konta %@", "w bowlu „%@”".
- **Plural:** one, few (2–4, 22–24), many (5–21), other (fractions: genitive singular); the verb and the adjective follow. A pure count may stand after a colon: "Zaznaczone: %lld".

| English | Polish |
|---|---|
| Entry, Note, Meeting, Appointment | wpis, notatka, spotkanie, wydarzenie |
| Transcript and Transcription, Transcribe | transkrypcja, transkrybować |
| Summary, Summarize, Template | podsumowanie, podsumuj, szablon |
| Archive (noun / verb), Unarchive | Archiwum / Archiwizuj, Przywróć z archiwum |
| Me, Others, Speaker %lld | Ja, Inni, Mówca %lld |
| Subtask, Due and Due Date, Overdue | podzadanie, termin, zaległe |
| Done (closes / state) | Gotowe / Wykonane (as in Reminders) |
| File (menu / verb / noun) | Plik / Umieść / plik |
| Edit, View (menu), Window, Help | Edycja (button: Edytuj), Widok, Okno, Pomoc |
| Settings, System Settings, Accessibility | Ustawienia, Ustawienia systemowe, Dostępność |
| Undo, Redo, Retry / Try Again | Cofnij, Przywróć, Ponów / Spróbuj ponownie |
| Save, Keep, Cancel, Discard and Dismiss | Zachowaj, Pozostaw, Anuluj, Odrzuć |
| Keep Audio | Zachowuj audio |
| Merge, Split, Split Off, Share | Złącz, Podziel, Wydziel, Udostępnij |
| Link (noun / verb), Linked From | łącze / powiąż, Łącza z wpisów |
| Show, Hide, Pin, Unpin | Pokaż, Ukryj, Przypnij, Odepnij |
| Reminder, Alert, Hint | przypomnienie, alert, wskazówka |
| Inspector, Rail, Sidebar, Quick Look | Inspektor, Panel, Pasek boczny, Szybki przegląd |
| Recording (noun / activity, settings), Recover | nagranie / nagrywanie, Odzyskaj |
| AI, Enhance, Rewrite, Polishing | AI, Ulepsz, Przeredaguj, Wygładzanie |
| Preset (of Rewrite), Follow-up (question) | własne polecenie, Dopytaj |
| Term (of the vocabulary) | pojęcie ("termin" is the due date) |
| Inbox, Recipe, Recipes, iCloud Sync | Przychodzące, przepis, Przepisy, Synchronizacja iCloud |
| Callout, Divider, Code Block | ramka, linia podziału, blok kodu |
| Came In, None (a value) | Wpłynęło, Brak |
| Account, API Key, App Password, Shortcut | konto, klucz API, hasło aplikacji, skrót |
| Keys: Delete (backspace), Return, Tab, Space, Esc | Usuń, Return, Tab, Spacja, Esc |
