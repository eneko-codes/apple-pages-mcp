import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot be
/// called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop. Names follow one rule across the owner's servers: the app, then the
/// verb, then the object when it is not the app's own thing, so a write is never spelled
/// like a read.
public enum ToolCatalog {

    /// Names are constants rather than being read back off a `Tool`, so that the dispatch
    /// and the tests name a tool without building its schema.
    public static let statusName = "pages_status"
    public static let documentsListName = "pages_list_documents"
    public static let getName = "pages_get_document"
    public static let createName = "pages_create_document"
    public static let openName = "pages_open_document"
    public static let updateName = "pages_update_document"
    public static let saveName = "pages_save_document"
    public static let closeName = "pages_close_document"
    public static let exportName = "pages_export_document"

    // Sizes. The schemas, the descriptions and the server instructions quote these by
    // interpolation, so a bound the model reads is always the one the code enforces.

    public static let offsetRange = 0...10_000_000

    /// A page of open documents. A row is a name, three short facts and an id, about 100
    /// characters, so the maximum fits `ToolStandard.longestResult` even when every name is
    /// as long as a file name may be, and the default is well inside
    /// `ToolStandard.usualPage`. `BoundsTests` renders both to hold them to that.
    public static let documentLimitRange = 1...100
    public static let defaultDocumentLimit = 25

    /// The window on a document's text. The maximum is half the longest result, so a
    /// window of ordinary text leaves room for what Pages reports about the document;
    /// `ToolStandard.fitting` shrinks one whose characters take more UTF-16 units than that.
    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    /// Pages are numbered from one. The last one is the document's own page count, which
    /// only the document can say, so the code moves a page number into 1 to that count.
    public static let firstPageNumber = 1

    public static func all() -> [Tool] {
        [status, documentsList, get, create, open, update, save, close, export]
    }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    /// `type` is always a single string, never `["string", "null"]`. Claude Desktop's
    /// schema sanitiser drops a property outright when its `type` is a union and hands
    /// the model a bare `{}` in its place; a test walks the whole catalogue to keep it
    /// out.
    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func boolean(_ description: String, default def: Bool) -> Value {
        .object([
            "type": .string("boolean"), "description": .string(description),
            "default": .bool(def),
        ])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
    }

