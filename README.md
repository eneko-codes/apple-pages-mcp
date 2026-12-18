<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="apple-pages-mcp icon">
</p>

# apple-pages-mcp

A local MCP server, written in Swift, that gives [Claude](https://claude.ai) access to the [Pages](https://www.apple.com/pages/) app on this Mac: reading and editing documents, text, items and tables, and exporting, protecting and printing them, through Apple events.

Pages has no framework a separate process can use, so this server drives Pages itself. The app shows as "Pages Creator Studio" in permission dialogs and System Settings; its bundle identifier, scripting dictionary and everything this server talks to are those of Pages.

Not affiliated with or endorsed by Apple Inc.

## Tools

Every result says which document it acted on, by its name beside its id, and what part of it (a section, page, item, table or text element by its class, number and, where Pages gives one, its name or text). A tool that closes, saves, deletes, clears, replaces a body, sets or removes a password or prints takes the document's name as `expected_name` and does nothing when it differs. Tools that discard or overwrite also need `confirm=true`, except ordinary edits that can be read first and set back: one text element, one item, the formatting of cells, a row's height or a column's width.

| Tool | What it does |
|---|---|
| `pages_status` | Checks whether Pages is installed and running and whether macOS lets this server control it, without showing a permission dialog, and, when it does, reads Pages' name, version and whether it is the frontmost application. |
| `pages_list_documents` | Lists the documents open in Pages, through its document elements. A file that is not open is not listed. |
| `pages_get_document` | Reads one open document's properties, the count of each kind of element it holds, and its text as plain text: the body text, the body text of one section, or the text of a range of pages. |
| `pages_list_templates` | Lists the templates Pages offers for new documents, through its template elements. |
| `pages_create_document` | Makes a new document in Pages: blank when neither 'template' nor 'templateFile' is given, otherwise from the template or the template file. Pages names it by itself and may rename it within seconds (seen: "Untitled 6", then "Untitled 6.pages", then a title made from its text, which Pages shows as "Suggested"), so read the name again with pages_list_documents before using it as expected_name. Pages saves a new document into iCloud Drive by itself within seconds (in ~/Library/Mobile Documents/com~apple~Pages/Documents), whether or not it is ever saved through this server, and nothing here can delete that file; file is null until it has. |
| `pages_open_document` | Opens the Pages file at 'path' as a document in Pages. A password-protected file makes Pages show its own prompt, which this server cannot answer; the call waits 45 seconds for someone to answer it. |
| `pages_update_document` | Sets, on one open document, any of: facingPages; bodyText, which replaces the whole body text of the document, of the section or of the page given, discards the formatting of what was there and is not kept by this server (Pages offers no way to add to a body text, so the whole text is replaced); selection, which replaces the items selected in Pages. |
| `pages_save_document` | Saves one open document: in its own file, which it overwrites (a document Pages already holds elsewhere, such as in iCloud Drive, is saved in place by Pages; not verified), or, with 'path', in a new file at 'path', which must be in ~/Downloads, end in .pages and sit in a folder that exists (this server makes none). A file written at 'path' is checked afterwards, and the unsaved-draft mark macOS puts on a copy of a never-saved document is removed so that a later plain save works. The document's own file stays where it was, except for a document no file holds yet, which moves to 'path'. If Pages itself fails to write, it may show an alert ("The document could not be autosaved") that someone has to dismiss. |
| `pages_close_document` | Closes one open document in Pages, discarding its unsaved changes unless 'saving' is yes. |
| `pages_export_document` | Exports one open document to a new file in the format given, with the options given, and checks afterwards that the file landed. The document itself is not changed. A password is only requested of Pages: this server does not open the exported file, so that it is protected is not verified. |
| `pages_set_password` | Sets a password on one open document that has none, so that opening it asks for it. With savingInKeychain Pages also keeps the password in the user's keychain. A password lost cannot be recovered here. |
| `pages_remove_password` | Removes the password from one open document, which leaves it unprotected. |
| `pages_print_document` | Prints one open document with the settings given. With printDialog false it goes to the printer the settings name, or to Pages' default one, at requestedPrintTime when given and otherwise at once; a print job cannot be recalled from here, and a fax number sends it by fax. |
| `pages_list_text` | Lists the paragraphs, words, characters or placeholder texts of a body text, or of the object text of a shape or text item, with each one's font, size and color. |
| `pages_update_text` | Changes one paragraph, word, character or placeholder text of an open document. 'text' replaces the element's whole text, exactly as given (a paragraph keeps its own line break, so one in 'text' adds another); without 'text' the text is left as it is. 'font', 'size' and 'color' each set that one property of the element; one left out stays as it is. 'tag' sets a placeholder text's tag. Give any of them: text alone, or font, size or color alone, are both valid. This server keeps no copy of the old values. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_delete_text` | Deletes one paragraph, word or character from a text; the page that holds it stays, even when it becomes empty. Pages refuses to delete a page or a section from a script (error -10000, seen in every document tried; the reason is not given), so no tool deletes one. This server keeps no copy of it. |
| `pages_create_page` | Makes a new page at the end of the document's pages. |
| `pages_create_section` | Makes a new section at the end of the document's sections. |
| `pages_list_items` | Lists the shapes, text items, lines, tables, charts, images, movies, audio clips and groups in a document, a section or a page. |
| `pages_get_item` | Reads every property Pages defines for the class of one item. |
| `pages_create_item` | Makes a shape, text item, line, table, chart or image at the end of the items of one page, with the properties given. Movies, audio clips and groups cannot be made. |
| `pages_update_item` | Sets the properties given on one item; a property left out stays as it is. Which exist depends on its class. This server keeps no copy of the old values. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_delete_item` | Deletes one item (a shape, text item, line, table, chart, image, movie, audio clip or group) from a document, section or page. It does not delete a page or a section. Pages refuses to delete a page or a section from a script (error -10000, seen in every document tried; the reason is not given), so no tool deletes one. This server keeps no copy of it. |
| `pages_get_table` | Reads one table's properties. |
| `pages_update_table` | Sets the properties given on one table. Lowering rowCount or columnCount discards the rows or columns removed with their cells. This server keeps no copy of them. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_read_range` | Reads the cells of a range one by one, one Apple event per property of each cell. |
| `pages_write_range` | Sets the value of each cell of a range, then reads each cell back, one Apple event each, each preceded by a check that the document is still the one asked for. What a cell held is replaced and this server keeps no copy of it. A text beginning with = is a formula. Pages reads a text that looks like a number as one, so "00123" becomes 123, unless the cell's format is already text; it stores true as 1 and false as 0. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_format_range` | Sets the formatting properties given on every cell of a range, replacing the earlier formatting. |
| `pages_clear_range` | Clears the contents, formatting and style of every cell of a range; the cells stay in the table. This server keeps no copy of them. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_merge_range` | Merges the cells of a range into one, which drops the contents of all but one of them. This server keeps no copy of them. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_unmerge_range` | Unmerges every merged cell in a range. |
| `pages_sort_table` | Sorts the rows of a table, or the given rows of it, by one column, which is a letter or a number. With every row (no 'inRows') and one header row, the header row stayed in place (seen); with more header rows, or with 'inRows', it is not verified, so pass 'inRows' from the first row below the headers. The order the rows had is not kept by this server. It replaces or discards content, so it needs expected_name (the document's name) and confirm=true. |
| `pages_create_row_or_column` | Makes a row or a column in a table: at the end, or next to the row or column 'index'. |
| `pages_update_row_or_column` | Sets the height of a row or the width of a column. The old size is not kept. |
| `pages_delete_row_or_column` | Deletes one row or column of a table with its cells. This server keeps no copy of them. |
| `pages_list_windows` | Lists Pages' windows, through its window elements. |
| `pages_update_window` | Sets the properties given on one of Pages' windows. This moves what is on the user's screen. |

## What it can reach

- Pages, through Apple events: the first call that needs it makes macOS ask "apple-pages-mcp wants to control Pages Creator Studio". If it is missed or denied, enable it under System Settings → Privacy & Security → Automation → apple-pages-mcp. No permission is asked for at start-up or by `pages_status`.
- Files: Pages opens, saves and exports the files itself, in its own sandbox, and can use only a path whose access this server passes on. The server holds read and write access to `~/Downloads` (saving and exporting to a new file there) and read access to `~/Desktop`, `~/Documents` and `~/Code` (opening, template files, images). It never reads a file's content; it looks at a path before and after (whether something is there, its size, modification time and identity) and removes the unsaved-draft mark from a copy saved in `~/Downloads`. macOS asks for access to Desktop, Documents and Downloads the first time.
- Its own log folder, `~/Library/Logs/codes.eneko.mcp/`.
- No network, and no other application.

## Log

Every call is logged, reads included, in `~/Library/Logs/codes.eneko.mcp/apple-pages-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect and the kind of object, the name and identifier of each object it touched (document names and ids, cut to 60 characters), how many there were, the outcome, the kind of error and the duration. A call that deletes, sends or runs is written once before it acts and once after. A line never holds the text of a document, a search text, a result, a password or the value of any other argument.

## Install

### Requirements

- macOS 27 or later, with Pages installed
- Swift 6.0+ and Xcode 27.2 to build
- A code-signing identity of your own, so that the permission survives a rebuild

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. Run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it, checks the sandbox and the tools, and writes `dist/apple-pages-mcp.mcpb`. Set `MCPB_SIGN_IDENTITY` to the name or hash of a signing certificate; without it the binary is signed ad hoc and macOS asks for permission again after every rebuild. The extension's icon is taken from the installed Pages when the package is built and is not kept in the repository; where Pages is missing, the drawing in `Resources/icon.png` stands in.

Open `dist/apple-pages-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Development

```bash
swift build --build-tests
swift test
```

The tests run against an in-memory fake: no test sends an Apple event or touches a document. `SdefTests` reads `Pages.sdef` from the installed app and fails when a code in `PagesDictionary.swift` differs from it; it is skipped on a machine without Pages.

## Known limits

- Run against the real Pages (macOS 27.3, invented documents): creating a blank document, replacing its body text, making a table, writing and reading back cells, sorting by a letter (with one header row and every row, the header row stayed in place), the size and color of a paragraph (a color reads back slightly changed by the color profile), one paragraph by index, listing, closing without saving. Also, earlier, templates, sections, pages, shapes, charts, images, passwords, opening, and exporting to PDF, Word and plain text.
- Saving and exporting to a path failed (-10000 on save, error 6 on export, an alert "The document could not be autosaved" left in Pages) when this server held no file access. Pages can use only a path whose access this server can pass on, so saving and exporting go to `~/Downloads` and opening takes `~/Desktop`, `~/Documents`, `~/Downloads` and `~/Code`; any other destination is refused before Pages is asked.
- Pages renames a document it made by itself within seconds ("Untitled 6", "Untitled 6.pages", then a title made from its text); `expected_name` ignores a trailing `.pages` and the mismatch error gives the present name.
- Not run against Pages since the folder entitlements: saving and exporting to `~/Downloads`, removing the draft mark there, EPUB, RTF and Pages '09 exports, a template file, printing, windows, movies and audio, placeholder texts, closing with `savingIn`, whether an export's password is applied, header rows with `inRows`, and whether Pages' own Undo reverses a change made by Apple events.
- Not verified: that a document Pages already holds elsewhere (iCloud Drive) is saved in place, what becomes of the iCloud Drive file of a new document saved at a path, and whether macOS asks this server for access to Desktop, Documents or Downloads when it looks at a path there.
- Creating a shape, text item, line, table, chart or image is a `make` at the end of that class's elements on a page, the route the dictionary documents; Pages' handler is reached only through a page, which is why `pages_create_item` asks for a `page`. Movies, audio clips and groups cannot be made.
- Pages refuses to delete a page or a section from a script (error -10000), so there is no tool for it.
- A document made here is a draft until it is saved at a path: Pages keeps it in iCloud Drive and renames it after its content, and closing it without saving does not remove that file.
- A document's `id` can change while it stays open, right after a save for one. Call `pages_list_documents` again before taking a "no open document has the id" error to mean the document closed.
- Pages can report a save or an export done while writing nothing. Both tools check that the file landed.
- Opening a password-protected file, or saving or closing a never-saved document, can make Pages show its own dialog and wait for someone at the keyboard. `pages_open_document` waits 45 seconds.
- `pages_update_text` replaces an element exactly as given. Whether a paragraph's own line break is part of the element Pages replaces is not verified, so give the paragraph's text its line break to keep it apart from the next one.
- A new body text replaces the whole text and Pages offers no way to add to it: to add, read the text, then send it all back with the addition, which drops the formatting it had.
- Reading or writing a range is one Apple event per cell property, so a call is bounded by the number of cells and by a time budget that ends it with a notice saying where to continue.
- Not in Pages' dictionary, so no tool: named paragraph styles, bold and italic other than through the font name, headers and footers, a table of contents, chart data or type, cell borders, conditional formatting, comments and a shape's fill.

## Licence

MIT
