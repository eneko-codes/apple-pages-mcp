import Foundation

/// One row of `pages_list_documents`: only what the listing shows, because each field is
/// one more Apple event for every open document.
public struct DocumentListing: Sendable, Equatable {
    public let identifier: String
    public let name: String
    /// `nil` for a document that has never been saved.
    public let path: String?
    public let pageCount: Int
    public let isPasswordProtected: Bool
    public let isModified: Bool

    public init(
        identifier: String, name: String, path: String?, pageCount: Int,
        isPasswordProtected: Bool, isModified: Bool
    ) {
        self.identifier = identifier
        self.name = name
        self.path = path
        self.pageCount = pageCount
        self.isPasswordProtected = isPasswordProtected
        self.isModified = isModified
    }
}

/// What Pages reports about one open document, without its text.
public struct DocumentSummary: Sendable, Equatable {
    public let identifier: String
    public let name: String
    /// `nil` for a document that has never been saved — a different fact from an empty
    /// path, which Pages never actually reports.
    public let path: String?
    public let pageCount: Int
    public let sectionCount: Int
    public let tableCount: Int
    public let imageCount: Int
    public let chartCount: Int
    public let isPasswordProtected: Bool
    public let hasFacingPages: Bool
    public let isModified: Bool
    public let templateName: String?

    public init(
        identifier: String, name: String, path: String?, pageCount: Int, sectionCount: Int,
        tableCount: Int, imageCount: Int, chartCount: Int, isPasswordProtected: Bool,
        hasFacingPages: Bool, isModified: Bool, templateName: String?
    ) {
        self.identifier = identifier
        self.name = name
        self.path = path
        self.pageCount = pageCount
        self.sectionCount = sectionCount
        self.tableCount = tableCount
        self.imageCount = imageCount
        self.chartCount = chartCount
        self.isPasswordProtected = isPasswordProtected
        self.hasFacingPages = hasFacingPages
        self.isModified = isModified
        self.templateName = templateName
    }
}

public struct DocumentDetail: Sendable, Equatable {
    public let summary: DocumentSummary
    /// The document's whole body, coerced to plain text, or `nil` when it was not read.
    /// Pages' own dictionary types `body text` as rich text; this server only ever reads
    /// and writes the plain-text coercion of it, because Pages' scripting dictionary
    /// exposes no string form of the formatting.
    public let bodyText: String?
    /// One plain-text string per page that was read, in document order, from the first
    /// page asked for. `nil` means "not requested", a different fact from "the document has
    /// one empty page".
    public let pageTexts: [String]?
    /// `false` when the read stopped at its character budget before the last page asked
    /// for: the text goes on past the last entry of `pageTexts`.
    public let pagesComplete: Bool

    public init(
        summary: DocumentSummary, bodyText: String?, pageTexts: [String]? = nil,
        pagesComplete: Bool = true
    ) {
        self.summary = summary
        self.bodyText = bodyText
        self.pageTexts = pageTexts
        self.pagesComplete = pagesComplete
    }

    public var identifier: String { summary.identifier }
    public var name: String { summary.name }
}

/// What `PageStore.fetch` reads besides what Pages reports about the document. Each text
/// is a whole-body or per-page Apple event, so a tool asks only for the one it shows.
public enum DocumentContent: Sendable, Equatable {
    /// Nothing but the facts: name, path, counts, whether it is locked.
    case none
    case body
    /// The text of the pages in this range that exist, numbered from one. The range may
    /// run past the last page, and a range that starts past it yields no page at all.
    /// Reading stops after the page that brings the text read to `characterBudget`
    /// characters, since a window never shows more than that: each page is one Apple event.
    case pages(ClosedRange<Int>, characterBudget: Int)
}

public struct DocumentDraft: Sendable, Equatable {
    public var templateName: String?
    public var initialBodyText: String?
    /// An alternative to `initialBodyText`: one entry per paragraph, each carrying its own
    /// style. Mutually exclusive with `initialBodyText` — the dispatch layer enforces that,
    /// not this type.
    public var paragraphs: [StyledParagraph]?

