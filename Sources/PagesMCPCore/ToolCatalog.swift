import Foundation

public enum ToolCatalog {

    static func tool(
        _ name: String, _ title: String, does: String,
        properties: [String: Value] = [:], required: [String] = [], effect: ToolEffect, on kind: String,
        destructive: Bool = false, idempotent: Bool = false, openWorld: Bool = false, unconfirmedBecause: String? = nil
    ) -> Tool {
        var schema: [String: Value] = [
            "type": "object", "properties": .object(properties), "additionalProperties": false,
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        return Tool(
            name: name, title: title, description: does, inputSchema: .object(schema),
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
        ["type": "integer", "description": .string(description + ""), "minimum": 1]
    }

    static func choice(_ description: String, _ options: [String], default fallback: String? = nil) -> Value {
        var schema: [String: Value] = ["type": "string", "description": .string(description), "enum": .array(options.map { .string($0) })]
        if let fallback { schema["default"] = .string(fallback) }
        return .object(schema)
    }

    static func numbers(_ description: String, count: Int) -> Value {
        [
            "type": "array", "description": .string(description),
            "items": ["type": "number"], "minItems": .int(count), "maxItems": .int(count),
        ]
    }

    static let meanings: [String: String] = [
        "height": "The height of the item.",
        "width": "The width of the item.",
        "locked": "Whether the item is locked.",
        "position": "The horizontal and vertical coordinates of the item's top left point.",
        "reflectionShowing": "Whether the item displays a reflection.",
        "reflectionValue": "The percentage of reflection of the item.",
        "rotation": "The rotation of the item, in degrees.",
        "opacity": "The opacity of the item, in percent.",
        "endPoint": "The horizontal and vertical position of the line's ending point.",
        "startPoint": "The horizontal and vertical position of the line's starting point.",
        "description": "Text associated with the image, read aloud by VoiceOver.",
        "fileName": "Absolute path of the image, movie or audio file.",
        "movieVolume": "The volume of the movie, in percent.",
        "clipVolume": "The volume of the audio clip, in percent.",
        "repetitionMethod": "If or how the movie or audio clip repeats.",
        "objectText": "The text inside the shape or text item.",
        "name": "The table's name.",
        "rowCount": "The number of rows in the table.",
        "columnCount": "The number of columns in the table.",
        "headerRowCount": "The number of header rows in the table.",
        "headerColumnCount": "The number of header columns in the table.",
        "footerRowCount": "The number of footer rows in the table.",
        "fontName": "The font of the cells in the range.",
        "fontSize": "The font size of the cells in the range.",
        "format": "The format of the cells in the range.",
        "alignment": "The horizontal alignment of the content of the cells.",
        "verticalAlignment": "The vertical alignment of the content of the cells.",
        "textColor": "The text color of the cells in the range.",
        "backgroundColor": "The background color of the cells in the range.",
        "textWrap": "Whether text wraps in the cells of the range.",
        "font": "The name of the font.",
        "size": "The size of the font.",
        "color": "The color of the font.",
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
            return integer(help, range: range)
        case .real(let range):
            return ["type": "number", "description": .string(help), "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound)]
        case .boolean: return boolean(help)
        case .text, .richText: return string(help)
        case .fileOrText, .file: return string(help)
        case .point: return numbers(help + " Horizontal, then vertical.", count: 2)
        case .rectangle: return numbers(help + " Left, top, right, bottom.", count: 4)
        case .color:
            return [
                "type": "array", "description": .string(help + " Red, green, blue."),
                "items": ["type": "integer", "minimum": 0, "maximum": 65535], "minItems": 3, "maxItems": 3,
            ]
        case .choice(let enumeration): return choice(help, enumeration.names)
        }
    }

    static func schemas(_ definitions: [PropertyDefinition], creating: Bool = false) -> [String: Value] {
        Swift.Dictionary(
            uniqueKeysWithValues: definitions.filter { creating ? $0.creatable : $0.writable }.map { ($0.name, schema(for: $0)) })
    }

    static func names(_ definitions: [PropertyDefinition]) -> String { definitions.map(\.name).joined(separator: ", ") }

    static let documentID = string("Id of an open document.")
    static let expectedName = string("The document's present name.")
    static let acknowledgementLead = "Acknowledges that "
    static func confirm(_ acknowledged: String) -> Value {
        boolean(acknowledgementLead + acknowledged + ".")
    }
    static func acknowledgement(of tool: Tool) -> String {
        let text = tool.inputSchema.objectValue?["properties"]?.objectValue?["confirm"]?.objectValue?["description"]?.stringValue ?? ""
        guard text.hasPrefix(acknowledgementLead), text.hasSuffix(".") else {
            return "its effect, as the tool's name says"
        }
        return String(text.dropFirst(acknowledgementLead.count).dropLast())
    }

    static let section = positive("Number of a section, from 1; with neither section nor page, the whole document.")
    static let page = positive("Number of a page, from 1; with neither section nor page, the whole document.")
    static func limit(_ rows: String, _ range: ClosedRange<Int>, _ fallback: Int) -> Value {
        integer("Most \(rows) to return.", range: range, default: fallback)
    }
    static let offset = integer("Rows to skip before the first one returned.", range: Configuration.offsetRange, default: 0)

    static let containerProperties: [String: Value] = ["id": documentID, "section": section, "page": page]
    static let itemClassNames = ItemClass.allCases.map(\.rawValue)
    static let itemAddress: [String: Value] = containerProperties.merging([
        "class": choice("Class of the item.", itemClassNames),
        "index": positive("Number of the item among those of its class in the container."),
    ]) { first, _ in first }
    static let tableAddress: [String: Value] = containerProperties.merging([
        "table": positive("Number of the table among those of the document, section or page given."),
    ]) { first, _ in first }
    static let textAddress: [String: Value] = containerProperties.merging([
        "itemClass": choice("Class of the shape or text item whose object text is meant, instead of a body text.", [ItemClass.shape.rawValue, ItemClass.textItem.rawValue]),
        "itemIndex": positive("Number of that shape or text item among those of its class in the container."),
        "class": choice("Kind of text element.", TextClass.allCases.map(\.rawValue)),
    ]) { first, _ in first }
    static let rangeText = "A cell or range such as \"B2\" or \"A1:C9\", counted from the table's first row and column."


    public static func all() -> [Tool] {
        statusTools + documentTools + textTools + layoutTools + itemTools + tableTools + windowTools
    }

    static let statusTools: [Tool] = [
        ChosenFolders.tool(prefix: "pages"),
        tool(
            "pages_status", "Pages availability",
            does: "Checks whether Pages is installed, running and controllable by this server, and shows the chosen folders.",
            effect: .read, on: "application")
    ]

    static let documentTools: [Tool] = [
        tool(
            "pages_list_documents", "List open documents",
            does: "Lists the documents open in Pages.",
            properties: ["limit": limit("documents", Configuration.documentLimitRange, Configuration.defaultDocumentLimit), "offset": offset],
            effect: .read, on: "document"),
        tool(
            "pages_get_document", "Read one open document",
            does: "Reads an open document's properties, element counts and text, whole or by section or page range.",
            properties: [
                "id": documentID, "section": positive("Number of a section whose body text is read."),
                "first_page": positive("First page of a range of pages to read instead of the body text."),
                "last_page": positive("Last page of that range, included; omitted, the last page of the document."),
                "character_offset": integer("Characters of the text to skip.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("Most characters of the text to return.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ],
            required: ["id"], effect: .read, on: "document"),
        tool(
            "pages_list_templates", "List templates",
            does: "Lists the templates Pages offers for new documents.",
            properties: ["limit": limit("templates", Configuration.templateLimitRange, Configuration.defaultTemplateLimit), "offset": offset],
            effect: .read, on: "template"),
        tool(
            "pages_create_document", "Create a document",
            does: "Creates a new document in Pages, blank or from a template or a template file.",
            properties: [
                "template": string("Id of a template."),
                "templateFile": string("Absolute path of a template file to make the document from."),
            ],
            effect: .create, on: "document"),
        tool(
            "pages_open_document", "Open a document",
            does: "Opens a Pages file as a document in Pages.",
            properties: ["path": string("Absolute path of the Pages file to open.")],
            required: ["path"], effect: .create, on: "document", idempotent: true),
        tool(
            "pages_update_document", "Change a document's properties",
            does: "Changes an open document's facing pages, body text or selection.",
            properties: [
                "id": documentID, "section": section, "page": page,
                "expected_name": expectedName,
                "facingPages": boolean("Whether the document has facing pages."),
                "bodyText": string("The new body text of the document, or of the section or page given."),
                "confirm": confirm("the body text is replaced and what was there is discarded"),
                "selection": [
                    "type": "array", "description": "Items to select, replacing the selection.",
                    "items": [
                        "type": "object", "description": "One item to select.",
                        "properties": [
                            "class": choice("Class of the item.", itemClassNames),
                            "index": positive("Number of the item among those of its class in its container."),
                            "section": positive("Number of the section holding it."),
                            "page": positive("Number of the page holding it."),
                        ],
                        "required": ["class", "index"], "additionalProperties": false,
                    ],
                ],
            ],
            required: ["id"], effect: .update, on: "document", destructive: true,
            unconfirmedBecause: "Only facingPages and selection are applied without confirm=true, and both can be set back; bodyText, which replaces a body text, is refused without expected_name and confirm=true."),
        tool(
            "pages_save_document", "Save a document",
            does: "Saves one open document in its own file, or in a new file in a chosen folder.",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "path": string("Absolute path of the new .pages file to save the document in; omitted, it is saved in its own file."),
                "confirm": confirm("a file is written, and the document's own file is overwritten when no new file is given"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_close_document", "Close a document",
            does: "Closes one open document in Pages, saving or discarding its unsaved changes.",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "saving": choice("Whether to save the document before closing.", PagesTerms.saveOptions.names, default: "no"),
                "savingIn": string("Absolute path of the new file to save to when saving is yes."),
                "confirm": confirm("the document is closed and, unless saving is yes, its unsaved changes are discarded"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .delete, on: "document"),
        tool(
            "pages_export_document", "Export a document",
            does: "Exports one open document to a new file as PDF, Word, EPUB, plain text or rich text.",
            properties: [
                "id": documentID,
                "to": string("Absolute path of the new file to write, with the extension of the format."),
                "as": choice("Export format.", PagesTerms.exportFormats.names),
                "title": string("EPUB only: the title."), "author": string("EPUB only: the author."), "genre": string("EPUB only: the genre."),
                "language": string("EPUB only: the language, a name or an ISO code."), "publisher": string("EPUB only: the publisher."),
                "cover": boolean("EPUB only: whether the first page is the cover."), "fixedLayout": boolean("EPUB only: whether the layout is fixed."),
                "password": string("Password to protect the exported file with."),
                "passwordHint": string("Hint for that password."),
                "imageQuality": choice("Quality of the images in the export.", PagesTerms.imageQualities.names),
                "includeComments": boolean("Whether to include comments."), "includeAnnotations": boolean("Whether to include smart annotations."),
            ],
            required: ["id", "to", "as"], effect: .create, on: "document"),
        tool(
            "pages_set_password", "Set a document's password",
            does: "Sets a password on one open document.",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "password": string("The new password."),
                "hint": string("A hint shown for the password."),
                "savingInKeychain": boolean("Whether Pages also keeps the password in the keychain."),
                "confirm": confirm("the document is locked with this password"),
            ],
            required: ["id", "expected_name", "password", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_remove_password", "Remove a document's password",
            does: "Removes the password from one open document.",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "password": string("The document's current password."),
                "confirm": confirm("the document is left unprotected"),
            ],
            required: ["id", "expected_name", "password", "confirm"], effect: .update, on: "document", destructive: true),
        tool(
            "pages_print_document", "Print a document",
            does: "Prints one open document on a printer, or sends it by fax.",
            properties: [
                "id": documentID, "expected_name": expectedName,
                "copies": integer("Number of copies.", range: Configuration.copiesRange),
                "collating": boolean("Whether to collate the copies."),
                "startingPage": positive("First page to print."), "endingPage": positive("Last page to print, included."),
                "pagesAcross": integer("Logical pages across a sheet.", range: Configuration.sheetLayoutRange),
                "pagesDown": integer("Logical pages down a sheet.", range: Configuration.sheetLayoutRange),
                "requestedPrintTime": string("When to print, as a date and time."),
                "errorHandling": choice("How printing errors are reported.", PagesTerms.errorHandling.names),
                "faxNumber": string("A fax number to send the document to."), "targetPrinter": string("Name of the printer to print on."),
                "printDialog": boolean("Whether Pages shows the print dialog."),
                "confirm": confirm("the document is sent to a printer or fax"),
            ],
            required: ["id", "expected_name", "confirm"], effect: .run, on: "document", openWorld: true),
    ]

    static let textTools: [Tool] = [
        tool(
            "pages_list_text", "List text elements",
            does: "Lists the paragraphs, words, characters or placeholder texts of a text with their font, size and color.",
            properties: textAddress.merging([
                "limit": limit("elements", Configuration.textRowLimitRange, Configuration.defaultTextRowLimit), "offset": offset,
                "index": positive("Number of one element among those of its class in the text; given, that element is read whole."),
                "character_offset": integer("Characters of the element's text to skip.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("Most characters of the element's text to return.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ]) { first, _ in first },
            required: ["id", "class"], effect: .read, on: "text element"),
        tool(
            "pages_update_text", "Change text",
            does: "Changes the text, font, size, color or tag of one paragraph, word, character or placeholder text.",
            properties: textAddress.merging([
                "index": positive("Number of the element among those of its class in the text."),
                "text": string("The new text of the whole element."),
                "expected_name": expectedName, "confirm": confirm("the element's text and properties are replaced and this server keeps no copy of the old ones"),
            ].merging(schemas(PagesTerms.textProperties + [PagesTerms.placeholderTag])) { first, _ in first }
                .merging(["tag": string("A placeholder text's script tag.")]) { _, new in new }) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .update, on: "text element", destructive: true),
        tool(
            "pages_delete_text", "Delete text",
            does: "Deletes one paragraph, word or character from a text.",
            properties: textAddress.merging([
                "index": positive("Number of the element among those of its class in the text."),
                "expected_name": expectedName, "confirm": confirm("the text is deleted and this server keeps no copy of it"),
            ]) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .delete, on: "text element"),
    ]

    static let layoutTools: [Tool] = [
        tool(
            "pages_create_page", "Create a page",
            does: "Adds a page at the end of a document.",
            properties: ["id": documentID], required: ["id"], effect: .create, on: "page"),
        tool(
            "pages_create_section", "Create a section",
            does: "Adds a section at the end of a document.",
            properties: ["id": documentID], required: ["id"], effect: .create, on: "section"),
    ]

    static let itemTools: [Tool] = [
        tool(
            "pages_list_items", "List items",
            does: "Lists the shapes, text items, lines, tables, charts, images, movies, audio clips and groups of a document, section or page.",
            properties: containerProperties.merging([
                "class": choice("Only items of this class.", itemClassNames),
                "limit": limit("items", Configuration.itemLimitRange, Configuration.defaultItemLimit), "offset": offset,
            ]) { first, _ in first },
            required: ["id"], effect: .read, on: "item"),
        tool(
            "pages_get_item", "Read one item",
            does: "Reads the properties of one item.",
            properties: itemAddress.merging([
                "character_offset": integer("Characters of objectText to skip.", range: Configuration.offsetRange, default: 0),
                "max_characters": integer("Most characters of objectText to return.", range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ]) { first, _ in first }, required: ["id", "class", "index"], effect: .read, on: "item"),
        tool(
            "pages_create_item", "Create an item",
            does: "Adds a shape, text item, line, table, chart or image to a page.",
            properties: ["id": documentID, "page": positive("Number of the page to make the item on."), "class": choice("Class to make.", ItemClass.creatableNames)]
                .merging(creationProperties()) { first, _ in first },
            required: ["id", "page", "class"], effect: .create, on: "item"),
        tool(
            "pages_update_item", "Change an item",
            does: "Changes the properties of one item.",
            properties: itemAddress.merging(updatableItemProperties()) { first, _ in first }.merging(["expected_name": expectedName, "confirm": confirm("the item's properties are replaced and this server keeps no copy of the old ones")]) { first, _ in first },
            required: ["id", "class", "index", "expected_name", "confirm"], effect: .update, on: "item", destructive: true),
        tool(
            "pages_delete_item", "Delete an item",
            does: "Deletes one item from a document, section or page.",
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
            does: "Reads the properties of one table.",
            properties: tableAddress, required: ["id", "table"], effect: .read, on: "table"),
        tool(
            "pages_update_table", "Change a table",
            does: "Changes the name, size, header and footer counts or selection of a table.",
            properties: tableAddress.merging(schemas(PagesTerms.tableProperties)) { first, _ in first }
                .merging([
                    "selectionRange": string("The cells to select."),
                ]) { first, _ in first },
            required: ["id", "table"], effect: .update, on: "table", idempotent: true),
        tool(
            "pages_read_range", "Read cells",
            does: "Reads the values, formulas or formatting of the cells of a range in a table.",
            properties: tableAddress.merging([
                "range": string(rangeText),
                "properties": ["type": "array", "description": "Properties to read for each cell.", "items": choice("A cell property.", (PagesTerms.cellContents + PagesTerms.rangeFormatting).map(\.name))],
                "limit": limit("cells", Configuration.cellLimitRange, Configuration.defaultCellLimit), "offset": offset,
            ]) { first, _ in first },
            required: ["id", "table", "range"], effect: .read, on: "cell"),
        tool(
            "pages_write_range", "Write cells",
            does: "Writes values or formulas into the cells of a range in a table.",
            properties: tableAddress.merging([
                "range": string(rangeText),
                "values": [
                    "type": "array", "description": "Rows of cell values: a number, a boolean, text (= starts a formula), null for none, or {\"date\": text}.",
                    "items": ["type": "array", "description": "The values of one row.", "items": ["description": "One cell's value."]],
                ],
                "expected_name": expectedName, "confirm": confirm("the cells' values are replaced and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "values", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_format_range", "Format cells",
            does: "Sets the font, format, alignment and colors of the cells of a range.",
            properties: tableAddress.merging(["range": string(rangeText)]) { first, _ in first }
                .merging(schemas(PagesTerms.rangeFormatting)) { first, _ in first },
            required: ["id", "table", "range"], effect: .update, on: "cell", destructive: true, idempotent: true,
            unconfirmedBecause: "Only the formatting of cells is set and no content is lost. The earlier formatting can be read with pages_read_range (its 'properties' argument) before the call and set back with this same tool."),
        tool(
            "pages_clear_range", "Clear cells",
            does: "Clears the contents, formatting and style of the cells of a range.",
            properties: tableAddress.merging([
                "range": string(rangeText), "expected_name": expectedName,
                "confirm": confirm("the cells' contents, formatting and style are cleared and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_merge_range", "Merge cells",
            does: "Merges the cells of a range into one.",
            properties: tableAddress.merging([
                "range": string(rangeText), "expected_name": expectedName,
                "confirm": confirm("the cells are merged and the contents of all but one are dropped"),
            ]) { first, _ in first },
            required: ["id", "table", "range", "expected_name", "confirm"], effect: .update, on: "cell", destructive: true),
        tool(
            "pages_unmerge_range", "Unmerge cells",
            does: "Unmerges the merged cells in a range.",
            properties: tableAddress.merging(["range": string(rangeText)]) { first, _ in first },
            required: ["id", "table", "range"], effect: .update, on: "cell", idempotent: true),
        tool(
            "pages_sort_table", "Sort a table",
            does: "Sorts the rows of a table by one column.",
            properties: tableAddress.merging([
                "by": ["type": ["integer", "string"], "description": "The column to sort by, as a letter or a number from 1."],
                "direction": choice("Sort direction.", PagesTerms.sortDirections.names, default: "ascending"),
                "inRows": string("Sort only these rows, as a range; omitted, every row."),
                "expected_name": expectedName, "confirm": confirm("the rows are reordered"),
            ]) { first, _ in first },
            required: ["id", "table", "by", "expected_name", "confirm"], effect: .update, on: "table", destructive: true),
        tool(
            "pages_create_row_or_column", "Create a row or column",
            does: "Adds a row or a column to a table.",
            properties: tableAddress.merging([
                "class": choice("What to make.", ["row", "column"]),
                "index": positive("Number of the row or column to insert next to; omitted, the new one goes at the end."),
                "position": choice("Whether the new one goes before or after 'index'.", ["before", "after"], default: "after"),
            ]) { first, _ in first },
            required: ["id", "table", "class"], effect: .create, on: "row or column"),
        tool(
            "pages_update_row_or_column", "Resize a row or column",
            does: "Sets the height of a row or the width of a column.",
            properties: tableAddress.merging([
                "class": choice("Whether to resize a row or a column.", ["row", "column"]),
                "index": positive("Number of the row or column."),
                "height": ["type": "number", "description": .string("Height of a row."), "minimum": .double(Configuration.sizeRange.lowerBound), "maximum": .double(Configuration.sizeRange.upperBound)],
                "width": ["type": "number", "description": .string("Width of a column."), "minimum": .double(Configuration.sizeRange.lowerBound), "maximum": .double(Configuration.sizeRange.upperBound)],
            ]) { first, _ in first },
            required: ["id", "table", "class", "index"], effect: .update, on: "row or column", destructive: true, idempotent: true,
            unconfirmedBecause: "One row's height or one column's width is set, a layout edit with no content lost. No tool here reads the old size, so it can be set back only if the caller knows it."),
        tool(
            "pages_delete_row_or_column", "Delete a row or column",
            does: "Deletes one row or column of a table with its cells.",
            properties: tableAddress.merging([
                "class": choice("Whether to delete a row or a column.", ["row", "column"]),
                "index": positive("Number of the row or column."),
                "expected_name": expectedName, "confirm": confirm("the row or column is deleted with its cells and this server keeps no copy of them"),
            ]) { first, _ in first },
            required: ["id", "table", "class", "index", "expected_name", "confirm"], effect: .delete, on: "row or column"),
    ]

    static let windowTools: [Tool] = [
        tool(
            "pages_list_windows", "List windows",
            does: "Lists Pages' windows, front to back.",
            properties: ["limit": limit("windows", Configuration.windowLimitRange, Configuration.defaultWindowLimit), "offset": offset],
            effect: .read, on: "window"),
        tool(
            "pages_update_window", "Change a window",
            does: "Changes the position, size or state of one of Pages' windows.",
            properties: ["id": integer("Id of a window.")].merging(schemas(PagesTerms.windowProperties)) { first, _ in first },
            required: ["id"], effect: .update, on: "window", idempotent: true),
    ]
}
