# CLAUDE.md

Guidance for Claude Code (claude.ai/code) when working in this repository.

## Data rule

Do not open, read, modify, save over, or close-with-saving a document the owner wrote.

**Tests run against fakes** — in-memory doubles, fixtures, data invented for the test. Never the owner's real Pages documents, and never out of convenience: the suite exists to catch breaking changes and does not need real data to do that.

**Debugging against live data is legitimate, but it is the owner's call, not yours.** Never decide it alone. Ask in chat as an explicit choice they can pick — not a remark inside a longer message — saying exactly what you will run, exactly which live data it would touch, and what it would create, change or delete and whether that is undoable. A yes covers that run only; a wider or different check needs a fresh question.

**Then take the gentlest route that answers it:** read without writing; failing that, create your own disposable document and work on that; failing that, ask the owner to make a throwaway one. A disposable document must be created fresh through `pages_create_document`, never opened from an existing file, and must be discarded in the same session.

**Pages autosaves. "Close without saving" is not enough on its own.** Verified live while building this server: a brand-new document is written into `~/Library/Mobile Documents/com~apple~Pages/Documents/` by Pages itself, on its own schedule, within a couple of seconds of `make new document` — before any explicit save, and closing it afterward with `saving:no` does **not** remove that file. A disposable document handled this way leaves an `Untitled*.pages` file behind in the iCloud Pages folder. After any disposable document, check that folder (and `~/Documents` if iCloud Desktop & Documents is off) for a file matching what you made, and move it to Trash — never assume closing without saving cleaned up after itself.

## What this is

A local MCP server (Swift 6, stdio transport) exposing the macOS Pages app through Apple events. No network, no credential, no cloud API — iCloud is only the sync engine, gated by TCC consent for Automation. Pages must already be running; this server never launches it. **No third-party dependency**: `Package.swift` lists none, and the MCP protocol (JSON-RPC over stdio) is `MCPServer.swift` over Foundation. Adding a package needs the owner's say-so.

**`MCPServer.swift`, `Value.swift`, `ToolStandard.swift` and the tests `MCPProtocolTests.swift` and `ToolStandardTests.swift` are copied unchanged into every one of the owner's MCP servers** (the test files differ only in their `@testable import`). A change to one is made to every copy in the same piece of work; never let a copy drift.

`ToolStandard.swift` holds what every tool here must keep to: the longest result, description and error, the time a call may take, the fixed wording of each notice that says what a result left out (`Notice`), and the guard `MCPServer.swift` passes every result through. A tool bounds its own result and says how to get the rest; the guard only catches the one that forgot.

The App Store lists the app as **"Pages Creator Studio"** — verified to be the same app: `CFBundleIdentifier` is `com.apple.Pages`, Apple-signed, and its scripting dictionary is titled "Pages Terminology" with the standard iWork suites. Treat the two names as one app throughout this repo; the display name is what shows in permission dialogs and System Settings, not the bundle identifier this code keys on.

## Apple technology