    public init(
        templateName: String? = nil, initialBodyText: String? = nil,
        paragraphs: [StyledParagraph]? = nil
    ) {
        self.templateName = templateName
        self.initialBodyText = initialBodyText
        self.paragraphs = paragraphs
    }
}

/// A named *look* for one paragraph, backed by a fixed font/size/color preset — the only
/// three properties Pages' own dictionary exposes on a paragraph of rich text. This is
/// deliberately not the same thing as one of Pages' own named paragraph styles (Title,
/// Heading, Body — the ones in its Format sidebar, with a dropdown and a "*" marking a
/// local override): re-verified live, twice, that no such thing is scriptable by any
/// name — `style` resolves to an unrelated, generic Cocoa text-run property (bold/italic/
/// underline flags) that Pages refuses to set to anything at all, and `paragraph style` /
/// `class` are not recognised as properties. A paragraph given one of these presets will
/// not appear in a Table of Contents, which Pages builds from its own named heading
/// styles, and will not respond to a theme change — it is indistinguishable, to Pages
/// itself, from selecting text and changing its font by hand. `quote` is likewise an
/// approximation (italic, grey) standing in for a real block quote, because Pages'
/// dictionary has no indent or rule property to draw one with.
///
/// Presets are fixed constants, not something a caller tunes: what "heading2" looks like
/// is not a judgment call once decided once, the same way a stylesheet is not re-litigated
/// per document.
public enum ParagraphStyle: String, Sendable, Equatable, CaseIterable {
    case title
    case heading1
    case heading2
    case heading3
    case quote
    case body

    public struct Preset: Sendable {
        public let font: String
        public let size: Double
        /// `nil` means "Pages' own default text color" — only `quote` overrides it.
        public let color: (red: Double, green: Double, blue: Double)?
    }

    public var preset: Preset {
        switch self {
        case .title: return Preset(font: "Helvetica-Bold", size: 28, color: nil)
        case .heading1: return Preset(font: "Helvetica-Bold", size: 22, color: nil)
        case .heading2: return Preset(font: "Helvetica-Bold", size: 17, color: nil)
        case .heading3: return Preset(font: "Helvetica-Bold", size: 14, color: nil)
        case .quote: return Preset(font: "Helvetica-Oblique", size: 12, color: (0.35, 0.35, 0.35))
        case .body: return Preset(font: "Helvetica", size: 12, color: nil)
        }
    }
}

public struct StyledParagraph: Sendable, Equatable {
    public var text: String
    public var style: ParagraphStyle

    public init(text: String, style: ParagraphStyle = .body) {
        self.text = text
        self.style = style
    }
}

/// What `pages_update_document` does with the text it is given.
///
/// Required on the tool, with no default — the same reasoning as Notes' `update_note`:
/// silently replacing a document's whole body by accident is this server's most
/// expensive possible mistake, and a default would make it the outcome of forgetting an
/// argument.
public enum BodyUpdateMode: String, Sendable, Equatable {
    case append
    case replace
}

/// A destination format for `pages_export_document`. Every case here is a real entry in Pages'
/// own `export format` enumeration — nothing invented, nothing Pages cannot actually
/// produce.
public enum ExportFormat: String, Sendable, Equatable, CaseIterable {
    case pdf
    case word
    case epub
    case rtf
    case plainText = "plain_text"
    case pages09

    /// The extension Pages expects on the destination. Pages' `export` does not check it:
    /// given another one it writes no file and reports no error, verified against the
    /// running app, so the tool refuses a mismatch before sending anything.
    public var fileExtension: String {
        switch self {
        case .pdf: return "pdf"
        case .word: return "docx"
        case .epub: return "epub"
        case .rtf: return "rtf"
        case .plainText: return "txt"
        case .pages09: return "pages"
        }
    }
}
