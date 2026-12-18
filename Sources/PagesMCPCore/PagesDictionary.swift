import Foundation

public struct Enumeration: Sendable {
    public let sdefName: String
    public let name: String
    public let cases: [(name: String, code: Code)]

    public var names: [String] { cases.map(\.name) }

    public func code(for name: String) -> Code? {
        cases.first { $0.name == name }?.code
    }

    public func name(for code: Code) -> String? {
        cases.first { $0.code == code }?.name
    }

    public func code(named name: String) -> Code {
        guard let code = code(for: name) else {
            preconditionFailure("the enumeration '\(sdefName)' has no case '\(name)'")
        }
        return code
    }
}

public enum Kind: Sendable {
    case integer(ClosedRange<Int>)
    case real(ClosedRange<Double>)
    case boolean
    case text
    case point
    case color
    case richText
    case file
    case fileOrText
    case rectangle
    case choice(Enumeration)
}

public struct PropertyDefinition: Sendable {
    public let name: String
    public let code: Code
    public let kind: Kind
    public let writable: Bool
    public let creatable: Bool

    init(_ name: String, _ code: Code, _ kind: Kind, writable: Bool = true, creatable: Bool? = nil) {
        self.name = name
        self.code = code
        self.kind = kind
        self.writable = writable
        self.creatable = creatable ?? writable
    }
}

public struct ReferenceTerm: Sendable {
    public let name: String
    public let code: Code
    public let target: String
    public let isList: Bool
    public let writable: Bool
    public let creatable: Bool

    init(_ name: String, _ code: Code, to target: String, isList: Bool = false, writable: Bool = false, creatable: Bool = false) {
        self.name = name
        self.code = code
        self.target = target
        self.isList = isList
        self.writable = writable
        self.creatable = creatable
    }
}

public struct CommandTerm: Sendable {
    public let name: String
    public let eventClass: Code
    public let eventID: Code
    public let parameters: [String: Code]

    init(_ name: String, _ eventClass: Code, _ eventID: Code, parameters: [String: Code] = [:]) {
        self.name = name
        self.eventClass = eventClass
        self.eventID = eventID
        self.parameters = parameters
    }

    public func parameter(_ parameterName: String) -> Code {
        guard let code = parameters[parameterName] else {
            preconditionFailure("the command '\(name)' has no parameter '\(parameterName)'")
        }
        return code
    }

    public func event(
        direct: EventValue? = nil, _ fields: [(String, EventValue)] = [], subject: Specifier? = nil
    ) -> ScriptEvent {
        ScriptEvent(
            eventClass, eventID, direct: direct, fields.map { RecordField(parameter($0.0), $0.1) }, subject: subject)
    }
}

public struct RecordTerm: Sendable {
    public let name: String
    public let code: Code
    public let fields: [String: Code]

    init(_ name: String, _ code: Code, fields: [String: Code]) {
        self.name = name
        self.code = code
        self.fields = fields
    }

    public func field(_ fieldName: String) -> Code {
        guard let code = fields[fieldName] else {
            preconditionFailure("the record '\(name)' has no field '\(fieldName)'")
        }
        return code
    }
}

public enum PagesTerms {

    static let application = Code("capp")
    static let document = Code("docu")
    static let window = Code("cwin")
    static let template = Code("tmpl")
    static let page = Code("cPag")
    static let section = Code("cSec")
    static let richText = Code("rtxt")
    static let paragraph = Code("cpar")
    static let word = Code("cwor")
    static let character = Code("cha ")
    static let placeholderText = Code("cpla")
    static let item = Code("fmti")
    static let table = Code("NmTb")
    static let row = Code("NMRw")
    static let column = Code("NMCo")
    static let cell = Code("NmCl")
    static let range = Code("NmCR")

    static let classes: [(name: String, code: Code)] = [
        ("application", application), ("document", document), ("window", window), ("template", template),
        ("page", page), ("section", section), ("rich text", richText), ("paragraph", paragraph),
        ("word", word), ("character", character), ("placeholder text", placeholderText),
        ("iWork item", item), ("table", table), ("row", row), ("column", column), ("cell", cell),
        ("range", range),
    ]

    static let coreSuite = Code("core")
    static let pagesSuite = Code("Pgst")
    static let iWorkSuite = Code("NmTb")
    static let standardSuite = Code("aevt")

    static let unicodeText = Code("utxt")
    static let end = Code("end ")
    static let before = Code("befo")
    static let after = Code("afte")

