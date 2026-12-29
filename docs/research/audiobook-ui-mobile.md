# Mobile audiobook UI research for Talk to Me

**Reviewed December 28, 2026.** The comparison covers nine iPhone apps using public
help pages, App Store listings, and published UI examples. Account-gated flows,
exact empty-state copy, and live layouts at different text sizes weren’t tested on a device.
Availability and layout can vary by market, title, OS, and release.

## App-by-app observations

### Audible

- Library has sections for audiobooks, podcasts, lists, authors, series, and more.
  Status filters include Not started, In progress, Downloaded, and Finished. Library
  search can be scoped to owned or added titles. [Library guide](https://www.audible.com/help/article/manage-your-library)
- The bottom mini-player returns to the active title. The full player exposes
  play/pause, time skips, chapter selection, speed, and sleep timer. Audible may
  segment a title when chapter metadata is missing. [iPhone VoiceOver walkthrough](https://www.blindios.uk/audio-books/audible) · [Chapter guide](https://www.audible.com/help/article/browse-chapters-and-episodes)
- Acquired catalog titles populate Library. Eligible matching Kindle editions
  also support synced reading and listening. [Library guide](https://www.audible.com/help/article/manage-your-library) · [Read & Listen](https://www.audible.com/ep/read-listen)

### Apple Books

- Home surfaces current books and audio. Library holds purchases and manually
  added items, with Audiobooks and Finished collections. The Library offers
  grid/list and Recent, Title, Author, or Manual order. [Home and tabs](https://support.apple.com/en-gb/guide/iphone/iphc1af7c57/27/ios/27) · [Library layout and sorting](https://support.apple.com/guide/iphone/organize-books-iphab219b91/ios)
- Tapping a cover starts playback. Full screen shows cover, current section,
  scrubber, time skips, speed, sleep timer, AirPlay, and contents. Swipe down
  or tap Close to collapse it. Tap the mini-player to expand. [iPhone player](https://support.apple.com/guide/iphone/listen-to-audiobooks-iphac1971248/ios)
- Books documents MP3 audiobook import on Mac. A tested iPhone transfer route
  uses Finder sync after import. [Mac import](https://support.apple.com/en-ae/guide/books/ibkseed72068/mac) · [Finder workflow](https://sixcolors.com/post/2025/08/apple-makes-it-hard-to-load-audiobooks-purchased-elsewhere/)

### Libby

- The footer has Search, Library, Menu, Shelf, and Tags. Library is the catalog.
  Shelf → Loans is the personal collection and can sort by activity or due date
  and filter by format or lending library. [Navigation](https://help.libbyapp.com/en-us/6011.htm) · [Loan filters](https://help.libbyapp.com/en-us/6096.htm)
- Catalog detail shows description, format, and availability. Borrow adds the
  title to Shelf, where Open Audiobook leads to the player. [Borrowing and opening](https://help.libbyapp.com/en-us/6289.htm)
- Contents in the player jumps to chapter start. The player labels book position,
  percentage, and remaining time separately from chapter elapsed and remaining.
  It pairs visible 15-second buttons with optional cover-drag seeking. [Contents](https://help.libbyapp.com/en-us/6283.htm) · [Progress](https://help.libbyapp.com/en-us/6047.htm) · [Seeking](https://help.libbyapp.com/en-us/6114.htm)

### Storytel

- Save on a title’s details page or start it to add it to Bookshelf. A Downloaded
  tab and a download icon distinguish offline availability. [Bookshelf and offline access](https://support.storytel.com/hc/en-sg/articles/360010374980-Listen-and-read-offline)
- A published Swedish UI example shows a sortable, filterable list with author
  and narrator, a mini-player with book time left, and a full player with chapter
  context. Current help confirms speed and sleep timer. [Illustrated walkthrough](https://lidingo.seniornet.se/wp-content/uploads/sites/175/2025/07/221024-Intressanta-appar-for-dig.pdf#page=23) · [Player help](https://support.storytel.com/hc/en-in/articles/360010485739-Audiobook-Player)

### Spotify Audiobooks

- Saved and unlocked books appear under Your Library → Audiobooks. The title
  page offers a preview and save. Spotify’s general mobile Library documents
  filter, sort, and grid/list controls. [Audiobook access](https://support.spotify.com/us/article/audiobooks-unlock/) · [Library controls](https://support.spotify.com/gd/article/sort-and-filter/)
- The Now Playing bar above navigation expands on tap. The audiobook player
  exposes speed, 15-second skips, and sleep timer. Spotify also shows chapter
  entry from search/title discovery. [Now Playing](https://support.spotify.com/us/article/now-playing/) · [Audiobook controls](https://support.spotify.com/us/article/audiobooks-unlock/) · [Chapter entry](https://newsroom.spotify.com/2023-10-03/audiobooks-included-in-spotify-premium/)
- Local audio uses a setting and a Files folder, then appears under Local Files
  in Your Library. It has a separate entry from catalog audiobooks. [Local audio](https://support.spotify.com/pw/article/local-files/)

### Everand (Scribd)

- Home blends saved titles with recommendations. Saved is the personal library
  with custom lists and format, availability, and download filters. The catalog
  offers Listen or an unlock flow, depending on access. [App navigation](https://support.scribd.com/hc/en-us/articles/210134546-Finding-your-way-around-the-Everand-app) · [Title access](https://support.scribd.com/hc/en-us/articles/47040289862420-Which-books-require-an-unlock)
- The player separates short jumps from chapter skips and offers a scrubber,
  chapter menu, speed, and timer. Chapter availability depends on metadata,
  and listening position syncs across devices. [Player controls](https://support.scribd.com/hc/en-us/articles/47043813405332-Audiobook-playback-features-and-settings) · [Progress sync](https://support.scribd.com/hc/en-us/articles/47044532541076-Reading-on-multiple-devices)

### Chirp

- Purchased titles appear in My Library, a bottom navigation destination
  with a Show filter. Rows distinguish listening percentage from a labeled
  download badge. The chapter menu marks the current chapter In Progress. [Library filters](https://chirpbooks.zendesk.com/hc/en-us/articles/15581345024276-I-placed-an-order-but-I-don-t-see-the-book-in-my-library-Where-can-I-find-my-book) · [Navigation](https://chirpbooks.zendesk.com/hc/en-us/articles/16533947584660-How-do-I-delete-a-book-I-ve-downloaded-for-offline-listening) · [Progress and downloads](https://chirpbooks.zendesk.com/hc/en-us/articles/16531813795092-How-can-I-tell-if-my-book-is-downloaded-for-offline-listening)
- Purchase on the website and listen in the app. The mobile player supports
  chapter navigation, speed, bookmarks, sleep timer, and CarPlay. [Acquisition](https://www.chirpbooks.com/how-to-listen) · [iPhone player features](https://apps.apple.com/us/app/chirp-audiobooks/id1438652819)

### Google Play Books

- Bottom Library → Audiobooks opens purchased titles. The iOS purchase path
  hands off to the web, and the app supports custom shelves. [iOS audiobook flow](https://support.google.com/googleplay/answer/7572879?co=GENIE.Platform%3DiOS&hl=en) · [iPhone features](https://apps.apple.com/us/app/google-play-books-audiobooks/id400989007)
- The player offers Contents, bookmarks, speed, and sleep timer. Cross-device
  resume may land at a nearby natural stopping point. Files → Open with Play
  Books imports EPUB/PDF documents. [Audio playback](https://support.google.com/googleplay/answer/7572879?co=GENIE.Platform%3DiOS&hl=en) · [iPhone player features](https://apps.apple.com/us/app/google-play-books-audiobooks/id400989007) · [Document import](https://support.google.com/googleplay/answer/11012086?co=GENIE.Platform%3DiOS&hl=en)

### Kindle

- Library collects acquired ebooks and supports collections. The reading view
  can play an eligible Audible companion, sync reading/listening position, and
  highlight text in sync. [iPhone listing](https://apps.apple.com/us/app/amazon-kindle-reading-app/id302584613) · [Companion audio](https://www.audible.com/ep/read-listen)
- Assistive Reader is a separate device TTS mode with inline controls, speed,
  and play-from-word on supported books. Send to Kindle takes personal documents
  through the iOS share sheet. [Assistive Reader](https://digprjsurvey.amazon.com/csad/help/node/TqLHvK6eo6O7DJVQoZ) · [Share-sheet import](https://www.aboutamazon.com/news/devices/what-you-can-do-with-a-kindle)

## Patterns across apps

- **Library and resume.** Discovery often has its own tab because these apps sell,
  lend, or recommend books. Apple Books puts current titles in Home, while Libby
  routes listeners through active loans. Apple shows how cover grids and lists
  can coexist. Chirp shows why completion and file availability need distinct labels.
- **Detail and contents.** Catalog detail helps users choose a title or get access.
  Player-side contents helps listeners jump once a title is open. A file-first
  app can make chapters visible on detail before playback and reuse them in the player.
- **Playback hierarchy.** Apple Books and Spotify show how the same session can
  collapse to a bar while browsing. Libby shows why a scrubber’s scope matters.
  Apple’s system Now Playing can expose playback on the Lock Screen, in Control
  Center, and through accessories. [Apple Now Playing](https://developer.apple.com/documentation/nowplaying)
- **Typography and layout.** Apple’s illustrated player emphasizes cover, section,
  and transport in that order. Storytel’s illustrated shelf gives title and
  quieter metadata separate lines. Exact competitor font sizes, compact layouts,
  and empty-state behavior need on-device verification. [Apple player illustration](https://support.apple.com/guide/iphone/listen-to-audiobooks-iphac1971248/ios) · [Storytel example](https://lidingo.seniornet.se/wp-content/uploads/sites/175/2025/07/221024-Intressanta-appar-for-dig.pdf#page=23)

## Recommendations for Talk to Me

1. **Open to Library on both platforms.** Put Continue Listening above the collection
   when a book is in progress, with title, chapter, and book progress. Default to
   recent activity and offer Title and Author sorts and All, In Progress, and
   Finished filters. Start with a list on iPhone, and offer a cover grid where
   space permits. Keep search and sort in Library. Add tabs when another primary
   destination warrants one.
2. **Keep one book detail model.** Show cover, title, author, narrator when known,
   and runtime when available. Use Start Listening for a new book and Resume
   for a saved position. Show named chapters with durations when known, mark the
   current chapter, and give each row an explicit play-from-start action. Use
   track names when those are the available navigation points. Keep a usable
   timeline for a single unsegmented file.
3. **Preserve navigation context.** On Mac, open detail and chapters from Library
   and keep controls in the document/player. On iPhone, push book detail from
   Library and present the player full screen. Closing it returns to the previous
   view and scroll position while playback continues. The mini-player stays above
   the bottom safe area once a session exists and offers title, play/pause, and
   tap-to-expand. Put the same Chapters list one tap away in the player.
4. **Share playback semantics.** Use play/pause and 15-second jumps in both
   document and full player. Label the scrubber’s scope with current chapter,
   elapsed time, and chapter remaining, plus a separate book-progress summary.
   Save book, chapter, and position when pausing or leaving playback. Give speed
   a visible value, expose Voice only for synthesized speech, and display a fixed
   recording’s narrator as metadata. Publish title, artwork, position, and remote
   play/pause and skip to iPhone Now Playing. [Apple Now Playing](https://developer.apple.com/documentation/nowplaying)
5. **Make import the Library action.** Use Add to Library in the toolbar and
   as the first-run empty-state action. Offer the system Files picker and a Files
   share action on iPhone, with File → Add to Library and drag-and-drop on Mac.
   Confirm the new item in Library, retain position on duplicate import, and
   give unsupported files an actionable error. Use Clear Filters for a populated
   Library with no matches. [iOS document picker](https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller) · [Share-sheet precedent](https://www.aboutamazon.com/news/devices/what-you-can-do-with-a-kindle)
6. **Prioritize controls over artwork on compact screens.** Use system text styles
   and Dynamic Type, allow long chapter names to wrap, and keep touch targets at
   least 44 × 44 pt. At larger text sizes, switch the grid to a list and shrink
   cover art so transport and Chapters stay reachable. Provide a visible close
   button alongside swipe-to-collapse, and label the scrubber, current chapter,
   and transport for VoiceOver. Check the smallest supported iPhone with large
   text, long titles, and the mini-player visible. [Apple typography](https://developer.apple.com/design/human-interface-guidelines/typography) · [Apple accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
