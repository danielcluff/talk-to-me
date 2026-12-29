# Talk to Me Library and player

Open to the local collection and make it easy to return to a specific passage. Use three unequal panes with a persistent sidebar, a collection browser, and one book detail with Contents. Playback handles the wider speech queue. Settings holds defaults and setup.

This design draws on Audible’s searchable rows, Apple Books’ Continue shelf and compact transport, Libby’s distinct chapter and book positions, and Spotify’s title-first contents page. On iPhone, use the same collection and document structure with a full-screen player over the navigation stack. See the [desktop research](research/audiobook-ui-desktop.md), [mobile research](research/audiobook-ui-mobile.md), and [iOS plan](IOS_PLAN.md).

## Desktop views

| View | Primary task | Layout and behavior |
| --- | --- | --- |
| Sidebar | Navigate and control the active session | Put playback immediately under the Talk to Me heading. Use icon controls for 15 seconds back, play/pause, and 15 seconds forward. Center the active title and author, and scroll long titles inside their bounds unless Reduce Motion is enabled. Show the current position when available. **Open Playing Book** returns to the active book. Follow with Library, Favorites, and Recent, then anchor Settings at the bottom. The menu bar still opens the full Playback view for queue management. |
| Library browser | Find and select a document | Put a plus button for **Add to Library**, search, status filters, and sort above the scrollable list. Sort options open over the result rows. A row selects the document and highlights it in place. |
| Book detail | Understand the saved position and pick a chapter | Slide the selected book up a short distance as it fades in. Show the title, metadata, book position, chapter position, listening action, and Contents. At narrow widths, **‹ Browse** returns to the hidden collection. Put a hollow star for Add Favorite and a filled star for Remove Favorite inside the book card. Keep library removal after Contents. |
| Library overview | Surface useful books before a selection | Use the detail pane for Continue Listening and Recently Added. Offer direct Continue from the shelf and open a book by selecting it. |
| Playback | Manage app, clipboard, and agent speech | Keep the full-window view and its back arrow. Show live status, transport, and job progress ahead of clipboard, selection, file, and typed-text actions. Keep queued-job controls and pending briefing questions visible. Opening a file here reads it once. Use the Library picker or window drop to save it. |
| Settings | Set defaults and manage integrations | Retain the full-window sidebar and **‹ Library**. General and Voices hold speed and voice defaults. Models holds installation and recovery. Shortcuts lists window bindings and configurable global shortcuts. Sources, Briefing, Dictionary, History, Permissions, and About retain their existing roles. |

The main window opens to Library for a configured installation and retains the existing first-run voice setup. Navigating between views leaves the audio session running. Hold the query, filter, and sort in window state. The browser and detail scroll independently. At narrow widths, retain the sidebar and use the remaining pane for either the collection or the selected book. **‹ Browse** brings back the list. Verify scroll restoration at narrow widths during the next desktop interaction pass.

### Collection and import

- Search title and author as the listener types, using a case-insensitive substring match on the trimmed query. Use **All**, **In Progress**, and **Finished** as a single status filter. An unfinished book with a saved sentence position is in progress. The host’s finished flag drives completion.
- Default to **Last Played**. Record the date when the Library play request queues successfully. Use original import order for dates that tie and for entries without a date. **Recently Added** uses the original import order. **Title** compares lowercase titles.
- The overview shows up to three unfinished titles with saved positions under **Continue Listening** and up to five titles under **Recently Added**. **Favorites** shows saved favorites. **Recent** shows played books ordered by most recent play, including older entries with saved progress. Favorites survive re-import.
- When the collection is empty, offer **Add to Library…** and say “Drop DRM-free EPUB, Markdown, or plain text files anywhere in this window.” When filtering leaves no matches, preserve the controls and offer **Clear Search** or **Clear Filters**. Show the document count above the results.
- Keep Finder file drop active across the main window. Show a drop banner for a file drag and validate on import. The picker and drop use the same host route for every file in the batch. Confirm additions and updates, and show filenames with their failure reasons in a bounded, dismissible results card. Keep the current view when a session is playing or paused. When idle, open the last successful import. Re-importing the same desktop source path keeps the item ID and saved position, capped at the new length.

### Document and transport

