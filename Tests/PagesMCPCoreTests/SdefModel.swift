import Foundation

struct SdefProperty {
    let name: String
    let code: String
    let readOnly: Bool
    let types: [String]
    let isList: Bool
}

struct SdefParameter {
    let name: String
    let code: String
}

struct SdefCommand {
    let name: String
    let code: String
    let parameters: [SdefParameter]
}

struct SdefEnumerator {
    let name: String
    let code: String
    let synonyms: [String]
}

struct SdefClass {
    var name: String
    var code: String?
    var inherits: String?
    var properties: [SdefProperty] = []
    var elements: [String] = []
}

struct SdefRecord {
    let name: String
    let code: String
    let fields: [SdefParameter]
}

struct SdefModel {
    var classes: [String: SdefClass] = [:]
    var commands: [SdefCommand] = []
    var enumerations: [String: (code: String, cases: [SdefEnumerator])] = [:]
    var records: [String: SdefRecord] = [:]

    static func normalized(_ name: String) -> String {
        name.replacingOccurrences(of: " ", with: "").lowercased()
    }

    static let candidates = [
        "/Applications/Pages Creator Studio.app", "/Applications/Pages.app",
    ]

    static func locate() -> URL? {
        candidates
            .map { URL(fileURLWithPath: $0).appendingPathComponent("Contents/Resources/Pages.sdef") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func load(_ url: URL) throws -> SdefModel {
        var model = SdefModel()
        for suite in try suites(of: url) { model.add(suite) }
        return model
    }

    private static func parse(_ url: URL) throws -> XMLElement {
        let document = try XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement() else { throw CocoaError(.fileReadCorruptFile) }
        return root
    }

    private static func suites(of url: URL) throws -> [XMLElement] {
        let root = try parse(url)
        var found: [XMLElement] = []
        for child in root.children ?? [] {
            guard let element = child as? XMLElement else { continue }
            if element.name == "suite" {
                found.append(element)
            } else if element.name == "xi:include", let reference = element.attribute(forName: "href")?.stringValue,
                let target = URL(string: reference)
            {
                found += try parse(target).elements(forName: "suite")
            }
        }
        return found
    }

    private mutating func add(_ suite: XMLElement) {
        for element in suite.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            switch element.name {
            case "class", "class-extension":
                addClass(element)
            case "command":
                commands.append(
                    SdefCommand(
                        name: element.attribute(forName: "name")?.stringValue ?? "",
                        code: element.attribute(forName: "code")?.stringValue ?? "",
                        parameters: element.elements(forName: "parameter").map(Self.parameter)))
            case "enumeration":
                let name = element.attribute(forName: "name")?.stringValue ?? ""
                let cases = element.elements(forName: "enumerator").map { enumerator in
                    SdefEnumerator(
                        name: enumerator.attribute(forName: "name")?.stringValue ?? "",
                        code: enumerator.attribute(forName: "code")?.stringValue ?? "",
                        synonyms: enumerator.elements(forName: "synonym").compactMap { $0.attribute(forName: "code")?.stringValue })
                }
                enumerations[name] = (element.attribute(forName: "code")?.stringValue ?? "", cases)
            case "record-type":
                let name = element.attribute(forName: "name")?.stringValue ?? ""
                records[name] = SdefRecord(
                    name: name, code: element.attribute(forName: "code")?.stringValue ?? "",
                    fields: element.elements(forName: "property").map(Self.parameter))
            default:
                continue
            }
        }
    }

    private static func parameter(_ element: XMLElement) -> SdefParameter {
        SdefParameter(
            name: element.attribute(forName: "name")?.stringValue ?? "",
            code: element.attribute(forName: "code")?.stringValue ?? "")
    }

    private mutating func addClass(_ element: XMLElement) {
        let extending = element.name == "class-extension"
        let name = element.attribute(forName: extending ? "extends" : "name")?.stringValue ?? ""
        var entry = classes[name] ?? SdefClass(name: name)
        if !extending {
            entry.code = element.attribute(forName: "code")?.stringValue
            entry.inherits = element.attribute(forName: "inherits")?.stringValue
        }
        for property in element.elements(forName: "property") {
            let typeChildren = property.elements(forName: "type").filter { $0.attribute(forName: "hidden")?.stringValue != "yes" }
            var types = typeChildren.compactMap { $0.attribute(forName: "type")?.stringValue }
            var isList = typeChildren.contains { $0.attribute(forName: "list")?.stringValue == "yes" }
            if let single = property.attribute(forName: "type")?.stringValue { types = [single] }
            if property.attribute(forName: "list")?.stringValue == "yes" { isList = true }
            entry.properties.append(
                SdefProperty(
                    name: property.attribute(forName: "name")?.stringValue ?? "",
                    code: property.attribute(forName: "code")?.stringValue ?? "",
                    readOnly: property.attribute(forName: "access")?.stringValue == "r",
                    types: types, isList: isList))
        }
        for contained in element.elements(forName: "element") {
            if let type = contained.attribute(forName: "type")?.stringValue { entry.elements.append(type) }
        }
        classes[name] = entry
    }

    func chain(of className: String) -> [SdefClass] {
        var result: [SdefClass] = []
        var current: String? = className
        while let name = current, let entry = classes[name] {
            result.append(entry)
            current = entry.inherits
        }
        return result
    }

    func property(_ name: String, of className: String) -> SdefProperty? {
        chain(of: className).lazy.compactMap { entry in
            entry.properties.first { Self.normalized($0.name) == Self.normalized(name) }
        }.first
    }

    func allProperties(of className: String) -> [SdefProperty] {
        chain(of: className).flatMap(\.properties)
    }

    func holdsElement(_ element: String, in className: String) -> Bool {
        chain(of: className).contains { $0.elements.contains(element) }
    }

    func className(_ name: String) -> SdefClass? {
        classes.first { Self.normalized($0.key) == Self.normalized(name) }?.value
    }
}
