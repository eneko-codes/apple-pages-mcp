import Foundation

public enum ToolCatalog {

    static func tool(
        _ name: String, _ title: String, does: String, returns: String, refuses: String? = nil,
        properties: [String: Value] = [:], required: [String] = [], effect: ToolEffect, on kind: String,
        destructive: Bool = false, idempotent: Bool = false, openWorld: Bool = false, unconfirmedBecause: String? = nil
    ) -> Tool {
        var description = does + "\n\nReturns " + returns
        if let refuses { description += "\n\nRefuses " + refuses }
        var schema: [String: Value] = [
            "type": "object", "properties": .object(properties), "additionalProperties": false,
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        return Tool(
            name: name, title: title, description: description, inputSchema: .object(schema),
            annotations: .init(
                readOnlyHint: effect == .read, destructiveHint: destructive || effect == .delete,
                idempotentHint: idempotent || effect == .read, openWorldHint: openWorld),
            effect: effect, on: kind, unconfirmedBecause: unconfirmedBecause)
    }

    static func string(_ description: String) -> Value {
        ["type": "string", "description": .string(description)]
    }

    static func boolean(_ description: String) -> Value {
        ["type": "boolean", "description": .string(description)]
    }

    static func integer(_ description: String, range: ClosedRange<Int>? = nil, default fallback: Int? = nil) -> Value {
        var schema: [String: Value] = ["type": "integer", "description": .string(description)]
        if let range {
            schema["minimum"] = .int(range.lowerBound)
            schema["maximum"] = .int(range.upperBound)
        }
        if let fallback { schema["default"] = .int(fallback) }
        return .object(schema)
    }

    static func positive(_ description: String) -> Value {
        ["type": "integer", "description": .string(description + " A number below 1 is refused."), "minimum": 1]
    }

    static func choice(_ description: String, _ options: [String]) -> Value {
        ["type": "string", "description": .string(description), "enum": .array(options.map { .string($0) })]
    }

    static func numbers(_ description: String, count: Int) -> Value {
        [
            "type": "array", "description": .string(description),
            "items": ["type": "number"], "minItems": .int(count), "maxItems": .int(count),
        ]
    }

    static let meanings: [String: String] = [
        "height": "The height of the item, as Pages defines it (its dictionary names no unit).",
        "width": "The width of the item, as Pages defines it (its dictionary names no unit).",
        "locked": "Whether the item is locked.",
        "position": "The horizontal and vertical coordinates of the item's top left point, as Pages defines them (its dictionary names no unit).",
        "reflectionShowing": "Whether the item displays a reflection.",
        "reflectionValue": "The percentage of reflection of the item, from 0 (none) to 100 (full).",
        "rotation": "The rotation of the item, in degrees from 0 to 359.",
        "opacity": "The opacity of the item, in percent.",
        "endPoint": "The horizontal and vertical position of the line's ending point.",
        "startPoint": "The horizontal and vertical position of the line's starting point.",
        "description": "Text associated with the image, read aloud by VoiceOver.",
        "fileName": "The image, movie or audio file, as an absolute path of an existing file in ~/Desktop, ~/Documents, ~/Downloads or ~/Code.",
        "movieVolume": "The volume of the movie, from 0 (none) to 100 (full).",
        "clipVolume": "The volume of the audio clip, from 0 (none) to 100 (full).",
        "repetitionMethod": "If or how the movie or audio clip repeats.",
        "objectText": "The text inside the shape or text item, replaced as given. Only a shape or a text item has it.",
        "name": "The table's name.",
        "rowCount": "The number of rows in the table. Lowering it discards the rows removed.",
        "columnCount": "The number of columns in the table. Lowering it discards the columns removed.",
        "headerRowCount": "The number of header rows in the table.",
        "headerColumnCount": "The number of header columns in the table.",
        "footerRowCount": "The number of footer rows in the table.",
        "fontName": "The font of the cells in the range.",
        "fontSize": "The font size of the cells in the range.",
        "format": "The format of the cells in the range.",
        "alignment": "The horizontal alignment of the content of the cells in the range.",
        "verticalAlignment": "The vertical alignment of the content of the cells in the range.",
        "textColor": "The text color of the cells in the range. It reads back slightly changed, by the color profile.",
        "backgroundColor": "The background color of the cells in the range.",
        "textWrap": "Whether text wraps in the cells of the range.",
        "font": "The name of the font: a PostScript name such as \"TimesNewRomanPS-ItalicMT\" or a display name such as \"Times New Roman Italic\".",
        "size": "The size of the font.",
        "color": "The color of the font. It reads back slightly changed (seen), by Pages' color profile.",
        "index": "The window's position in the stacking order, 1 being the front.",
        "bounds": "The window's bounds.",
        "miniaturized": "Whether the window is minimized to the Dock.",
        "visible": "Whether the window is visible.",
        "zoomed": "Whether the window is zoomed.",
        "twoUp": "Whether the window displays pages two up.",
    ]

    static func schema(for definition: PropertyDefinition) -> Value {
        let help = meanings[definition.name] ?? "Pages' property '\(definition.name)'."
        switch definition.kind {
        case .integer(let range):
            return integer(help + " A value outside \(range.lowerBound)–\(range.upperBound) is moved to the nearest end and the result says so.", range: range)
        case .real(let range):
            return ["type": "number", "description": .string(help), "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound)]
        case .boolean: return boolean(help)
        case .text, .richText: return string(help)
        case .fileOrText, .file: return string(help)
        case .point: return numbers(help + " Two numbers: horizontal, then vertical.", count: 2)
        case .rectangle: return numbers(help + " Four numbers: left, top, right, bottom.", count: 4)
        case .color:
            return [
                "type": "array", "description": .string(help + " Three whole numbers from 0 to 65535: red, green, blue; blue is [0, 0, 65535]. A number outside the range is moved to the nearest end and the result says so."),
                "items": ["type": "integer"], "minItems": 3, "maxItems": 3,
            ]
        case .choice(let enumeration): return choice(help, enumeration.names)
        }
    }

    static func schemas(_ definitions: [PropertyDefinition], creating: Bool = false) -> [String: Value] {
        Swift.Dictionary(
            uniqueKeysWithValues: definitions.filter { creating ? $0.creatable : $0.writable }.map { ($0.name, schema(for: $0)) })
    }

    static func names(_ definitions: [PropertyDefinition]) -> String { definitions.map(\.name).joined(separator: ", ") }

    static let documentID = string("Id of an open document: the 'id' field of pages_list_documents, pages_create_document or pages_open_document.")
    static let expectedName = string("The document's name, copied from the 'name' field of pages_list_documents, for example \"Report\". A trailing .pages is ignored on either side. Pages may rename a document the person never saved (seen: \"Untitled 6\", then \"Untitled 6.pages\", then a title made from its text), so a refusal is not an error of yours: the error gives the present name, and that is the one to use. When the document's present name differs, the call is refused with both names and changes nothing. Letter case and surrounding spaces are ignored.")
    static func confirm(_ acknowledged: String) -> Value {
        boolean("Must be true. It acknowledges that \(acknowledged). Without it the call is refused and changes nothing.")
    }
    static func acknowledgement(of tool: Tool) -> String {
        let text = tool.inputSchema.objectValue?["properties"]?.objectValue?["confirm"]?.objectValue?["description"]?.stringValue ?? ""
        guard let start = text.range(of: "It acknowledges that "), let end = text.range(of: ". Without it") else {
            return "its effect, as described in the tool's description"
        }
        return String(text[start.upperBound..<end.lowerBound])
    }

    static let section = positive("Number of a section, from 1, as the document numbers them. Give 'section' or 'page'; give neither for the whole document.")
    static let page = positive("Number of a page, from 1, as the document numbers them. Give 'section' or 'page'; give neither for the whole document.")
    static func limit(_ rows: String, _ range: ClosedRange<Int>, _ fallback: Int) -> Value {
        integer("Most \(rows) to return in one page. A value outside \(range.lowerBound)–\(range.upperBound) is moved to the nearest end and the result says so.", range: range, default: fallback)
    }
    static let offset = integer("Rows to skip before the first one returned. A value outside \(Configuration.offsetRange.lowerBound)–\(Configuration.offsetRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.offsetRange, default: 0)

    static let containerProperties: [String: Value] = ["id": documentID, "section": section, "page": page]
    static let itemClassNames = ItemClass.allCases.map(\.rawValue)
    static let itemAddress: [String: Value] = containerProperties.merging([
        "class": choice("Class of the item.", itemClassNames),
        "index": positive("Number of the item among those of its class in the container, from 1, as the 'index' of its row in pages_list_items."),
    ]) { first, _ in first }
    static let tableAddress: [String: Value] = containerProperties.merging([
        "table": positive("Number of the table among the tables of the whole document, or of the section or page given, in the order pages_list_items lists them (its 'index'), from 1. Without section or page it counts through every page."),
    ]) { first, _ in first }
    static let textAddress: [String: Value] = containerProperties.merging([
        "itemClass": choice("Read the object text of a shape or text item instead of a body text. With it, 'itemIndex' is required.", [ItemClass.shape.rawValue, ItemClass.textItem.rawValue]),
        "itemIndex": positive("Number of that shape or text item among those of its class in the container, from 1, as the 'index' of its row in pages_list_items."),
        "class": choice("Kind of text element.", TextClass.allCases.map(\.rawValue)),
    ]) { first, _ in first }
    static let rangeText = "A cell or range in the table's own notation, such as \"B2\" or \"A1:C9\". Columns are letters and rows are numbers, both counted from the table's first column and first row, header rows and columns included: with one header row, the first row below it is row 2, so \"A2\" is its first cell."
    static let contentRule = "It replaces or discards content, so it needs expected_name (the document's name) and confirm=true."
    static let pageDeletion = "Pages refuses to delete a page or a section from a script (error -10000, seen in every document tried; the reason is not given), so no tool deletes one."

    static let documentFields =
        "id, name, modified (true when it has unsaved changes), file (absolute path of its file; null when it has none), passwordProtected, documentBody (true when it has a body text, false in a page layout document), facingPages, documentTemplate (name of its template; null when unknown) and currentPage (number of the page shown; null when unknown)"
    static let receiptFields = "id, name, file (absolute path; null when it has none), modified (true when it has unsaved changes) and passwordProtected"
    static let itemProperties = ItemClass.allCases.map { "\($0.rawValue): " + names($0.properties) }.joined(separator: "; ")
    static let nameRefusal = "an expected_name that differs from the document's present name (the error gives both names)"
    static let documentReference = "document (the id and name of the document acted on)"
    static let targetReference = "target (the class, index and, where Pages gives one, the name or the text, clipped to \(Configuration.labelWidth) characters, of what was acted on)"

    public static func all() -> [Tool] {
        statusTools + documentTools + textTools + layoutTools + itemTools + tableTools + windowTools
    }

    static let statusTools: [Tool] = [
        tool(
            "pages_status", "Pages availability",
            does: "Checks whether Pages is installed and running and whether macOS lets this server control it, without showing a permission dialog, and, when it does, reads Pages' name, version and whether it is the frontmost application.",
            returns: "an object: availability (ready, notInstalled, notRunning, automationDenied or consentNotGranted, the last meaning macOS has not been asked yet), message (the same in words), binary (absolute path of this server's program), limits (documentsPerPage, textWindowCharacters, longestResultCharacters and callDeadlineSeconds, the sizes this server works to) and, only when ready, name, version and frontmost of Pages.",
            effect: .read, on: "application")
    ]

    static let documentTools: [Tool] = [
        tool(
            "pages_list_documents", "List open documents",
            does: "Lists the documents open in Pages, through its document elements. A file that is not open is not listed.",
            returns: "\(Configuration.defaultDocumentLimit) documents to a page (at most \(Configuration.documentLimitRange.upperBound)), sorted by name then id, each an object of: \(documentFields).",
            properties: ["limit": limit("documents", Configuration.documentLimitRange, Configuration.defaultDocumentLimit), "offset": offset],
            effect: .read, on: "document"),
        tool(
            "pages_get_document", "Read one open document",
            does: "Reads one open document's properties, the count of each kind of element it holds, and its text as plain text: the body text, the body text of one section, or the text of a range of pages.",
            returns: "an object: \(documentFields); counts (pages, sections, shapes, textItems, lines, tables, charts, images, movies, audioClips and groups, each a number); and text, a window of \(Configuration.defaultMaxCharacters) characters (at most \(Configuration.maxCharactersRange.upperBound)) from character_offset. For a range of pages the text has each page under a heading [page N].",
            refuses: "a 'last_page' before 'first_page', a page past the last, and 'section' together with a page range.",
            properties: [
                "id": documentID, "section": positive("Number of a section whose body text is read, from 1. Not together with a page range."),
                "first_page": positive("First page of a range of pages to read instead of the body text, from 1."),
                "last_page": positive("Last page of that range, from 1; the range includes it. Without it the range runs to the last page."),
                "character_offset": integer("Characters of the text to skip. A value outside \(Configuration.offsetRange.lowerBound)–\(Configuration.offsetRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("Most characters of the text to return. A value outside \(Configuration.maxCharactersRange.lowerBound)–\(Configuration.maxCharactersRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ],
            required: ["id"], effect: .read, on: "document"),
        tool(
            "pages_list_templates", "List templates",
            does: "Lists the templates Pages offers for new documents, through its template elements.",
            returns: "\(Configuration.defaultTemplateLimit) templates to a page (at most \(Configuration.templateLimitRange.upperBound)), in Pages' own order, each an object of id and name.",
            properties: ["limit": limit("templates", Configuration.templateLimitRange, Configuration.defaultTemplateLimit), "offset": offset],
            effect: .read, on: "template"),
        tool(
            "pages_create_document", "Create a document",
            does: "Makes a new document in Pages: blank when neither 'template' nor 'templateFile' is given, otherwise from the template or the template file. Pages names it by itself and may rename it within seconds (seen: \"Untitled 6\", then \"Untitled 6.pages\", then a title made from its text, which Pages shows as \"Suggested\"), so read the name again with pages_list_documents before using it as expected_name. Pages saves a new document into iCloud Drive by itself within seconds (in ~/Library/Mobile Documents/com~apple~Pages/Documents), whether or not it is ever saved through this server, and nothing here can delete that file; file is null until it has.",
            returns: "an object of the new document: \(receiptFields); and template (the id and name of the template used) or templateFile (its path) when one was given.",
            refuses: "both 'template' and 'templateFile', a template id Pages does not list, and a template file where no file is.",
            properties: [
                "template": string("Id of a template: the 'id' field of pages_list_templates."),
                "templateFile": string("Absolute path of a template file in ~/Desktop, ~/Documents, ~/Downloads or ~/Code; a leading ~ is the home folder. Pages reads it."),
            ],
            effect: .create, on: "document"),
        tool(
            "pages_open_document", "Open a document",
            does: "Opens the Pages file at 'path' as a document in Pages. A password-protected file makes Pages show its own prompt, which this server cannot answer; the call waits \(Int(Configuration.openWait.components.seconds)) seconds for someone to answer it.",
            returns: "an object of the opened document: \(receiptFields).",
            refuses: "a path where no file is.",
            properties: ["path": string("Absolute path of a Pages file in ~/Desktop, ~/Documents, ~/Downloads or ~/Code, the only folders this server can pass on to Pages; a leading ~ is the home folder. Pages reads it.")],
            required: ["path"], effect: .create, on: "document", idempotent: true),
        tool(
            "pages_update_document", "Change a document's properties",
            does: "Sets, on one open document, any of: facingPages; bodyText, which replaces the whole body text of the document, of the section or of the page given, discards the formatting of what was there and is not kept by this server (Pages offers no way to add to a body text, so the whole text is replaced); selection, which replaces the items selected in Pages.",
            returns: "an object of the document after the change: \(documentFields); changed (the names of the properties set: facingPages, bodyText, selection); and, with bodyText, bodyTextOf (the part whose body text was replaced: the document, a section or a page).",
            refuses: "a call that sets nothing, and bodyText without expected_name and confirm=true.",
            properties: [
                "id": documentID, "section": section, "page": page,
                "expected_name": expectedName,
                "facingPages": boolean("Whether the document has facing pages."),
                "bodyText": string("The new body text, kept exactly as written, of the document, or of the section or page given. Needs expected_name and confirm=true."),
                "confirm": confirm("the body text is replaced and what was there is discarded"),
                "selection": [
                    "type": "array", "description": "Items to select, replacing the selection.",
                    "items": [
                        "type": "object", "description": "One item to select.",
                        "properties": [
                            "class": choice("Class of the item.", itemClassNames),
                            "index": positive("Number of the item among those of its class in its container, from 1."),
                            "section": positive("Number of the section holding it, from 1. Give 'section' or 'page'."),
                            "page": positive("Number of the page holding it, from 1. Give 'section' or 'page'."),
                        ],
                        "required": ["class", "index"], "additionalProperties": false,
                    ],
                ],
            ],
            required: ["id"], effect: .update, on: "document", destructive: true,
            unconfirmedBecause: "Only facingPages and selection are applied without confirm=true, and both can be set back; bodyText, which replaces a body text, is refused without expected_name and confirm=true."),
        tool(
            "pages_save_document", "Save a document",
            does: "Saves one open document: in its own file, which it overwrites (a document Pages already holds elsewhere, such as in iCloud Drive, is saved in place by Pages; not verified), or, with 'path', in a new file at 'path', which must be in ~/Downloads, end in .pages and sit in a folder that exists (this server makes none). A file written at 'path' is checked afterwards, and the unsaved-draft mark macOS puts on a copy of a never-saved document is removed so that a later plain save works. The document's own file stays where it was, except for a document no file holds yet, which moves to 'path'. If Pages itself fails to write, it may show an alert (\"The document could not be autosaved\") that someone has to dismiss.",
            returns: "an object of the document, its name and file read back from Pages after saving: \(receiptFields); and savedTo (the path) when 'path' is given.",
            refuses: "an existing file at 'path', a 'path' not ending in .pages or in a folder that does not exist, a document in no file or in a file macOS marks as an unsaved draft when no 'path' is given (Pages would show its own save panel and wait), and \(nameRefusal).",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "path": string("Absolute path of a new file in ~/Downloads, ending in .pages, where nothing exists, such as \"~/Downloads/Report.pages\"; any other folder is refused before Pages is asked, because this server can pass Pages access to ~/Downloads only. A leading ~ is the home folder."),
                "confirm": confirm("the document's file is written, and an existing file is overwritten"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_close_document", "Close a document",
            does: "Closes one open document in Pages, discarding its unsaved changes unless 'saving' is yes.",
            returns: "an object: the document's properties as they were before closing (\(documentFields)); closed (true); and savedBeforeClosing (true when saving was yes).",
            refuses: "saving=yes on a document that has never been saved or whose file macOS marks as an unsaved draft, unless 'savingIn' is given, an existing file at 'savingIn', 'savingIn' without saving=yes, and \(nameRefusal).",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "saving": choice("Whether to save the document before closing. Default no, which discards its unsaved changes.", PagesTerms.saveOptions.names),
                "savingIn": string("Absolute path of a new file in ~/Downloads where nothing exists, to save to when saving is yes; any other folder is refused before Pages is asked. A leading ~ is the home folder."),
                "confirm": confirm("the document is closed and, unless saving is yes, its unsaved changes are discarded"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .delete, on: "document"),
        tool(
            "pages_export_document", "Export a document",
            does: "Exports one open document to a new file in the format given, with the options given, and checks afterwards that the file landed. The document itself is not changed. A password is only requested of Pages: this server does not open the exported file, so that it is protected is not verified.",
            returns: "an object: document (the id and name of the document exported), to (the path written), as (the format) and protectedByPassword (whether a password was set on the export).",
            refuses: "an existing file at 'to', a destination whose extension the format does not take (Pages writes no file and reports no error for it), and EPUB options with another format.",
            properties: [
                "id": documentID,
                "to": string("Absolute path of a new file in ~/Downloads where nothing exists, such as \"~/Downloads/Report.pdf\"; any other folder is refused before Pages is asked, because this server can pass Pages access to ~/Downloads only. A leading ~ is the home folder. Its extension must suit 'as': pdf for pdf, docx for microsoftWord, epub for epub, txt or text for unformattedText, rtf or rtfd for formattedText, pages for pages09. Pages writes it."),
                "as": choice("Export format: pdf, microsoftWord (a Word file), epub, unformattedText (plain text), formattedText (rich text) or pages09 (a Pages '09 file).", PagesTerms.exportFormats.names),
                "title": string("EPUB only: the title."), "author": string("EPUB only: the author."), "genre": string("EPUB only: the genre."),
                "language": string("EPUB only: the language, a name or an ISO code such as \"en\"."), "publisher": string("EPUB only: the publisher."),
                "cover": boolean("EPUB only: whether the first page is the cover."), "fixedLayout": boolean("EPUB only: whether the layout is fixed."),
                "password": string("Password to protect the exported file with. Never repeated in a result, an error or the log."),
                "passwordHint": string("Hint for that password."),
                "imageQuality": choice("Quality of the images in the export.", PagesTerms.imageQualities.names),
                "includeComments": boolean("Whether to include comments."), "includeAnnotations": boolean("Whether to include smart annotations."),
            ],
            required: ["id", "to", "as"], effect: .create, on: "document"),
        tool(
            "pages_set_password", "Set a document's password",
            does: "Sets a password on one open document that has none, so that opening it asks for it. With savingInKeychain Pages also keeps the password in the user's keychain. A password lost cannot be recovered here.",
            returns: "an object of the document after the change: \(receiptFields). The password is never repeated.",
            refuses: "an empty password and \(nameRefusal).",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "password": string("The new password. Never repeated in a result, an error or the log."),
                "hint": string("A hint shown for the password."),
                "savingInKeychain": boolean("Whether Pages also keeps the password in the keychain. Default false."),
                "confirm": confirm("the document is locked with this password and a lost password cannot be recovered here"),
            ],
            required: ["id", "expected_name", "password", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_remove_password", "Remove a document's password",
            does: "Removes the password from one open document, which leaves it unprotected.",
            returns: "an object of the document after the change: \(receiptFields). The password is never repeated.",
            refuses: "an empty password and \(nameRefusal).",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "password": string("The document's current password. Never repeated in a result, an error or the log."),
                "confirm": confirm("the document is left unprotected"),
            ],
            required: ["id", "expected_name", "password", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_print_document", "Print a document",
            does: "Prints one open document with the settings given. With printDialog false it goes to the printer the settings name, or to Pages' default one, at requestedPrintTime when given and otherwise at once; a print job cannot be recalled from here, and a fax number sends it by fax.",
            returns: "an object: document (the id and name of the document printed), printed (true: Pages accepted the job, whether paper came out is not reported), printDialog, printer (the printer asked for, or a note that Pages' default is used), faxed (true when a fax number was given), and, when given, copies, collating, startingPage, endingPage, pagesAcross, pagesDown, requestedPrintTime (ISO 8601 with this Mac's offset) and errorHandling.",
            refuses: "an endingPage before the startingPage, a page the document does not have, and \(nameRefusal).",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "copies": integer("Number of copies. A value outside \(Configuration.copiesRange.lowerBound)–\(Configuration.copiesRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.copiesRange),
                "collating": boolean("Whether to collate the copies."),
                "startingPage": positive("First page to print, from 1."), "endingPage": positive("Last page to print, from 1; the range includes it."),
                "pagesAcross": integer("Logical pages across a sheet. A value outside \(Configuration.sheetLayoutRange.lowerBound)–\(Configuration.sheetLayoutRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.sheetLayoutRange),
                "pagesDown": integer("Logical pages down a sheet. A value outside \(Configuration.sheetLayoutRange.lowerBound)–\(Configuration.sheetLayoutRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.sheetLayoutRange),
                "requestedPrintTime": string("When to print: \(Format.dateForms). What a time in the past means is left to Pages."),
                "errorHandling": choice("How printing errors are reported.", PagesTerms.errorHandling.names),
                "faxNumber": string("A fax number to send the document to."), "targetPrinter": string("Name of the printer to print on."),
                "printDialog": boolean("Whether Pages shows the print dialog, which waits for someone at the keyboard. Default false."),
                "confirm": confirm("the document is sent to a printer or fax and a print job cannot be recalled from here"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .send, on: "document", openWorld: true),
    ]

    static let textTools: [Tool] = [
        tool(
            "pages_list_text", "List text elements",
            does: "Lists the paragraphs, words, characters or placeholder texts of a body text, or of the object text of a shape or text item, with each one's font, size and color.",
            returns: "with 'index', one element whole in a window of \(Configuration.defaultMaxCharacters) characters (at most \(Configuration.maxCharactersRange.upperBound)), as element, an object of the fields below with the whole text; otherwise \(Configuration.defaultTextRowLimit) elements to a page (at most \(Configuration.textRowLimitRange.upperBound)) in document order, in an object: document (the id and name of the document), place (which text was listed), class and elements (or element), each an object of index (from 1), text (clipped to \(Configuration.rowFieldWidth) characters), font, size, color (an array [red, green, blue], each 0 to 65535) and, for a placeholder text, tag.",
            properties: textAddress.merging([
                "limit": limit("elements", Configuration.textRowLimitRange, Configuration.defaultTextRowLimit), "offset": offset,
                "index": positive("Number of one element among those of its class in the text, from 1, as the 'index' of its row. With it the call returns that element whole, through character_offset and max_characters, and takes no limit or offset."),
                "character_offset": integer("With index: characters of the element's text to skip. A value outside \(Configuration.offsetRange.lowerBound)–\(Configuration.offsetRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("With index: most characters of the element's text to return. A value outside \(Configuration.maxCharactersRange.lowerBound)–\(Configuration.maxCharactersRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ]) { first, _ in first },
            required: ["id", "class"], effect: .read, on: "text element"),
        tool(
            "pages_update_text", "Change text",
            does: "Changes one paragraph, word, character or placeholder text of an open document. 'text' replaces the element's whole text, exactly as given (a paragraph keeps its own line break, so one in 'text' adds another); without 'text' the text is left as it is. 'font', 'size' and 'color' each set that one property of the element; one left out stays as it is. 'tag' sets a placeholder text's tag. Give any of them: text alone, or font, size or color alone, are both valid. This server keeps no copy of the old values. \(contentRule)",
            returns: "an object of the element after the change: index, text (clipped to \(Configuration.rowFieldWidth) characters), font, size, color (an array [red, green, blue], each 0 to 65535), tag for a placeholder text, and place (which text it belongs to); \(documentReference); and \(targetReference).",
            refuses: "a call that sets none of text, font, size, color and tag, tag on anything but a placeholderText, and \(nameRefusal).",
            properties: textAddress.merging([
                "index": positive("Number of the element among those of its class in the text, from 1, as the 'index' of its row in pages_list_text."),
                "text": string("The new text of the whole element, kept exactly as written. Left out, the text is not changed."),
                "expected_name": expectedName, "confirm": confirm("the element's text and properties are replaced and this server keeps no copy of the old ones"),
            ].merging(schemas(PagesTerms.textProperties + [PagesTerms.placeholderTag])) { first, _ in first }
                .merging(["tag": string("A placeholder text's script tag. Only for class placeholderText.")]) { _, new in new }) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .update, on: "text element", destructive: true),
        tool(
            "pages_delete_text", "Delete text",
            does: "Deletes one paragraph, word or character from a text; the page that holds it stays, even when it becomes empty. \(pageDeletion) This server keeps no copy of it.",
            returns: "an object: deleted (the text deleted, clipped to \(Configuration.objectTextWidth) characters), index, place (which text it belonged to); \(documentReference); and \(targetReference).",
            refuses: "a placeholderText, which Pages cannot delete, and \(nameRefusal).",
            properties: textAddress.merging([
                "index": positive("Number of the element among those of its class in the text, from 1, as the 'index' of its row in pages_list_text."),
                "expected_name": expectedName, "confirm": confirm("the text is deleted and this server keeps no copy of it"),
            ]) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .delete, on: "text element"),
    ]

    static let layoutTools: [Tool] = [
        tool(
            "pages_create_page", "Create a page",
            does: "Makes a new page at the end of the document's pages.",
            returns: "an object: pages (the number of pages after it); \(documentReference); and \(targetReference) naming the new page.",
            properties: ["id": documentID], required: ["id"], effect: .create, on: "page"),
        tool(
            "pages_create_section", "Create a section",
            does: "Makes a new section at the end of the document's sections.",
            returns: "an object: sections (the number of sections after it); \(documentReference); and \(targetReference) naming the new section.",
            refuses: "a document that takes no section, such as a page layout document.",
            properties: ["id": documentID], required: ["id"], effect: .create, on: "section"),
    ]

    static let itemTools: [Tool] = [
        tool(
            "pages_list_items", "List items",
            does: "Lists the shapes, text items, lines, tables, charts, images, movies, audio clips and groups in a document, a section or a page.",
            returns: "\(Configuration.defaultItemLimit) items to a page (at most \(Configuration.itemLimitRange.upperBound)), ordered by class then index, in an object: document (the id and name of the document), place (the document, section or page listed) and items, each an object of class, index (from 1 among its class), locked (absent for a group), position (an array [horizontal, vertical]), width, height and, for a shape or text item, objectText and, for an image, description (both clipped to \(Configuration.labelWidth) characters); a table also has name, rowCount, columnCount, headerRowCount, headerColumnCount and footerRowCount.",
            properties: containerProperties.merging([
                "class": choice("Only items of this class.", itemClassNames),
                "limit": limit("items", Configuration.itemLimitRange, Configuration.defaultItemLimit), "offset": offset,
            ]) { first, _ in first },
            required: ["id"], effect: .read, on: "item"),
        tool(
            "pages_get_item", "Read one item",
            does: "Reads every property Pages defines for the class of one item.",
            returns: "an object of that item's properties (\(itemProperties)), plus class and index, and for a table cellRange and selectionRange; \(documentReference); and \(targetReference). position, startPoint and endPoint are arrays [horizontal, vertical]; backgroundFillType is noFill, colorFill, gradientFill, advancedGradientFill, imageFill or advancedImageFill; repetitionMethod is none, loop or loopBackAndForth. An objectText comes in a window of \(Configuration.defaultMaxCharacters) characters (at most \(Configuration.maxCharactersRange.upperBound)).",
            properties: itemAddress.merging([
                "character_offset": integer("Characters of objectText to skip. A value outside \(Configuration.offsetRange.lowerBound)–\(Configuration.offsetRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("Most characters of objectText to return. A value outside \(Configuration.maxCharactersRange.lowerBound)–\(Configuration.maxCharactersRange.upperBound) is moved to the nearest end and the result says so.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ]) { first, _ in first }, required: ["id", "class", "index"], effect: .read, on: "item"),
        tool(
            "pages_create_item", "Create an item",
            does: "Makes a shape, text item, line, table, chart or image at the end of the items of one page, with the properties given. Movies, audio clips and groups cannot be made.",
            returns: "an object of the new item's properties (\(itemProperties)), plus class, index and page; \(documentReference); and \(targetReference).",
            refuses: "a property the class does not have, and an image file that is not there.",
            properties: ["id": documentID, "page": positive("Number of the page to make the item on, from 1."), "class": choice("Class to make.", ItemClass.creatableNames)]
                .merging(creationProperties()) { first, _ in first },
            required: ["id", "page", "class"], effect: .create, on: "item"),
        tool(
            "pages_update_item", "Change an item",
            does: "Sets the properties given on one item; a property left out stays as it is. Which exist depends on its class. This server keeps no copy of the old values. \(contentRule)",
            returns: "an object of the item's properties after the change (\(itemProperties)), plus class and index; \(documentReference); and \(targetReference).",
            refuses: "a property the class does not have, rowCount or columnCount of a table (they discard cells and are changed by pages_update_table), a call that sets nothing, and \(nameRefusal).",
            properties: itemAddress.merging(updatableItemProperties()) { first, _ in first }.merging(["expected_name": expectedName, "confirm": confirm("the item's properties are replaced and this server keeps no copy of the old ones")]) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .update, on: "item", destructive: true),
        tool(
            "pages_delete_item", "Delete an item",
            does: "Deletes one item (a shape, text item, line, table, chart, image, movie, audio clip or group) from a document, section or page. It does not delete a page or a section. \(pageDeletion) This server keeps no copy of it.",
            returns: "an object: deleted (the class), index; \(documentReference); and \(targetReference) naming the item as it was before.",
            refuses: "\(nameRefusal).",
            properties: itemAddress.merging(["expected_name": expectedName, "confirm": confirm("the item is deleted and this server keeps no copy of it")]) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .delete, on: "item"),
    ]

    static func creationProperties() -> [String: Value] {
        var merged: [String: Value] = [:]
        for itemClass in ItemClass.allCases where itemClass.creatable {
            merged.merge(schemas(itemClass.properties, creating: true)) { first, _ in first }
        }
        return merged
    }

    static func updatableItemProperties() -> [String: Value] {
        var merged: [String: Value] = [:]
        for itemClass in ItemClass.allCases { merged.merge(schemas(itemClass.properties)) { first, _ in first } }
        return merged
    }

    static let tableTools: [Tool] = [
        tool(
            "pages_get_table", "Read a table",
            does: "Reads one table's properties.",
            returns: "an object: \(names(PagesTerms.tableProperties)), cellRange and selectionRange (the coordinates of the whole table and of the selected cells, such as \"A1:C9\"); \(documentReference); and \(targetReference).",
            properties: tableAddress, required: ["id", "table"], effect: .read, on: "table"),
        tool(
            "pages_update_table", "Change a table",
            does: "Sets the properties given on one table. Lowering rowCount or columnCount discards the rows or columns removed with their cells. This server keeps no copy of them. \(contentRule)",
            returns: "an object of the table after the change: \(names(PagesTerms.tableProperties)), cellRange and selectionRange; \(documentReference); and \(targetReference).",
            refuses: "a call that sets nothing and \(nameRefusal).",
            properties: tableAddress.merging(schemas(PagesTerms.tableProperties)) { first, _ in first }
                .merging([
                    "selectionRange": string("The cells to select. " + rangeText), "expected_name": expectedName,
                    "confirm": confirm("rows and columns removed by a lower rowCount or columnCount are discarded with their cells"),
                ]) { first, _ in first },
            required: ["id", "table", "expected_name", "confirm"], effect: .update, on: "table", destructive: true),
        tool(
            "pages_read_range", "Read cells",
            does: "Reads the cells of a range one by one, one Apple event per property of each cell.",
            returns: "\(Configuration.defaultCellLimit) cells to a page (at most \(Configuration.cellLimitRange.upperBound)) in row order, in an object: range; cells, each an object of cell (its address) and the properties asked for (by default value, formattedValue as the table shows it, and formula; dates in this Mac's time zone); \(documentReference); and \(targetReference).",
            refuses: "a range that reaches past the table.",
            properties: tableAddress.merging([
                "range": string(rangeText),
                "properties": ["type": "array", "description": "Properties to read for each cell. Default: \(names(PagesTerms.cellContents)).", "items": choice("A cell property.", (PagesTerms.cellContents + PagesTerms.rangeFormatting).map(\.name))],
                "limit": limit("cells", Configuration.cellLimitRange, Configuration.defaultCellLimit), "offset": offset,
            ]) { first, _ in first },
            required: ["id", "table", "range"], effect: .read, on: "cell"),
        tool(
            "pages_write_range", "Write cells",
            does: "Sets the value of each cell of a range, then reads each cell back, one Apple event each, each preceded by a check that the document is still the one asked for. What a cell held is replaced and this server keeps no copy of it. A text beginning with = is a formula. Pages reads a text that looks like a number as one, so \"00123\" becomes 123, unless the cell's format is already text; it stores true as 1 and false as 0. \(contentRule)",
            returns: "an object: written (the number of cells set), range, valuesReadBack (the values Pages holds now, rows of arrays in the range's order; Pages may have reinterpreted a text); \(documentReference); and \(targetReference). A write that reaches the time limit stops, says how many cells it wrote and names the first not written.",
            refuses: "values whose rows and columns do not match the range, more than \(Configuration.writeCellLimit) cells, a range that reaches past the table, and \(nameRefusal).",
            properties: tableAddress.merging([
                "range": string(rangeText),
                "values": [
                    "type": "array", "description": "Rows of values, one array per row of the range and one value per column, in order. A value is a number, a boolean, a text, null for no value, or {\"date\": text}, with the text as \(Format.dateForms).",
                    "items": ["type": "array", "description": "The values of one row.", "items": ["description": "One cell's value: a number, a boolean, a text, null or an object {\"date\": text}."]],
                ],
                "expected_name": expectedName, "confirm": confirm("the cells' values are replaced and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "values", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_format_range", "Format cells",
            does: "Sets the formatting properties given on every cell of a range, replacing the earlier formatting.",
            returns: "an object: range, set (the names of the properties set); \(documentReference); and \(targetReference).",
            refuses: "a call that sets nothing, and a range that reaches past the table.",
            properties: tableAddress.merging(["range": string(rangeText)]) { first, _ in first }
                .merging(schemas(PagesTerms.rangeFormatting)) { first, _ in first },
            required: ["id", "table", "range"], effect: .update, on: "cell", destructive: true, idempotent: true,
            unconfirmedBecause: "Only the formatting of cells is set and no content is lost. The earlier formatting can be read with pages_read_range (its 'properties' argument) before the call and set back with this same tool."),
        tool(
            "pages_clear_range", "Clear cells",
            does: "Clears the contents, formatting and style of every cell of a range; the cells stay in the table. This server keeps no copy of them. \(contentRule)",
            returns: "an object: cleared (the range); \(documentReference); and \(targetReference).",
            refuses: "a range that reaches past the table and \(nameRefusal).",
            properties: tableAddress.merging([
                "range": string(rangeText), "expected_name": expectedName,
                "confirm": confirm("the cells' contents, formatting and style are cleared and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_merge_range", "Merge cells",
            does: "Merges the cells of a range into one, which drops the contents of all but one of them. This server keeps no copy of them. \(contentRule)",
            returns: "an object: merged (the range); \(documentReference); and \(targetReference).",
            refuses: "a range that reaches past the table and \(nameRefusal).",
            properties: tableAddress.merging([
                "range": string(rangeText), "expected_name": expectedName,
                "confirm": confirm("the cells are merged and the contents of all but one are dropped"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_unmerge_range", "Unmerge cells",
            does: "Unmerges every merged cell in a range.",
            returns: "an object: unmerged (the range); \(documentReference); and \(targetReference).",
            refuses: "a range that reaches past the table.",
            properties: tableAddress.merging(["range": string(rangeText)]) { first, _ in first },
            required: ["id", "table", "range"], effect: .update, on: "cell", idempotent: true),
        tool(
            "pages_sort_table", "Sort a table",
            does: "Sorts the rows of a table, or the given rows of it, by one column, which is a letter or a number. With every row (no 'inRows') and one header row, the header row stayed in place (seen); with more header rows, or with 'inRows', it is not verified, so pass 'inRows' from the first row below the headers. The order the rows had is not kept by this server. \(contentRule)",
            returns: "an object: by (the column), direction (ascending or descending), rows (the range sorted, or \"every row\"); sortedColumn (the values now in the sort column, an array of {cell, value}, the first \(Configuration.sortedValuesShown) rows only, then a notice says how many were left out); \(documentReference); and \(targetReference).",
            refuses: "a column the table does not have, rows that reach past the table, and \(nameRefusal).",
            properties: tableAddress.merging([
                "by": ["type": ["integer", "string"], "description": "The column to sort by: a letter such as \"B\" or a number from 1, counted from the table's first column, header columns included."],
                "direction": choice("Sort direction. Default ascending.", PagesTerms.sortDirections.names),
                "inRows": string("Sort only these rows, as a range such as \"A2:C9\"; default every row."),
                "expected_name": expectedName, "confirm": confirm("the rows are reordered and this server does not keep the order they had"),
            ]) { first, _ in first },
            required: ["id", "table", "by", "expected_name", "confirm"], effect: .update, on: "table", destructive: true),
        tool(
            "pages_create_row_or_column", "Create a row or column",
            does: "Makes a row or a column in a table: at the end, or next to the row or column 'index'.",
            returns: "an object: rowCount and columnCount (after it), made (row or column), nextTo (the 'index' it was made next to, or \"the end\") and position (before, after or end); \(documentReference); and \(targetReference).",
            refuses: "an 'index' the table does not have, and 'position' without 'index'.",
            properties: tableAddress.merging([
                "class": choice("What to make.", ["row", "column"]),
                "index": positive("Number of the row or column to insert next to, from 1. Without it the new one goes at the end."),
                "position": choice("Whether the new one goes before or after 'index'. Default after.", ["before", "after"]),
            ]) { first, _ in first },
            required: ["id", "table", "class"], effect: .create, on: "row or column"),
        tool(
            "pages_update_row_or_column", "Resize a row or column",
            does: "Sets the height of a row or the width of a column. The old size is not kept.",
            returns: "an object: height or width (the new size, read back from Pages), class (row or column), index; \(documentReference); and \(targetReference).",
            refuses: "'height' for a column, 'width' for a row, both or neither, and a row or column the table does not have.",
            properties: tableAddress.merging([
                "class": choice("Whether to resize a row or a column.", ["row", "column"]),
                "index": positive("Number of the row or column, from 1."),
                "height": ["type": "number", "description": .string("Height of a row, as Pages defines it (its dictionary names no unit). A value outside \(Configuration.sizeRange.lowerBound)–\(Configuration.sizeRange.upperBound) is moved to the nearest end and the result says so."), "minimum": .double(Configuration.sizeRange.lowerBound), "maximum": .double(Configuration.sizeRange.upperBound)],
                "width": ["type": "number", "description": .string("Width of a column, as Pages defines it (its dictionary names no unit). A value outside \(Configuration.sizeRange.lowerBound)–\(Configuration.sizeRange.upperBound) is moved to the nearest end and the result says so."), "minimum": .double(Configuration.sizeRange.lowerBound), "maximum": .double(Configuration.sizeRange.upperBound)],
            ]) { first, _ in first },
            required: ["id", "table", "class", "index"], effect: .update, on: "row or column", destructive: true, idempotent: true,
            unconfirmedBecause: "One row's height or one column's width is set, a layout edit with no content lost. No tool here reads the old size, so it can be set back only if the caller knows it."),
        tool(
            "pages_delete_row_or_column", "Delete a row or column",
            does: "Deletes one row or column of a table with its cells. This server keeps no copy of them.",
            returns: "an object: rowCount and columnCount (after it), deleted (row or column), index; \(documentReference); and \(targetReference).",
            refuses: "a row or column the table does not have and \(nameRefusal).",
            properties: tableAddress.merging([
                "class": choice("Whether to delete a row or a column.", ["row", "column"]),
                "index": positive("Number of the row or column, from 1."),
                "expected_name": expectedName, "confirm": confirm("the row or column is deleted with its cells and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "class", "index", "expected_name", "confirm"], effect: .delete, on: "row or column"),
    ]

    static let windowTools: [Tool] = [
        tool(
            "pages_list_windows", "List windows",
            does: "Lists Pages' windows, through its window elements.",
            returns: "\(Configuration.defaultWindowLimit) windows to a page (at most \(Configuration.windowLimitRange.upperBound)), front to back, each an object of \(names(PagesTerms.windowProperties)) and document (the id and name of the document it shows).",
            properties: ["limit": limit("windows", Configuration.windowLimitRange, Configuration.defaultWindowLimit), "offset": offset],
            effect: .read, on: "window"),
        tool(
            "pages_update_window", "Change a window",
            does: "Sets the properties given on one of Pages' windows. This moves what is on the user's screen.",
            returns: "an object of the window after the change: \(names(PagesTerms.windowProperties)) and document (the id and name of the document it shows).",
            refuses: "a call that sets nothing, and a window id Pages does not list.",
            properties: ["id": integer("Id of a window: the 'id' field of pages_list_windows.")].merging(schemas(PagesTerms.windowProperties)) { first, _ in first },
            required: ["id"], effect: .update, on: "window", idempotent: true),
    ]
}
