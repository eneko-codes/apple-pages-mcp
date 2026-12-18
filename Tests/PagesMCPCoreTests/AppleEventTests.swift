import CoreServices
import Foundation
import Testing

@testable import PagesMCPCore

@Suite("Apple events")
struct AppleEventTests {

    @Test("A four-character code reads back as the text it was made from")
    func codes() {
        #expect(Code("pTxt").description == "pTxt")
        #expect(Code("cha ").raw == 0x6368_6120)
    }

    @Test("A specifier is encoded as an object specifier and decoded to the same specifier")
    func specifierRoundTrip() throws {
        let paragraph = Specifier.application
            .element(PagesTerms.document, 2).element(PagesTerms.page, 3)
            .property(PagesTerms.bodyText).element(PagesTerms.paragraph, 4)
        let descriptor = Descriptors.descriptor(for: paragraph)
        #expect(descriptor.descriptorType == DescType(typeObjectSpecifier))
        guard case .specifier(let decoded) = Descriptors.value(of: descriptor) else {
            Issue.record("not a specifier")
            return
        }
        #expect(decoded == paragraph)
    }

    @Test("Every element of a class, a named element and a property survive the round trip")
    func otherSelectors() {
        let all = Specifier.application.every(PagesTerms.window).property(PagesTerms.identifier)
        let named = Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.table, 1).named(PagesTerms.range, "A1:B2")
        for specifier in [all, named] {
            #expect(Descriptors.value(of: Descriptors.descriptor(for: specifier)) == .specifier(specifier))
        }
    }

    @Test("A document element carries the container, the wanted class, the index form and the index")
    func specifierKeys() throws {
        let descriptor = Descriptors.descriptor(for: Specifier.application.element(PagesTerms.document, 2))
        #expect(descriptor.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == PagesTerms.document.raw)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("indx").raw)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyData))?.int32Value == 2)
        #expect(descriptor.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeNull))
    }

    @Test("A property specifier asks for the property by its code")
    func propertyKeys() {
        let descriptor = Descriptors.descriptor(for: Specifier.application.element(PagesTerms.document, 1).property(PagesTerms.name))
        #expect(descriptor.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == UInt32(typeProperty))
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("prop").raw)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == PagesTerms.name.raw)
    }

    @Test("An insertion location carries its position and the element it is relative to")
    func insertion() {
        let descriptor = Descriptors.descriptor(
            for: .insertion(position: PagesTerms.end, of: Specifier.application.element(PagesTerms.document, 1).every(PagesTerms.page)))
        #expect(descriptor.descriptorType == DescType(typeInsertionLoc))
        #expect(descriptor.forKeyword(Code("kpos").raw)?.enumCodeValue == PagesTerms.end.raw)
        #expect(descriptor.forKeyword(Code("kobj").raw)?.descriptorType == DescType(typeObjectSpecifier))
    }

    @Test("A date is read in its three forms and shown with the clock of its zone; one that does not exist is refused")
    func dates() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Paris"))
        let day = try #require(Format.parseDate("2027-03-09", in: zone))
        #expect(Format.date(day, in: zone) == "2027-03-09T00:00:00+01:00")
        #expect(Format.parseDate("2027-03-09T00:00", in: zone) == day)
        #expect(Format.parseDate("2027-03-08T23:00:00Z", in: zone) == day)
        for absent in ["2027-02-30", "2027-03-28T02:30", "2027-13-01", "2027-03-09T25:00", "2027-3-9", "", "2027-02-30T10:00:00+01:00"] {
            #expect(Format.parseDate(absent, in: zone) == nil, "\(absent)")
        }
    }

    @Test("A cell date shows its own clock although the app applies the offset of now to every date", arguments: [
        ("Europe/Paris", "2026-12-17T12:00", "2027-07-01"), ("Europe/Paris", "2026-12-17T12:00", "2027-03-28T12:00"),
        ("Europe/Paris", "2026-12-17T12:00", "2027-01-15T12:00"), ("Europe/Paris", "2027-07-01T12:00", "2027-01-15"),
        ("Europe/Paris", "2027-07-01T12:00", "2027-08-12T09:00"), ("Pacific/Auckland", "2026-12-17T12:00", "2027-07-01T12:00"),
        ("Asia/Tokyo", "2026-12-17T12:00", "2027-07-01"),
    ])
    func cellDates(_ identifier: String, _ today: String, _ text: String) throws {
        let zone = try #require(TimeZone(identifier: identifier))
        let clock = CellClock(zone: zone, now: try #require(Format.parseDate(today, in: zone)))
        let wanted = try #require(Format.parseDate(text, in: zone))
        let sent = clock.sent(for: wanted)
        let shown = Format.date(sent.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: clock.now))), in: try #require(TimeZone(secondsFromGMT: 0)))
        #expect(shown.hasPrefix(text))
        #expect(clock.shown(by: sent) == wanted)
    }

    @Test("The subject travels as the event's subject attribute, the application included")
    func subject() {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.example.absent")
        for (subject, type) in [(Specifier.application, typeNull), (.application.element(PagesTerms.document, 1), typeObjectSpecifier)] {
            let event = Descriptors.event(for: ScriptEvent("core", "crel", subject: subject), target: target)
            #expect(event.attributeDescriptor(forKeyword: Code("subj").raw)?.descriptorType == DescType(type))
        }
        let plain = Descriptors.event(for: ScriptEvent("core", "getd"), target: target)
        #expect(plain.attributeDescriptor(forKeyword: Code("subj").raw) == nil)
    }

    @Test("Values round-trip through descriptors", arguments: [
        EventValue.boolean(true), .integer(42), .real(1.5), .text("Äh ü"), .type("pTxt"), .enumerated("ascn"),
        .list([.integer(1), .text("x")]), .record([RecordField("pnam", .text("n"))]),
    ])
    func values(_ value: EventValue) {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: value)) == value)
    }

    @Test("A missing value is encoded as the missing-value type and decoded back")
    func missing() {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: .missing)) == .missing)
    }

    @Test("A complete event holds its class, id, target, direct object and parameters")
    func event() {
        let event = ScriptEvent(
            Code("core"), Code("setd"), direct: .specifier(Specifier.application.element(PagesTerms.document, 1)),
            [RecordField("data", .text("x"))])
        let descriptor = Descriptors.event(for: event, target: NSAppleEventDescriptor(bundleIdentifier: "com.apple.Pages"))
        #expect(descriptor.eventClass == Code("core").raw)
        #expect(descriptor.eventID == Code("setd").raw)
        #expect(descriptor.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.descriptorType == DescType(typeObjectSpecifier))
        #expect(descriptor.paramDescriptor(forKeyword: Code("data").raw)?.stringValue == "x")
    }

    @Test("A color is a list of three integers, a point a list of two")
    func colorAndPoint() throws {
        let arguments = Arguments(["color": [0, 65_535, 70_000], "position": [1.5, 2]])
        let color = try arguments.eventValue(for: PagesTerms.textProperties[2], argument: "color")
        #expect(color == .list([.integer(0), .integer(65_535), .integer(65_535)]))
        #expect(arguments.notices.count == 1)
        let point = try arguments.eventValue(for: ItemClass.shape.properties[2], argument: "position")
        #expect(point == .list([.real(1.5), .real(2)]))
    }

    @Test("A cell range is parsed, ordered and listed row by row")
    func cellRange() throws {
        let range = try #require(CellRange("c3:a1"))
        #expect(range.name == "A1:C3")
        #expect(range.cellCount == 9)
        #expect(range.cellAddresses().prefix(4) == ["A1", "B1", "C1", "A2"])
        #expect(CellRange("b2")?.name == "B2")
        #expect(CellRange("AA10")?.firstColumn == 27)
        #expect(CellRange("A0") == nil)
        #expect(CellRange("1A") == nil)
        #expect(CellRange("A1:B2:C3") == nil)
    }
}
