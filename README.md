<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="apple-pages-mcp icon">
</p>

# apple-pages-mcp

A local MCP server, written in Swift, that gives [Claude](https://claude.ai) access to the [Pages](https://www.apple.com/pages/) app on this Mac: reading and editing documents, text, items and tables, and exporting, protecting and printing them, through Apple events.

Pages has no framework a separate process can use, so this server drives Pages itself. The app shows as "Pages Creator Studio" in permission dialogs and System Settings; its bundle identifier, scripting dictionary and everything this server talks to are those of Pages.

Not affiliated with or endorsed by Apple Inc.

## Tools

Every result says which document it acted on, by its name beside its id, and what part of it (a section, page, item, table or text element by its class, number and, where Pages gives one, its name or text). A tool that closes, saves, deletes, clears, replaces a body, sets or removes a password or prints takes the document's name as `expected_name` and does nothing when it differs. Tools that discard or overwrite also need `confirm=true`, except ordinary edits that can be read first and set back: one text element, one item, the formatting of cells, a row's height or a column's width. `pages_update_table` takes neither and refuses to lower `rowCount` or `columnCount`: `pages_delete_row_or_column` deletes rows and columns.

| Tool | What it does |
|---|---|
| `pages_status` | Checks whether Pages is installed, running and controllable by this server, and shows the chosen folders. |
| `pages_choose_folder` | Opens the macOS folder panel, where the person picks the folders this server may use. |
| `pages_list_documents` | Lists the documents open in Pages. |
| `pages_get_document` | Reads an open document's properties, element counts and text, whole or by section or page range. |
| `pages_list_templates` | Lists the templates Pages offers for new documents. |
| `pages_create_document` | Creates a new document in Pages, blank or from a template or a template file. |
| `pages_open_document` | Opens a Pages file as a document in Pages. |
| `pages_update_document` | Changes an open document's facing pages, body text or selection. |
| `pages_save_document` | Saves one open document in its own file, or in a new file in a chosen folder. |
| `pages_close_document` | Closes one open document in Pages, saving or discarding its unsaved changes. |
| `pages_export_document` | Exports one open document to a new file as PDF, Word, EPUB, plain text or rich text. |
| `pages_set_password` | Sets a password on one open document. |
| `pages_remove_password` | Removes the password from one open document. |
| `pages_print_document` | Prints one open document on a printer, or sends it by fax. |
| `pages_list_text` | Lists the paragraphs, words, characters or placeholder texts of a text with their font, size and color. |
| `pages_update_text` | Changes the text, font, size, color or tag of one paragraph, word, character or placeholder text. |
| `pages_delete_text` | Deletes one paragraph, word or character from a text. |
| `pages_create_page` | Adds a page at the end of a document. |
| `pages_create_section` | Adds a section at the end of a document. |
| `pages_list_items` | Lists the shapes, text items, lines, tables, charts, images, movies, audio clips and groups of a document, section or page. |
| `pages_get_item` | Reads the properties of one item. |
| `pages_create_item` | Adds a shape, text item, line, table, chart or image to a page. |
| `pages_update_item` | Changes the properties of one item. |
| `pages_delete_item` | Deletes one item from a document, section or page. |
| `pages_get_table` | Reads the properties of one table. |
| `pages_update_table` | Changes the name, size, header and footer counts or selection of a table. |
| `pages_read_range` | Reads the values, formulas or formatting of the cells of a range in a table. |
| `pages_write_range` | Writes values or formulas into the cells of a range in a table. |
| `pages_format_range` | Sets the font, format, alignment and colors of the cells of a range. |
| `pages_clear_range` | Clears the contents, formatting and style of the cells of a range. |
| `pages_merge_range` | Merges the cells of a range into one. |
| `pages_unmerge_range` | Unmerges the merged cells in a range. |
| `pages_sort_table` | Sorts the rows of a table by one column. |
| `pages_create_row_or_column` | Adds a row or a column to a table. |
| `pages_update_row_or_column` | Sets the height of a row or the width of a column. |
| `pages_delete_row_or_column` | Deletes one row or column of a table with its cells. |
| `pages_list_windows` | Lists Pages' windows, front to back. |
| `pages_update_window` | Changes the position, size or state of one of Pages' windows. |

## What it can reach

- Pages, through Apple events: the first call that needs it makes macOS ask "apple-pages-mcp wants to control Pages Creator Studio". If it is missed or denied, enable it under System Settings → Privacy & Security → Automation → apple-pages-mcp. No permission is asked for at start-up or by `pages_status`.
- Files: Pages opens, saves and exports the files itself, in its own sandbox, and can use only a path whose access this server passes on. It reaches only the folders you choose, in the macOS folder panel that `pages_choose_folder` opens; no folder is written into its code or its entitlements. A chosen folder is open to the server with everything inside it, for reading and for new files, so choose the narrowest one that holds what you need. The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-pages-mcp/Data/Library/Application Support` and restart Claude. They serve for saving to a new file, exporting, opening, template files, and image, movie and audio files. A call for a file outside the chosen folders (links and `..` resolved) is refused before an event is sent, and says to call `pages_choose_folder`, which opens the panel at that file's folder. A document that Pages already has open is saved in its own file wherever that is. The server never reads a file's content; it looks at a path before and after (whether something is there, its size, modification time and identity) and removes the unsaved-draft mark from a copy saved in a chosen folder. A Finder alias in a path is followed to its original, which has to be in a chosen folder too, and the result says so; an alias where a new file would go is not followed.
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
- Saving and exporting to a path failed (-10000 on save, error 6 on export, an alert "The document could not be autosaved" left in Pages) when this server held no file access. Pages can use only a path whose access this server can pass on, so any path outside the chosen folders is refused before Pages is asked.
- Pages renames a document it made by itself within seconds ("Untitled 6", "Untitled 6.pages", then a title made from its text); `expected_name` ignores a trailing `.pages` and the mismatch error gives the present name.
- Not run against Pages with a chosen folder: opening, saving and exporting there, removing the draft mark there, EPUB, RTF and Pages '09 exports, a template file, printing, windows, movies and audio, placeholder texts, closing with `savingIn`, whether an export's password is applied, header rows with `inRows`, and whether Pages' own Undo reverses a change made by Apple events.
- Not verified: that a document Pages already holds outside the chosen folders (iCloud Drive) is saved in place, and what becomes of the iCloud Drive file of a new document saved at a path.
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