    enum Commands {
        static let get = CommandTerm("get", coreSuite, "getd", parameters: ["as": "rtyp"])
        static let set = CommandTerm("set", coreSuite, "setd", parameters: ["to": "data"])
        static let delete = CommandTerm("delete", coreSuite, "delo")
        static let count = CommandTerm("count", coreSuite, "cnte", parameters: ["each": "kocl"])
        static let make = CommandTerm(
            "make", coreSuite, "crel",
            parameters: ["new": "kocl", "at": "insh", "with data": "data", "with properties": "prdt"])
        static let open = CommandTerm("open", standardSuite, "odoc")
        static let print = CommandTerm(
            "print", standardSuite, "pdoc", parameters: ["with properties": "prdt", "print dialog": "pdlg"])
        static let close = CommandTerm("close", coreSuite, "clos", parameters: ["saving": "savo", "saving in": "kfil"])
        static let save = CommandTerm("save", coreSuite, "save", parameters: ["in": "kfil", "as": "fltp"])
        static let export = CommandTerm(
            "export", pagesSuite, "expo", parameters: ["to": "pfil", "as": "exft", "with properties": "expr"])
        static let setPassword = CommandTerm(
            "set password", iWorkSuite, "Pset",
            parameters: ["to": "Pdoc", "hint": "Phin", "saving in keychain": "Pkch"])
        static let removePassword = CommandTerm("remove password", iWorkSuite, "Pdel", parameters: ["from": "Pdoc"])
        static let clear = CommandTerm("clear", iWorkSuite, "CLR ")
        static let merge = CommandTerm("merge", "NMTb", "MRGE")
        static let unmerge = CommandTerm("unmerge", iWorkSuite, "SpUm")
        static let sort = CommandTerm(
            "sort", iWorkSuite, "SORT", parameters: ["by": "NMsb", "direction": "NMsd", "in rows": "NMCr"])

        static let all = [
            get, set, delete, count, make, open, print, close, save, export, setPassword, removePassword,
            clear, merge, unmerge, sort,
        ]
    }

    static let exportOptions = RecordTerm(
        "export options", "Pxop",
        fields: [
            "title": "Pxet", "author": "Pxea", "genre": "Pxeg", "language": "Pxel", "publisher": "Pxep",
            "cover": "Pxec", "fixed layout": "Pxef", "password": "PxPW", "password hint": "PxPH",
            "image quality": "PxPI", "include comments": "PxRC", "include annotations": "PxRA",
        ])
    static let printSettings = RecordTerm(
        "print settings", "pset",
        fields: [
            "copies": "lwcp", "collating": "lwcl", "starting page": "lwfp", "ending page": "lwlp",
            "pages across": "lwla", "pages down": "lwld", "requested print time": "lwqt",
            "error handling": "lweh", "fax number": "faxn",
            "target printer": "trpr",
        ])
    static let records = [exportOptions, printSettings]

    static func enumeration(_ name: String, sdef: String, _ cases: [(String, Code)]) -> Enumeration {
        Enumeration(sdefName: sdef, name: name, cases: cases.map { (name: $0.0, code: $0.1) })
    }

