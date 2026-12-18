import Foundation
import Testing

@testable import PagesMCPCore

@Suite("The dictionary of the installed Pages", .enabled(if: SdefModel.locate() != nil, "Pages is not installed here"))
struct SdefTests {

    private static let model: SdefModel? = {
        guard let url = SdefModel.locate() else { return nil }
        return try? SdefModel.load(url)
    }()

    private func dictionary() throws -> SdefModel {
        try #require(Self.model, "the scripting dictionary of Pages could not be read")
    }

    private func normalized(_ name: String) -> String { SdefModel.normalized(name) }

    @Test("Every class this server names has the four-character code the dictionary gives it")
    func classCodes() throws {
        let sdef = try dictionary()
        var named = PagesTerms.classes
        named += ItemClass.allCases.map { ($0.sdefName, $0.code) }
        named += TextClass.allCases.map { ($0.sdefName, $0.code) }
        for (name, code) in named {
            #expect(sdef.classes[name]?.code == code.description, "class \(name)")
        }
    }

    private func kindMatches(_ definition: PropertyDefinition, _ types: [String]) -> Bool {
        switch definition.kind {
        case .integer: return types == ["integer"]
        case .real: return types == ["real"]
        case .boolean: return types == ["boolean"]
        case .text: return types.contains("text") && types.allSatisfy { ["text", "number", "date", "boolean", "missing value"].contains($0) }
        case .richText: return types == ["rich text"]
        case .point: return types == ["point"]
        case .color: return types == ["color"]
        case .file: return types == ["file"]
        case .fileOrText: return Set(types) == ["file", "text"]
        case .rectangle: return types == ["rectangle"]
        case .choice(let enumeration): return types == [enumeration.sdefName]
        }
    }

    @Test("Every property is on its class with its code, its type and its access exactly as the dictionary has them")
    func properties() throws {
        let sdef = try dictionary()
        var checked = 0
        for (owner, definitions) in PagesTerms.propertyTerms {
            for definition in definitions {
                guard let found = sdef.property(definition.name, of: owner) else {
                    Issue.record("\(owner) has no property \(definition.name) in the dictionary")
                    continue
                }
                checked += 1
                #expect(found.code == definition.code.description, "\(owner).\(definition.name): code")
                #expect(!found.readOnly == definition.writable, "\(owner).\(definition.name): writable")
                #expect(kindMatches(definition, found.types), "\(owner).\(definition.name): type \(found.types)")
                if definition.creatable && !definition.writable {
                    Issue.record("\(owner).\(definition.name) is made on creation but the dictionary has it read only")
                }
            }
        }
        #expect(checked > 100)
    }

    @Test("Every property that holds another object names the class, the list and the access the dictionary has")
    func references() throws {
        let sdef = try dictionary()
        for (owner, term) in PagesTerms.references {
            let found = try #require(sdef.property(term.name, of: owner), "\(owner).\(term.name)")
            #expect(found.code == term.code.description, "\(owner).\(term.name): code")
            #expect(found.types == [term.target], "\(owner).\(term.name): type")
            #expect(found.isList == term.isList, "\(owner).\(term.name): list")
            #expect(!found.readOnly == term.writable, "\(owner).\(term.name): writable")
        }
    }

    @Test("Every property the dictionary gives a class this server drives is exposed, or named here as left out")
    func nothingIsLeftOut() throws {
        let sdef = try dictionary()
        let leftOut: Set<String> = [
            "iWork item.parent", "group.parent", "cell.column", "cell.row", "row.address", "column.address", "range.name",
        ]
        var exposed: [String: Set<String>] = [:]
        for (owner, definitions) in PagesTerms.propertyTerms { exposed[owner, default: []].formUnion(definitions.map { normalized($0.name) }) }
        for (owner, term) in PagesTerms.references { exposed[owner, default: []].insert(normalized(term.name)) }
        var missing: [String] = []
        for owner in exposed.keys.sorted() where sdef.classes[owner] != nil {
            let names = sdef.chain(of: owner).reduce(into: Set<String>()) { $0.formUnion(exposed[$1.name] ?? []) }
            for declaring in sdef.chain(of: owner) {
                for property in declaring.properties where !names.contains(normalized(property.name)) {
                    let label = "\(declaring.name).\(property.name)"
                    if !leftOut.contains(label) { missing.append("\(owner): \(label)") }
                }
            }
        }
        #expect(missing.isEmpty, "properties of the dictionary that no tool exposes: \(missing)")
    }

    @Test("Every element this server reaches through a container is an element of that container in the dictionary")
    func elements() throws {
        let sdef = try dictionary()
        for (owner, element) in PagesTerms.elementTerms {
            #expect(sdef.holdsElement(element, in: owner), "\(owner) has no element \(element)")
        }
    }

    @Test("Every command is in the dictionary with its event class, event id and each parameter's code")
    func commands() throws {
        let sdef = try dictionary()
        for command in PagesTerms.Commands.all {
            let code = command.eventClass.description + command.eventID.description
            let matches = sdef.commands.filter { $0.name == command.name }
            if command.name == "get" {
                #expect(matches.isEmpty && code == "coregetd")
                #expect(command.parameter("as").description == "rtyp")
                continue
            }
            #expect(!matches.isEmpty, "no command \(command.name)")
            #expect(matches.allSatisfy { $0.code == code }, "command \(command.name): \(code)")
            for (name, parameterCode) in command.parameters {
                #expect(
                    matches.contains { $0.parameters.contains { $0.name == name && $0.code == parameterCode.description } },
                    "command \(command.name) parameter \(name)")
            }
        }
    }

    @Test("Every enumeration is in the dictionary, and each case has the code and name it has there")
    func enumerations() throws {
        let sdef = try dictionary()
        for enumeration in PagesTerms.enumerations {
            let found = try #require(sdef.enumerations[enumeration.sdefName], "\(enumeration.sdefName)")
            for (name, code) in enumeration.cases {
                let match = found.cases.first { normalized($0.name) == normalized(name) }
                #expect(match?.code == code.description, "\(enumeration.sdefName).\(name)")
            }
        }
    }

    @Test("Every record sent to Pages has the code and the field codes the dictionary gives it")
    func records() throws {
        let sdef = try dictionary()
        for record in PagesTerms.records {
            let found = try #require(sdef.records[record.name], "\(record.name)")
            #expect(found.code == record.code.description, "\(record.name)")
            for (name, code) in record.fields {
                #expect(found.fields.contains { $0.name == name && $0.code == code.description }, "\(record.name).\(name)")
            }
            let unused = found.fields.map(\.name).filter { record.fields[$0] == nil }
            #expect(unused.isEmpty, "\(record.name) fields no tool sets: \(unused)")
        }
    }

    @Test("The classes of items this server makes are the ones whose dictionary says a page can hold them")
    func creatableClasses() throws {
        let sdef = try dictionary()
        for itemClass in ItemClass.allCases where itemClass.creatable {
            #expect(sdef.holdsElement(itemClass.sdefName, in: "page"), "\(itemClass.sdefName)")
        }
    }
}
