# CLAUDE.md

## Data rule

- Do not open, read, modify, save over, or close-with-saving a document the owner wrote, and never launch Pages or send it an Apple event while testing.
- Tests run against fakes: in-memory doubles, fixtures, data invented for the test.
- Debugging against live data is the owner's call: ask in chat as an explicit choice, saying exactly what will run, which live data it touches, and what it creates, changes or deletes. A yes covers that run only.
- Take the gentlest route: read without writing; else make a disposable document with `pages_create_document` and discard it in the same session; else ask the owner for a throwaway one.
- Pages autosaves a new document into `~/Library/Mobile Documents/com~apple~Pages/Documents/` within seconds, and closing it with `saving:no` leaves that file. After any disposable document, find the `Untitled*.pages` file it made and move it to the Trash.

## What this is

- A server for the Pages app through Apple events, sent with `NSAppleEventDescriptor` and `AECreateDesc`; there is no Scripting Bridge and no Objective-C.
- The App Store lists the app as "Pages Creator Studio"; its bundle identifier is `com.apple.Pages` and its dictionary is titled "Pages Terminology". The two names are one app.
- `Package.swift` lists no dependency, and `PackageTests` fails if one is added.
- stdout is the JSON-RPC stream: never `print`.

## Code map

- `PagesDictionary.swift` holds every code from `Pages.sdef`; a handler never writes a four-character code.
- `SdefTests` reads `Pages.sdef` and the Standard Suite from the installed app and fails when a code differs, when a property of a class the server drives is neither exposed nor named as left out, or when a record has a field no tool sets; it is skipped where Pages is missing.
- `ScriptEvent`, `Specifier` and `EventValue` model an event, `Descriptors` encodes and decodes it, `PagesConnection` is the seam the tests replace with `FakePagesConnection`, which records the events.
- Every tool returns a `Reply`: its text and the `TouchedObject`s the log records. `PageTools.reply` adds the document's id and name, and a `Label` (class, number, name or text) for a part of it.
- `PagesSession.document(_:expecting:)` finds a document by its position among `id of every document`, reads its name, and refuses a mismatch of `expected_name` before anything changes.
- `PagesSession.send` asks for `id of document N` immediately before each event that changes document N and refuses the write when it is not the id the call was given.
- `PageTools.handle` drops every Pages error text when the call carries a `password`, because Pages can echo what it was given.
- `FileInspector` is the only file access: `stat`, `lstat` and `listxattr`. It never opens, reads or writes a file, and `PackageTests` fails on a call that writes.
- `FinderAlias.swift` follows Finder aliases in `Arguments.path`, before the folder check: an original outside the chosen folders counts as unreadable, and a new file's own name is never followed.
- Unread file attributes are reported as `Not verified`, never guessed.

## Recorded about Pages' behaviour

- A document's `id` is not stable for the life of its window.
- `save` to a new path, and `export` to an extension the format does not take, can write nothing and report success; both tools check the destination before and after.
- A first save can hang for about 120 seconds; every event is bounded by `Configuration.eventTimeout`.
- `open` takes no password, so a protected file blocks on Pages' own dialog.
- `make` needs the event's subject attribute (`subj`) set to the container, the application as a null descriptor included, and no `insh`: without it Pages answers -1700. `PagesSession.make` is the only place that makes anything and counts before and after, because Pages can answer without an error and make nothing. An image is made from the property `file`; `file name` makes none.
- `save` with `in` takes no `as`: with it Pages fails to autosave, shows an alert and leaves the document unable to save.
- A copy of a draft inherits the attribute `com.apple.document.draft`, and a bare `save` of a draft opens the save panel. The server removes the attribute from a copy saved in a chosen folder and refuses a bare save of a marked file it could not clear.
- A new document is renamed by Pages within seconds: "Untitled 6", "Untitled 6.pages", then a title made from its text (Pages shows "Suggested" under the name).
- `delete` of a page or a section is refused with -10000.
- iWork applies the zone's offset of now to every cell date; `CellClock` compensates both ways.

## Native surface not used

- Chart data and type, a shape's fill, cell borders, conditional formatting, comments, named paragraph styles, headers and footers, a table of contents, and creating movies, audio clips and groups: absent from the dictionary.
- `duplicate` and `move`: declared by the Standard Suite, not verified for any iWork class.
- The `TPDocumentBackgroundExportIntent` Shortcuts action needs a `.shortcut` a person installs by hand.

## Sandbox

- Measured on the real Pages (macOS 27.3): with no file entitlement, `save` to a path answered -10000 and `export` error 6, no file appeared, nothing was asked, and Pages was left with a modal alert, "The document could not be autosaved. Your most recent changes might be lost.", with an OK button. With the former access to `/` the same calls worked. Pages can use only a path whose access this server can pass on.
- The entitlements are the App Sandbox, Apple events to `com.apple.Pages`, the folders the person chooses (`files.user-selected.read-write` and `files.bookmarks.app-scope`) and the log folder. No code or entitlement names a folder of the person's: `ChosenFolders` opens the panel, keeps the bookmarks and reopens them.
- Every path given to a tool must be inside a chosen folder, with links resolved (`requireChosenFolder`), and a destination must also be new. Any other path is refused before an event is sent, so Pages is never left with the alert.
- A save in the document's own file is not held to the chosen folders. Measured with the sandboxed signature: `stat` and `listxattr` answer outside them too, so the check before and after still works. That Pages saves such a document in place: not verified.