    /// A page number. It states no maximum and no default: the last page is the document's
    /// own count, and leaving both page arguments out means the body, not page one.
    private static func pageNumber(_ description: String) -> Value {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(firstPageNumber),
        ])
    }

    private static let idHelp = "Identifier returned by pages_list_documents or by whichever tool opened it."

    private static let bodyHelp = """
        The document's whole body, as plain text, with no per-paragraph styling. Pass \
        'paragraphs' instead for headings, quotes or other styled paragraphs. Exactly one \
        of 'body' or 'paragraphs' — never both.
        """

    /// One entry per Pages paragraph. Unlike `bodyHelp`'s plain string, this is where
    /// styling actually lives — font, size and color per paragraph, the whole scriptable
    /// surface Pages' own dictionary exposes for rich text, confirmed against the running
    /// app. `quote` is Pages' closest approximation to a block quote (italic, grey); Pages
    /// has no indent or rule to draw a real one with.
    private static let paragraphsHelp = """
        An alternative to 'body': one entry per paragraph, each with its own style. \
        Exactly one of 'body' or 'paragraphs' — never both. A paragraph's 'text' may not \
        contain a newline — split multi-line content into separate entries instead, one \
        per Pages paragraph.

        Styles are fixed presets built from font, size and color — the only three \
        properties Pages' scripting dictionary exposes on a paragraph. They are NOT the \
        named paragraph styles Pages' own Format sidebar offers (Title, Heading, Body, \
        with a dropdown and a "*" for local overrides) — confirmed live that no such \
        thing is scriptable at all: neither a "style" property, a "paragraph style" \
        property, nor any other name tried actually selects one. What this produces \
        looks like a heading but IS NOT ONE to Pages itself: it will not appear in a \
        Table of Contents (built from named heading styles) and will not change if the \
        document's theme changes, exactly as if you had selected text and bumped its \
        font size by hand rather than picked "Heading" from the sidebar.
          title      28pt bold
          heading1   22pt bold
          heading2   17pt bold
          heading3   14pt bold
          quote      12pt italic, grey — an approximation; Pages has no real block quote
          body       12pt regular (default if 'style' is omitted)
        """

    private static func paragraphsSchema(_ description: String) -> Value {
        .object([
            "type": .string("array"),
            "description": .string(description),
            "items": .object([
                "type": .string("object"),
                "properties": .object([
                    "text": string("This paragraph's text. No newlines."),
                    "style": .object([
                        "type": .string("string"),
                        "enum": .array(ParagraphStyle.allCases.map { .string($0.rawValue) }),
                        "description": .string("Defaults to \"body\" if omitted."),
                    ]),
                ]),
                "required": .array([.string("text")]),
                "additionalProperties": .bool(false),
            ]),
        ])
    }

    private static let confirmHelp = "Must be true. Without it the call is refused."

    // MARK: Reads

    static let status = Tool(
        name: statusName,
        title: "Pages availability and settings",
        description: """
            Checks whether Pages is running and whether this server may automate it. It \
            touches no document.

            Returns both states and the sizes in force: the window pages_get_document \
            reads, the page pages_list_documents returns, the longest result and the \
            deadline of a call.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let documentsList = Tool(
        name: documentsListName,
        title: "List open documents",
        description: """
            Lists the documents that are open in Pages. A file that is not open is not \
            listed: Pages has no library to ask.

            Returns \(defaultDocumentLimit) documents to a page, in name order, each with \
            its page count, whether it was never saved or has unsaved changes, and its id.
            """,
        inputSchema: object(properties: [
            "limit": integer(
                "Maximum number of documents in one page.", range: documentLimitRange,
                default: defaultDocumentLimit),
            "offset": integer(
                """
                Number of documents to skip. A result that does not hold every document \
                says, in its first lines, the offset to pass for the next page.
                """, range: offsetRange, default: 0),
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let get = Tool(
        name: getName,
        title: "Read one open document",
        description: """
            Reads one open document as plain text: Pages has no scriptable form of its \
            formatting. With 'first_page' and 'last_page' (numbered from \
            \(firstPageNumber), both included; one alone runs to the end of the document) \
            it reads those pages in place of the body, at one more Apple event for each \
            page. A page number past the last page is moved to it.

            Returns its path, its page, section, table, image and chart counts, and the \
            first \(defaultMaxCharacters) characters of its body, or of the pages asked \
            for, each under a [page N] heading. A password-protected document is reported \
            as locked.

            Refuses a 'last_page' that comes before 'first_page'.
            """,
        inputSchema: object(
            properties: [
                "id": string(idHelp),
                "character_offset": integer(
                    """
                    Number of characters of the text to skip. A result that does not hold \
                    all of it says, in its first lines, the value to pass for the rest.
                    """, range: offsetRange, default: 0),
                "max_characters": integer(
                    "The most characters of the text to return.", range: maxCharactersRange,
                    default: defaultMaxCharacters),
                "first_page": pageNumber(
                    """
                    Return the text of the pages from this one on, instead of the body. \
                    Without last_page it runs to the last page.
                    """),
                "last_page": pageNumber(
                    """
                    Return the text of the pages up to and including this one, instead of \
                    the body. Without first_page it starts at page \(firstPageNumber).
                    """),
            ],
            required: ["id"]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true,
            openWorldHint: false)
    )

    // MARK: Writes

    static let create = Tool(
        name: createName,
        title: "Create a new document",
        description: """
            Creates a new, unsaved document in Pages, optionally from a named template, \
            with a first body given as 'body' (plain text) or as 'paragraphs' (styled: \
            headings, quotes). Pages saves a new document into iCloud Drive by itself \
            within seconds, whether or not pages_save_document is ever called, and this \
            server cannot delete that file.
            """,
        inputSchema: object(
            properties: [
                "template": string(
                    "Optional template name, exactly as Pages' own template chooser "
                        + "shows it. Omit for a blank document."),
                "body": string(bodyHelp),
                "paragraphs": paragraphsSchema(paragraphsHelp),
            ]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false
        )
    )

    static let open = Tool(
        name: openName,
        title: "Open an existing document",
        description: """
            Opens the Pages document at 'path'. On a password-protected file Pages shows \
            its own prompt and the call blocks until someone answers it in the Pages \
            window: the password cannot be given through this server, and the prompt \
            cannot be foreseen.

            Returns its name, path, page count and id, without its text.
            """,
        inputSchema: object(
            properties: [
                "path": string("Absolute POSIX path to a .pages file. A leading ~ is the home folder.")
            ],
            required: ["path"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let update = Tool(
        name: updateName,
        title: "Append to or replace a document's body",
        description: """
            Changes the body of one open document, as the required 'mode' says: append \
            adds the text to the end exactly as given, with no newline of its own, and \
            keeps what is there; replace discards the whole body and writes the text in \
            its place, which this server cannot undo. The text is given as 'body' (plain) \
            or as 'paragraphs' (styled), exactly one of them.

            Refuses 'paragraphs' with mode=append, and a password-protected document.
            """,
        inputSchema: object(
            properties: [
                "id": string(idHelp),
                "mode": .object([
                    "type": .string("string"),
                    "enum": .array([.string("append"), .string("replace")]),
                    "description": .string(
                        "\"append\" keeps the existing body; \"replace\" discards it. "
                            + "Required — there is deliberately no default."),
                ]),
                "body": string(bodyHelp),
                "paragraphs": paragraphsSchema(
                    "\(paragraphsHelp)\n\nOnly valid with mode=replace."),
            ],
            required: ["id", "mode"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false
        )
    )

    static let save = Tool(
        name: saveName,
        title: "Save a document",
        description: """
            Saves one open document: to where it already lives or, with 'path', to that \
            path in Pages' own format, overwriting a file that is there. Afterwards it \
            checks that the file exists, because Pages can report success on a new path \
            while writing nothing.

            Refuses a document that was never saved when no 'path' is given, and an \
            existing file at the destination without confirm=true.
            """,
        inputSchema: object(
            properties: [
                "id": string(idHelp),
                "path": string(
                    "Optional absolute destination POSIX path; a leading ~ is the home "
                        + "folder. Required if the document has never been saved before."),
                "confirm": boolean(confirmHelp, default: false),
            ],
            required: ["id"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let close = Tool(
        name: closeName,
        title: "Close a document",
        description: """
            Closes one open document and discards its unsaved changes, unless 'saving' is \
            true, which saves it first.

            Refuses 'saving'=true without confirm=true, and 'saving'=true on a document \
            that was never saved, where Pages would show its own save panel and block.
            """,
        inputSchema: object(
            properties: [
                "id": string(idHelp),
                "saving": boolean("Save changes before closing.", default: false),
                "confirm": boolean(confirmHelp, default: false),
            ],
            required: ["id"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)
    )

    static let export = Tool(
        name: exportName,
        title: "Export a document",
        description: """
            Exports one open document to the file 'to' in 'format', and checks afterwards \
            that the file exists. 'to' must end in the extension Pages expects for the \
            format, or Pages writes no file and reports no error: pdf .pdf, word .docx, \
            epub .epub, rtf .rtf, plain_text .txt, pages09 .pages.

            Refuses a destination it cannot write, and an existing file at the \
            destination without confirm=true.
            """,
        inputSchema: object(
            properties: [
                "id": string(idHelp),
                "to": string(
                    "Absolute destination POSIX path (a leading ~ is the home folder), ending "
                        + "in the extension the chosen format requires (see above) — a "
                        + "mismatched extension is refused."),
                "format": .object([
                    "type": .string("string"),
                    "enum": .array(
                        ExportFormat.allCases.map { .string($0.rawValue) }),
                    "description": .string("Destination file format."),
                ]),
                "confirm": boolean(confirmHelp, default: false),
            ],
            required: ["id", "to", "format"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false
        )
    )
}