    static let saveOptions = enumeration("saving", sdef: "save options", [("yes", "yes "), ("no", "no  ")])
    static let saveFormats = enumeration("as", sdef: "saveable file format", [("pagesFormat", "Pgff")])
    static let exportFormats = enumeration(
        "as", sdef: "export format",
        [
            ("pdf", "Ppdf"), ("microsoftWord", "Pwrd"), ("epub", "Pepu"),
            ("unformattedText", "Ptxf"), ("formattedText", "Prtf"), ("pages09", "PPag"),
        ])
    static let exportExtensions: [String: [String]] = [
        "pdf": ["pdf"], "microsoftWord": ["docx"], "epub": ["epub"],
        "unformattedText": ["txt", "text"], "formattedText": ["rtf", "rtfd"], "pages09": ["pages"],
    ]
    static let imageQualities = enumeration(
        "imageQuality", sdef: "image quality", [("good", "PgP0"), ("better", "PgP1"), ("best", "PgP2")])
    static let sortDirections = enumeration(
        "direction", sdef: "NMSD", [("ascending", "ascn"), ("descending", "dscn")])
    static let horizontalAlignments = enumeration(
        "alignment", sdef: "tAHT",
        [
            ("autoAlign", "aaut"), ("center", "actr"), ("justify", "ajst"), ("left", "alft"),
            ("right", "arit"),
        ])
    static let verticalAlignments = enumeration(
        "verticalAlignment", sdef: "tAVT", [("bottom", "avbt"), ("center", "actr"), ("top", "avtp")])
    static let cellFormats = enumeration(
        "format", sdef: "NMCT",
        [
            ("automatic", "faut"), ("checkbox", "fcch"), ("currency", "fcur"),
            ("dateAndTime", "fdtm"), ("fraction", "ffra"), ("number", "nmbr"),
            ("percent", "fper"), ("popUpMenu", "fcpp"), ("scientific", "fsci"),
            ("slider", "fcsl"), ("stepper", "fcst"), ("text", "ctxt"), ("duration", "fdur"),
            ("rating", "frat"), ("numeralSystem", "fcns"),
        ])
    static let fillOptions = enumeration(
        "backgroundFillType", sdef: "item fill options",
        [
            ("noFill", "fino"), ("colorFill", "fico"), ("gradientFill", "figr"),
            ("advancedGradientFill", "fiag"), ("imageFill", "fiim"), ("advancedImageFill", "fiai"),
        ])
    static let repetitionMethods = enumeration(
        "repetitionMethod", sdef: "playback repetition method",
        [("none", "mvrn"), ("loop", "mvlp"), ("loopBackAndForth", "mvbf")])
    static let errorHandling = enumeration(
        "errorHandling", sdef: "printing error handling", [("standard", "lwst"), ("detailed", "lwdt")])
    static let enumerations = [
        saveOptions, saveFormats, exportFormats, imageQualities, sortDirections, horizontalAlignments,
        verticalAlignments, cellFormats, fillOptions, repetitionMethods, errorHandling,
    ]

    static let percent = Kind.integer(0...100)
    static let degrees = Kind.integer(0...359)
    static let length = Kind.integer(0...100_000)

    static let applicationProperties: [PropertyDefinition] = [
        PropertyDefinition("name", "pnam", .text, writable: false),
        PropertyDefinition("version", "vers", .text, writable: false),
        PropertyDefinition("frontmost", "pisf", .boolean, writable: false),
    ]
    static let name = applicationProperties[0].code
    static let version = applicationProperties[1].code
    static let frontmost = applicationProperties[2].code

    static let documentProperties: [PropertyDefinition] = [
        PropertyDefinition("id", "ID  ", .text, writable: false),
        PropertyDefinition("name", "pnam", .text, writable: false),
        PropertyDefinition("modified", "imod", .boolean, writable: false),
        PropertyDefinition("file", "file", .file, writable: false),
        PropertyDefinition("passwordProtected", "pwpt", .boolean, writable: false),
        PropertyDefinition("documentBody", "pDbo", .boolean, writable: false),
        PropertyDefinition("facingPages", "pFPa", .boolean),
    ]
    static let identifier = documentProperties[0].code
    static let modified = documentProperties[2].code
    static let file = documentProperties[3].code
    static let fileName: Code = "atfn"
    static let imageDescription: Code = "dscr"
    static let passwordProtected = documentProperties[4].code
    static let documentBody = documentProperties[5].code
    static let facingPages = documentProperties[6].code

    static let bodyTextProperty = PropertyDefinition("bodyText", "pTxt", .richText)
    static let bodyText = bodyTextProperty.code
    static let objectTextProperty = PropertyDefinition("objectText", "pDTx", .richText)
    static let objectText = objectTextProperty.code

    static let documentTemplate = ReferenceTerm("documentTemplate", "Tmpl", to: "template", creatable: true)
    static let currentPage = ReferenceTerm("currentPage", "pCpa", to: "page")
    static let selection = ReferenceTerm("selection", "sele", to: "iWork item", isList: true, writable: true)
    static let windowDocument = ReferenceTerm("document", "docu", to: "document")
    static let tableCellRange = ReferenceTerm("cellRange", "NMTc", to: "range")
    static let tableSelectionRange = ReferenceTerm("selectionRange", "NMTs", to: "range", writable: true)
    static let references: [(owner: String, term: ReferenceTerm)] = [
        ("document", documentTemplate), ("document", currentPage), ("document", selection),
        ("window", windowDocument), ("table", tableCellRange), ("table", tableSelectionRange),
    ]

    static let templateProperties: [PropertyDefinition] = [
        PropertyDefinition("id", "ID  ", .text, writable: false),
        PropertyDefinition("name", "pnam", .text, writable: false),
    ]