Pages ships no framework an external process can use, so everything is an Apple event. [ScriptingBridge](https://developer.apple.com/documentation/scriptingbridge) — `SBApplication`, `SBElementArray`, `SBObject.sendEvent:id:parameters:` — for every read and write; `AEDeterminePermissionToAutomateTarget` ([Apple Events](https://developer.apple.com/documentation/coreservices/apple_events)) to check consent without sending an event; [AppKit](https://developer.apple.com/documentation/appkit) `NSWorkspace`/`NSRunningApplication` to see whether the app is there and running. Consent key: [`NSAppleEventsUsageDescription`](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription).

**One thing Pages needed that Notes did not.** Pages' `body text` is declared in its own dictionary as a "rich text" object, not as plain text — confirmed by generating the real `sdp`-produced header (`sdef "/Applications/Pages Creator Studio.app" | sdp -fh`) and by a standalone Objective-C probe against the running app: declaring the property `NSString *` in a hand-written protocol does **not** coerce it, it still comes back as an opaque `SBObject`. Reading it as text needs the same coercion AppleScript's `as text` performs — a `core`/`getd` Apple event carrying a `keyAERequestedType` parameter of `typeUnicodeText`, sent explicitly with `SBObject`'s public `sendEvent:id:parameters:`. See the comment above `plainText:` in `PagesBridge.m`.

## Scripting Bridge quirks found by live verification, not by reasoning about it

None of these is reachable through `FakePageStore`, and each is worth knowing before
touching `PagesBridge.m`.

**A `filteredArrayUsingPredicate:` result crashes if you read a property off it before
`-get`.** `documentWithIdentifier:ofApplication:` finds a document with `[application.documents
filteredArrayUsingPredicate:...]`. The result's `firstObject` is a lazy "whose" specifier —
its own `-description` prints `whose 'cmpd'{...}`, not a resolved element — and calling
`-id` (or any property) on it directly crashed inside `objc_retain` with `EXC_BAD_ACCESS`.
Reproduced in a standalone single-threaded `main()` with no Swift and no concurrency
involved, ruling out a threading cause before that theory got anywhere. `SBObject.get` —
"forces the current object reference... to be evaluated" — resolves it to a concrete
element first; every property read is reliable after that. The fix is the two lines at the
end of `documentWithIdentifier:ofApplication:`; do not remove them to "simplify" the method.

**`saveIn:as:` and `exportTo:as:` can report success while writing nothing at all.**
Verified twice, independently: redirecting an already-saved document to a new path via the
Objective-C bridge returned with no exception and no `lastError`, left the destination file
absent, and left `document.file` unchanged — and the identical operation via plain
AppleScript (`save d in (POSIX file "...") as Pages format`) threw "AppleEvent handler
failed" for the same document, so this is Pages' own command being unreliable, not a bridge
bug. `PageTools.save` and `PageTools.export` therefore read the destination through
`FileInspector` before and after the write (`requireWritten`): a file must be there, and must
differ from what was there before unless a document with no unsaved changes was saved in
place; a save to a new path must also leave the document's `file` at that path. A failure
is `ToolError.notWritten`. `exportTo:as:` writes nothing for a destination whose extension
the format does not expect, so `PageTools.export` refuses that before anything is sent, from
`ExportFormat.fileExtension`. Do not remove these checks to "trust the framework" — they are
the only thing standing between a caller and a false "saved" receipt.

**A failed Apple event is not an exception and not an error by default.** With
`PagesBridgeEventObserver` as the application's delegate, Scripting Bridge hands each failed
event to `eventDidFail:withError:`, whose return value (nil) becomes the event's result. So
every write clears `observer.lastError`, sends its event and checks it (`succeeded:doing:
error:`), and every call checks `lostError` (permission refused, Pages quit or stopped
answering) before it returns. `plainText:` fails with `PagesBridgeErrorTextUnreadable`
rather than return an empty string, so an append is never built on a body that was not
read.

A related, narrower case: a **never-saved** document's first save to a path can instead
*hang* rather than no-op — one real run took the underlying AppleEvent all the way to its
timeout (Pages' own default, measured at ~120s) before failing. `applicationObservedBy:error:`
sets `application.timeout` to `PagesEventTimeoutSeconds` (30, in ticks of 1/60 s) for exactly
this reason: a stuck call
should fail with a clear message well before it blocks a whole tool call for two minutes.
`pages_close_document` refuses `saving=true` on a never-saved document outright for the same
underlying risk (`PageTools.close` checks first, the bridge again just before the event); `pages_save_document`'s first-save case is only bounded by the timeout, not
closed off, because refusing it outright would remove the tool's main reason to exist.

**A document's own `id` is not stable for the life of its window.** Observed live: the same
open document (same window, same content) returned a different `id` from `pages_list_documents`
after being saved. `ToolError.notFound`'s message says so; do not "fix" a test or a bug
report that assumes an id is a permanent handle the way it would be for a database row.

**A paragraph's font/size/color can be set directly on the indexed specifier — no `-get`
first, unlike the document lookup above.** `richText.paragraphs[i]` from
`[document.bodyText.paragraphs objectAtIndex:i]` is *also* an unresolved specifier by the
same "whose"-style reasoning, but calling `-get` on *this one* eagerly coerces it to its
own plain-text `NSString` (verified live) — a value with no `font`/`size`/`color`
properties at all. Setting those three directly on the unresolved paragraph specifier
works and is correct; resolving first is not the fix here, it is a different bug. See
`applyStyledParagraphs:toDocument:` and the doc comment on `PagesRichTextParagraph`.

**Pages' own named paragraph styles (Title, Heading, Body — the ones in its Format
sidebar, with a dropdown and a "*" marking a local override) are not scriptable by any
name, at all.** A person pointed at the sidebar and asked why `paragraphs`' output wasn't
using it — it wasn't, and re-verified live in response: `set style of paragraph 1 of body
text of d to "Heading"` fails ("Can't set style... to..."), and fails identically even
with a plain built-in constant (`{bold}`) instead of a string, meaning whatever "style"
resolves to is not this at all — it is a leftover generic Cocoa text-run property
(bold/italic/underline flags), unrelated to named paragraph styles, and Pages refuses to
set it to anything regardless. `paragraph style` and `class` are not recognized as
properties at all. `ParagraphStyle`'s font/size/color presets are a *visual*
approximation the owner explicitly chose to keep, fully informed that a paragraph styled
this way will not appear in a Table of Contents and will not respond to a theme change —
see `ParagraphStyle`'s doc comment and the tool descriptions in `ToolCatalog.swift`. The
only other route in would be Accessibility/GUI scripting of the sidebar itself, a last
resort and never a pattern to build on — do not add it without discussing the
architecture change with the owner first.

**Creating anything other than the top-level `document` object is not possible through
Pages' scripting interface, at all.** Verified live: `make new table`, `make new shape`
and `make new placeholder text` all failed identically with "AppleEvent handler failed" —
tried against three different classes and several location variants (`at end of d`, `at
end of tables of d`, `with properties {row count:3, ...}`), all the same failure, and the
identical AppleScript command fails the same way, so this is not an Objective-C bridging
problem. Pages declares `table`/`shape`/`image`/`chart` as elements in its dictionary for
*reading* — `pages_get_document` reports their counts — but the app's own Apple Event handlers
for creating them do not exist. Do not spend more time on "make new table" syntax
variants; the ceiling is real and this project's own live testing already covers it. If
Apple ever ships real support, the entry point would be a new `PagesBridge` method
alongside `applyStyledParagraphs:toDocument:`, not a fix to it.

## Native surface not used

`sdef "/Applications/Pages Creator Studio.app"` is the authority on what is possible here — or generate the real Objective-C header with `sdp -fh` before hand-declaring a new protocol member, and check it against the running app the way the comment at the top of `PagesBridge.m` describes.

- Table, shape, image and chart **creation** — confirmed impossible; see the finding above. Cell values, sort/merge, rotation, opacity and the rest of what the dictionary exposes for objects that already exist are still unwired, but there is no way to create one to test them against, either.
- `set password` / `remove password` — exist in the dictionary. Not exposed: this server refuses password-protected documents outright rather than handle a password as an argument.
- The `TPDocumentBackgroundExportIntent` Shortcuts action (export a closed document to PDF/Word without opening it) — a real capability gap the sdef `export` command can't fill, decoded from `Metadata.appintents/extract.actionsdata` in the app bundle. Not built: it needs a `.shortcut` a person installs by hand (`shortcuts` has no import command). Worth adding later, deliberately, not as an afterthought.
- Application-level `selection` and any window property — reading what the owner has on screen, or moving their windows, is not this server's business.

## Commands

```bash
swift build
swift build -c release
swift test
```

```bash
otool -P .build/release/apple-pages-mcp | grep NSAppleEventsUsageDescription
```

## Architecture

**Apple silicon only, deliberately.** `scripts/pack.sh` builds for arm64 alone — a plain `swift build -c release`, no `--arch` flags — and fails if the binary
holds any other architecture. A universal build doubles the bundle for an architecture
macOS 26 is the last release to support. Do not add an x86_64 slice back.

**How a tool keeps to the tool standard here.** Sizes are constants in `ToolCatalog`, and the schemas, the descriptions and the instructions quote them by interpolation, never as literals. `PageTools.run` refuses an unknown tool and any argument the tool's schema does not list before anything else. `Arguments.int` moves a quantity (`limit`, `offset`, a window) into its range and collects the sentence that says so in `notices`; a value of the wrong type is refused, a flag included, because `saving` read as false would discard changes. `pages_list_documents` sorts the open documents by name and then id, an order it states, and goes through `ToolStandard.page`, which puts the notices and the page's position (`Notice.page`) before the data. `pages_get_document` windows one text with `ToolStandard.window`: the body, or the listing of the pages `first_page` to `last_page`, which `PageTools.get` moves into the document's own page count with `ToolStandard.clamp` once it has been read. Both render through `ToolStandard.fitting`, which halves a page or a window whose text would still be longer than a result may be, so a tool never leans on the guard. An error repeats a caller's text only through `ToolStandard.echo`, and the messages `PagesBridge.m` words repeat none. Every call runs inside `Deadline.run`, which abandons it at `PageTools.defaultTimeout`; the error says a change may still happen when the tool is not marked `readOnlyHint`. `PageStore.fetch` reads only the text a tool shows (`DocumentContent`): the body for `pages_get_document` and `pages_update_document`, a range of pages, or none for the tools that only need to know the document is there, unlocked and saved. A range of pages is read only until it holds `character_offset + max_characters` characters; when that stops it short of the range, the result says the text goes on past the last page read, without a total it does not know. The listing reads only the fields it shows (`DocumentListing`), the template walk that looks for a name also gathers the names an error lists, and availability is checked once a call, in `PageTools.run`. `pages_open_document` gives Pages `PageTools.openWait` to answer, which it does only once a password prompt is answered, and then fails with `ToolError.openUnanswered`. `BoundsTests` holds every bound, notice and length to this.

## Diagnostics

Logs go to stderr through `Diagnostics`, which the host captures (Claude Desktop writes it to `~/Library/Logs/Claude/mcp-server-<name>.log`). stdout is the JSON-RPC stream: never `print`. The API takes no free-form text on purpose. Do not add one, and do not log an argument, a result, an error's `localizedDescription` or an identifier; log a fixed event, the tool name, the error's kind and a duration.
