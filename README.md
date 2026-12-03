<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-pages-mcp icon">
</p>

# apple-pages-mcp

A local MCP server, written in Swift, that gives [Claude](https://claude.ai) access to the [Pages](https://www.apple.com/pages/) app on this Mac — reading, creating, editing and exporting documents through Apple events.

Pages has no framework a separate process can use, so this server drives Pages.app itself. The App Store now lists the app as **"Pages Creator Studio"**; that is a display-name change Apple made, not a different app — its bundle identifier, scripting dictionary and everything this server talks to are unchanged.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `pages_status` | Checks whether Pages is running and whether this server may automate it. It touches no document. |
| `pages_list_documents` | Lists the documents that are open in Pages. A file that is not open is not listed: Pages has no library to ask. |
| `pages_get_document` | Reads one open document as plain text: Pages has no scriptable form of its formatting. With 'first_page' and 'last_page' (numbered from 1, both included; one alone runs to the end of the document) it reads those pages in place of the body, at one more Apple event for each page. A page number past the last page is moved to it. |
| `pages_create_document` | Creates a new, unsaved document in Pages, optionally from a named template, with a first body given as 'body' (plain text) or as 'paragraphs' (styled: headings, quotes). Pages saves a new document into iCloud Drive by itself within seconds, whether or not pages_save_document is ever called, and this server cannot delete that file. |
| `pages_open_document` | Opens the Pages document at 'path'. On a password-protected file Pages shows its own prompt and the call blocks until someone answers it in the Pages window: the password cannot be given through this server, and the prompt cannot be foreseen. It waits up to 45 seconds for that answer, then fails and says so; the prompt stays open in Pages. |
| `pages_update_document` | Changes the body of one open document, as the required 'mode' says: append adds the text to the end exactly as given, with no newline of its own, and keeps what is there; replace discards the whole body and writes the text in its place, which this server cannot undo. The text is given as 'body' (plain) or as 'paragraphs' (styled), exactly one of them. |
| `pages_save_document` | Saves one open document: to where it already lives or, with 'path', to that path in Pages' own format, overwriting a file that is there. Afterwards it checks that the file exists, because Pages can report success on a new path while writing nothing. |
| `pages_close_document` | Closes one open document and discards its unsaved changes, unless 'saving' is true, which saves it first. |
| `pages_export_document` | Exports one open document to the file 'to' in 'format', and checks afterwards that the file exists. 'to' must end in the extension Pages expects for the format, or Pages writes no file and reports no error: pdf .pdf, word .docx, epub .epub, rtf .rtf, plain_text .txt, pages09 .pages. |

## Install

### Requirements

- macOS 15 or later, with Pages installed
- Swift 6.0+ / Xcode 26 to build
- A stable code-signing identity if you want an Automation grant to survive a rebuild — ad-hoc signing works, but every rebuild becomes a "new" program to TCC and you re-approve it each time (see Signing)

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-pages-mcp.mcpb`. Then open `dist/apple-pages-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permission

The first time a tool actually calls Pages, macOS shows an Automation dialog: *"apple-pages-mcp" wants to control "Pages Creator Studio"*. Approve it. If you miss it or deny it, grant it by hand in:

```
System Settings → Privacy & Security → Automation → apple-pages-mcp → enable Pages
```

## Known limits

- No library or search — only documents already open, or opened by path.
- No tool lists the installed templates. `pages_create_document` with a name Pages does not have answers with the closest eight and a count of the others; the template chooser in Pages shows them all.
- A window or a page range is a new reading of the document each time. If the document is edited between two calls, the second window is cut from the new text.
- No markup access — `pages_get_document` is plain text only, with no formatted alternative.
- `pages_update_document` writes the whole body back as plain text in both modes: append reads the body, adds the new text and writes the result, so any formatting the body had (fonts, sizes, colours, styled paragraphs) is lost. Pages' dictionary declares a generic `make` on rich text, but whether it can insert text at the end of a body without a paragraph break of its own is not verified, so it is not used.
- No table, shape, image or chart creation — confirmed impossible, not merely unimplemented. Live-tested: `make new table`, `make new shape` and `make new placeholder text` all fail identically with "AppleEvent handler failed", via both the Objective-C bridge and plain AppleScript, across several location/property variants. Pages declares these as elements for *reading* — `pages_get_document` reports their counts — but ships no working "make" handler for any of them. No editing of ones that already exist, either.
- No password handling of any kind — a locked document is refused, not decrypted.
- Opening a password-protected file, or saving/closing a never-saved document, can make Pages show its own blocking dialog. `pages_open_document` waits up to 45 seconds for someone to answer the password prompt, then fails and says so. `pages_close_document` refuses `saving=true` on a never-saved document outright; the same risk exists for `pages_save_document`'s first save of a brand-new document and is not fully closed off, only bounded — every other Apple event this server sends has a 30-second timeout (Pages' own default is closer to two minutes), and every call a 60-second deadline, so a stuck call fails with a clear error instead of hanging the whole way there.
- `pages_save_document` to a new path is unreliable for a document that already has one: Pages can report success while writing nothing. The tool checks that a file is there and changed, and that the document now lives at that path, and fails when it did not; `pages_export_document` (format `pages09`) is the dependable way to put a copy at a new path.
- The exact boundary of Pages' own export sandbox is not mapped — plain `/tmp` and a fresh home-directory folder both work, wider than Desktop/Documents/Downloads. `pages_export_document` verifies the file actually landed rather than trusting Pages' own report, so a real restriction still surfaces as an error.
- A document's `id` is not guaranteed stable for the life of the window: it has been seen to change right after a save. Call `pages_list_documents` again before taking a "no open document has the id" error to mean the document closed.

## Development

```bash
swift build
swift test
```

The tests run entirely against an in-memory fake — no test here sends an Apple event or touches a real document. That fake cannot reach what only real Pages does, such as the crash on an unresolved "whose" specifier (see `PagesBridge.m`'s `documentWithIdentifier:ofApplication:`) or the silent no-op in Pages' own `save`/`export` commands. `verification.md` is the script for checking those by hand against real Pages.

## Licence

MIT