    static let itemCommon: [PropertyDefinition] = [
        PropertyDefinition("height", "sith", length),
        PropertyDefinition("locked", "pLck", .boolean),
        PropertyDefinition("position", "sipo", .point),
        PropertyDefinition("width", "sitw", length),
    ]
    static let reflection: [PropertyDefinition] = [
        PropertyDefinition("reflectionShowing", "sirs", .boolean),
        PropertyDefinition("reflectionValue", "sirv", percent),
    ]
    static let rotation = PropertyDefinition("rotation", "siro", degrees)
    static let opacity = PropertyDefinition("opacity", "pSOp", percent)
    static let backgroundFillType = PropertyDefinition(
        "backgroundFillType", "bkft", .choice(fillOptions), writable: false)

    static let tableProperties: [PropertyDefinition] = [
        PropertyDefinition("name", "pnam", .text),
        PropertyDefinition("rowCount", "NmTr", .integer(1...100_000)),
        PropertyDefinition("columnCount", "NmTc", .integer(1...100_000)),
        PropertyDefinition("headerRowCount", "NmHr", .integer(0...100_000)),
        PropertyDefinition("headerColumnCount", "NmHC", .integer(0...100_000)),
        PropertyDefinition("footerRowCount", "NmFr", .integer(0...100_000)),
    ]

    static let rangeFormatting: [PropertyDefinition] = [
        PropertyDefinition("fontName", "NMfn", .text),
        PropertyDefinition("fontSize", "NMfs", .real(1...10_000)),
        PropertyDefinition("format", "NMCT", .choice(cellFormats)),
        PropertyDefinition("alignment", "texA", .choice(horizontalAlignments)),
        PropertyDefinition("verticalAlignment", "txVA", .choice(verticalAlignments)),
        PropertyDefinition("textColor", "texC", .color),
        PropertyDefinition("backgroundColor", "ceBC", .color),
        PropertyDefinition("textWrap", "wrap", .boolean),
    ]

    static let cellValue = PropertyDefinition("value", "NMCv", .text)
    static let cellContents: [PropertyDefinition] = [
        cellValue,
        PropertyDefinition("formattedValue", "NMfv", .text, writable: false),
        PropertyDefinition("formula", "NMCf", .text, writable: false),
    ]
    static let rowHeight = PropertyDefinition("height", "sith", .real(Configuration.sizeRange))
    static let columnWidth = PropertyDefinition("width", "sitw", .real(Configuration.sizeRange))

    static let textProperties: [PropertyDefinition] = [
        PropertyDefinition("font", "font", .text),
        PropertyDefinition("size", "ptsz", .real(1...10_000)),
        PropertyDefinition("color", "colr", .color),
    ]
    static let placeholderTag = PropertyDefinition("tag", "cplt", .text)

    static let windowProperties: [PropertyDefinition] = [
        PropertyDefinition("name", "pnam", .text, writable: false),
        PropertyDefinition("id", "ID  ", .integer(0...Int(Int32.max)), writable: false),
        PropertyDefinition("index", "pidx", .integer(1...10_000)),
        PropertyDefinition("bounds", "pbnd", .rectangle),
        PropertyDefinition("closeable", "hclb", .boolean, writable: false),
        PropertyDefinition("miniaturizable", "ismn", .boolean, writable: false),
        PropertyDefinition("miniaturized", "pmnd", .boolean),
        PropertyDefinition("resizable", "prsz", .boolean, writable: false),
        PropertyDefinition("visible", "pvis", .boolean),
        PropertyDefinition("zoomable", "iszm", .boolean, writable: false),
        PropertyDefinition("zoomed", "pzum", .boolean),
        PropertyDefinition("twoUp", "p2Up", .boolean),
    ]

    static var propertyTerms: [(owner: String, properties: [PropertyDefinition])] {
        [
            ("application", applicationProperties),
            ("document", documentProperties + [bodyTextProperty]),
            ("window", windowProperties),
            ("template", templateProperties),
            ("section", [bodyTextProperty]),
            ("page", [bodyTextProperty]),
            ("table", tableProperties),
            ("range", rangeFormatting),
            ("cell", cellContents),
            ("row", [rowHeight]),
            ("column", [columnWidth]),
        ]
            + ItemClass.allCases.map { ($0.sdefName, $0.properties) }
            + TextClass.allCases.map { ($0.sdefName, $0.properties) }
    }