- Use **Start Listening** initially, **Continue Listening** at a saved position, and **Listen Again** after completion. For the active book, show Pause or Resume, Stop, and Start Over. Resume of a paused job uses the existing transport. A fresh Continue starts one sentence before the last sentence begun, bounded by the selected chapter’s start for a chapter Continue.
- Label **Book position** with sentence counts, percentage, and state. Label **Chapter position** with its title and sentence index. Mark the **Current chapter** or **Saved chapter** in Contents. The saved position updates as sentences begin and can remain ahead while the listener hears the context rewind. The whole-book finished flag records successful completion.
- List chapters in source order. Offer **Continue** for a partial chapter, **Replay** at or before the saved boundary, and **Play from Here** for subsequent chapters. Replay and Play from Here start at the chapter boundary. All three desktop chapter actions read through the rest of the book. A jump can move past unheard chapters, so only use the position to describe where listening will resume.
- Use a read-only progress bar and sentence counts. The 15-second jumps use synthesized sample lengths and account for pauses between sentences. A forward jump can wait for narration to synthesize. Add a seekable timeline when the host exposes an absolute playhead. Add time labels when duration is available, labeling estimates where used. Put session Speed and Voice by the transport once their effect on generated audio and their relationship to defaults are defined.

### Layout and keyboard

Build with Blood’s native rows, columns, text, fields, buttons, segments, selects, progress indicators, and scrolling. Use the shared neutral charcoal palette in [ui_theme.blood](../blood/src/ui_theme.blood), with a rich blue for active controls and selection. Keep semantic warning and error colors distinct. Use 24–26 pt titles, 15–16 pt section headings and row titles, and roughly 13 pt metadata. Use 16–28 pt content gutters, 8–12 pt control gaps, and about 24 pt between major groups where space permits. Aim for rows at least 48 pt tall. Let detail titles and chapter names wrap. Use the format label while cover extraction is pending. Group the collection as a continuous list with dividers.

Keep visible text alongside visual progress. Use kit focus rings and text-field editing. Use approximately 223 pt for the left sidebar, 300 pt for the browser, and the remaining width for details at full size. The narrow sidebar uses approximately 182 pt. Keep search and status filters on separate rows. Test long titles and focus at narrow widths before choosing a minimum window size or collapsing Contents.

| Window shortcut | Action |
| --- | --- |
| ⌘1 | Open the Library collection |
| ⌘F | Open Library and focus search when documents are available |
| ⌘O | Add to Library |
| ⌘, | Open Settings |
| Tab / Shift-Tab, Return or Space on a focused button | Move through toolkit controls and activate a button |

Keep existing global shortcuts configurable. In the next keyboard pass, surface the bindings in menus, add arrow and Return navigation for Library rows, and add a Contents shortcut and player-only sentence and chapter keys after checking focus routing. Preserve Space for typing and focused button activation. Test VoiceOver reading order and labels for title, position, and chapter state.

## iPhone

Open to a searchable Library list with Continue Listening above the collection. Push book detail onto the navigation stack. Reuse the title, author or source metadata, position, primary listen action, and Contents. A saved article uses headings or sections where available. Accept Files imports and shares through the inbox flow in the [iOS plan](IOS_PLAN.md). Confirm imports and preserve the position when reopening the same edition.

Keep a mini-player above the bottom safe area while a session exists. Show title, play/pause, and an action to expand the full-screen player. A visible Close button returns to the same detail or collection position while audio continues. Show the current chapter and its position above the transport, a separate book-progress summary, and a one-tap Contents action. Reuse the chapter and resume semantics. Show the selected listening range when iOS is preparing or playing a bounded range.

Use Dynamic Type, wrapping chapter titles, 44 pt touch targets, and VoiceOver labels. Shrink artwork and let metadata scroll at large type so transport and Contents stay reachable. Apply Voice to generated speech and expose real duration and time jumps when prepared audio or a reliable timeline exists. Map the audio playhead to durable text anchors and publish remote controls through system Now Playing. Follow the iPhone plan’s Stream/Prepare decision and verify listening through the last sentence with the screen locked.

## Implementation order and acceptance

1. **Desktop browsing and progress.** Sort a projection of the host’s library records and key rows by document ID. Add a defaulted last-played field to persistence and the list API. Keep import and playback on the existing host routes. Deliver search, status filters, sort, the three-item shelf, import feedback, labeled progress, the sidebar transport, and main-window shortcut bindings in Blood.
2. **Desktop interaction validation.** Use a disposable profile with a multi-chapter EPUB, Markdown, plain prose, and an unsupported file. Import a mixed batch during active and paused playback. Check per-file feedback, continuity, chapter Continue and Replay, book Continue with context rewind, and position after re-import. With a large collection, verify search by title and author, sort and filter combinations, keyboard focus, long titles, scroll restoration, VoiceOver, and transport at narrow widths.
3. **Player depth and mobile mapping.** Add the absolute live playhead before interactive seeking or chapter jumps. Use it to display the chapter actually playing when replaying earlier context. Prove the iOS importer, reader, and prepared playback gates from the iOS plan, then compare both clients with the same book, chapter, and saved sentence. Evaluate a cover grid, author sort, bookmarks, sleep timer, and system playback controls after the core listening path is validated.