    static let elementTerms: [(owner: String, element: String)] =
        [
            ("application", "document"), ("application", "template"), ("application", "window"),
            ("document", "page"), ("document", "section"),
            ("section", "page"),
            ("table", "cell"), ("table", "row"), ("table", "column"), ("table", "range"),
            ("rich text", "paragraph"), ("rich text", "word"), ("rich text", "character"),
            ("rich text", "placeholder text"), ("paragraph", "placeholder text"),
        ]
        + ItemClass.allCases.flatMap { itemClass in
            ["document", "section", "page"].map { ($0, itemClass.sdefName) }
        }
}

public enum ItemClass: String, Sendable, CaseIterable {
    case shape, textItem, line, table, chart, image, movie, audioClip, group

    public var sdefName: String {
        switch self {
        case .textItem: return "text item"
        case .audioClip: return "audio clip"
        default: return rawValue
        }
    }

    public var code: Code {
        switch self {
        case .shape: return "sshp"
        case .textItem: return "shtx"
        case .line: return "iWln"
        case .table: return "NmTb"
        case .chart: return "shct"
        case .image: return "imag"
        case .movie: return "shmv"
        case .audioClip: return "shau"
        case .group: return "igrp"
        }
    }

    public var creatable: Bool {
        switch self {
        case .shape, .textItem, .line, .table, .chart, .image: return true
        case .movie, .audioClip, .group: return false
        }
    }

    public static var creatableNames: [String] { allCases.filter(\.creatable).map(\.rawValue) }

    public var properties: [PropertyDefinition] {
        let common = PagesTerms.itemCommon
        let reflection = PagesTerms.reflection
        switch self {
        case .shape:
            return common + [PagesTerms.backgroundFillType, PagesTerms.objectTextProperty]
                + reflection + [PagesTerms.rotation, PagesTerms.opacity]
        case .textItem:
            return common + [PagesTerms.backgroundFillType, PagesTerms.objectTextProperty,
                             PagesTerms.opacity] + reflection + [PagesTerms.rotation]
        case .line:
            return common + [
                PropertyDefinition("endPoint", "lnep", .point),
                PropertyDefinition("startPoint", "lnsp", .point),
            ] + reflection + [PagesTerms.rotation]
        case .image:
            return common + [
                PropertyDefinition("description", "dscr", .text),
                PropertyDefinition("file", "file", .file, writable: false),
                PropertyDefinition("fileName", PagesTerms.fileName, .fileOrText),
                PagesTerms.opacity,
            ] + reflection + [PagesTerms.rotation]
        case .movie:
            return common + [
                PropertyDefinition("fileName", PagesTerms.fileName, .fileOrText),
                PropertyDefinition("movieVolume", "mvol", PagesTerms.percent),
                PagesTerms.opacity,
            ] + reflection + [
                PropertyDefinition("repetitionMethod", "mvrp", .choice(PagesTerms.repetitionMethods)),
                PagesTerms.rotation,
            ]
        case .audioClip:
            return common + [
                PropertyDefinition("fileName", PagesTerms.fileName, .fileOrText),
                PropertyDefinition("clipVolume", "avol", PagesTerms.percent),
                PropertyDefinition("repetitionMethod", "mvrp", .choice(PagesTerms.repetitionMethods)),
            ]
        case .chart:
            return common
        case .table:
            return common + PagesTerms.tableProperties
        case .group:
            return [
                PropertyDefinition("height", "sith", PagesTerms.length),
                PropertyDefinition("position", "sipo", .point),
                PropertyDefinition("width", "sitw", PagesTerms.length),
                PagesTerms.rotation,
            ]
        }
    }

    public static let listedProperties = ["locked", "position", "width", "height"]
    public static let namingProperties = ["objectText", "description"]
}

public enum TextClass: String, Sendable, CaseIterable {
    case paragraph, word, character, placeholderText

    public var sdefName: String {
        self == .placeholderText ? "placeholder text" : rawValue
    }

    public var code: Code {
        switch self {
        case .paragraph: return PagesTerms.paragraph
        case .word: return PagesTerms.word
        case .character: return PagesTerms.character
        case .placeholderText: return PagesTerms.placeholderText
        }
    }

    public var properties: [PropertyDefinition] {
        self == .placeholderText
            ? PagesTerms.textProperties + [PagesTerms.placeholderTag] : PagesTerms.textProperties
    }
}
