import CoreServices
import Foundation

enum Descriptors {

    static let objectDesiredClass = OSType(keyAEDesiredClass)
    static let objectContainer = OSType(keyAEContainer)
    static let objectForm = OSType(keyAEKeyForm)
    static let objectData = OSType(keyAEKeyData)
    static let formIndex = Code("indx")
    static let formName = Code("name")
    static let formProperty = Code("prop")
    static let missingValue = Code("msng")
    static let allOrdinal = Code("all ")
    static let insertionPosition = Code("kpos")
    static let insertionObject = Code("kobj")
    static let subjectAttribute = Code("subj")

    static func descriptor(for value: EventValue) -> NSAppleEventDescriptor {
        switch value {
        case .missing:
            return NSAppleEventDescriptor(typeCode: missingValue.raw)
        case .boolean(let flag):
            return NSAppleEventDescriptor(boolean: flag)
        case .integer(let number):
            if let narrow = Int32(exactly: number) { return NSAppleEventDescriptor(int32: narrow) }
            return NSAppleEventDescriptor(double: Double(number))
        case .real(let number):
            return NSAppleEventDescriptor(double: number)
        case .text(let text):
            return NSAppleEventDescriptor(string: text)
        case .date(let date):
            return NSAppleEventDescriptor(date: date)
        case .file(let path):
            return NSAppleEventDescriptor(fileURL: URL(fileURLWithPath: path))
        case .type(let code):
            return NSAppleEventDescriptor(typeCode: code.raw)
        case .enumerated(let code):
            return NSAppleEventDescriptor(enumCode: code.raw)
        case .list(let items):
            let list = NSAppleEventDescriptor.list()
            for (position, item) in items.enumerated() {
                list.insert(descriptor(for: item), at: position + 1)
            }
            return list
        case .record(let fields):
            let record = NSAppleEventDescriptor.record()
            for field in fields {
                record.setDescriptor(descriptor(for: field.value), forKeyword: field.key.raw)
            }
            return record
        case .specifier(let specifier):
            return descriptor(for: specifier)
        case .insertion(let position, let specifier):
            let record = NSAppleEventDescriptor.record()
            record.setDescriptor(NSAppleEventDescriptor(enumCode: position.raw), forKeyword: insertionPosition.raw)
            record.setDescriptor(descriptor(for: specifier), forKeyword: insertionObject.raw)
            return record.coerce(toDescriptorType: DescType(typeInsertionLoc)) ?? record
        }
    }

    static func descriptor(for specifier: Specifier) -> NSAppleEventDescriptor {
        switch specifier {
        case .application:
            return NSAppleEventDescriptor.null()
        case .property(let code, let container):
            return objectSpecifier(
                want: Code(raw: UInt32(typeProperty)), container: container, form: formProperty,
                data: NSAppleEventDescriptor(typeCode: code.raw))
        case .element(let kind, let selector, let container):
            switch selector {
            case .index(let position):
                return objectSpecifier(
                    want: kind, container: container, form: formIndex,
                    data: NSAppleEventDescriptor(int32: Int32(position)))
            case .all:
                var ordinal = allOrdinal.raw
                let data = NSAppleEventDescriptor(
                    descriptorType: DescType(typeAbsoluteOrdinal), bytes: &ordinal,
                    length: MemoryLayout<UInt32>.size)
                return objectSpecifier(
                    want: kind, container: container, form: formIndex, data: data ?? .null())
            case .name(let name):
                return objectSpecifier(
                    want: kind, container: container, form: formName,
                    data: NSAppleEventDescriptor(string: name))
            case .other(let form):
                return objectSpecifier(
                    want: kind, container: container, form: form, data: .null())
            }
        }
    }

    private static func objectSpecifier(
        want: Code, container: Specifier, form: Code, data: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: want.raw), forKeyword: objectDesiredClass)
        record.setDescriptor(descriptor(for: container), forKeyword: objectContainer)
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form.raw), forKeyword: objectForm)
        record.setDescriptor(data, forKeyword: objectData)
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    static func event(for event: ScriptEvent, target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let descriptor = NSAppleEventDescriptor(
            eventClass: event.eventClass.raw, eventID: event.eventID.raw, targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let direct = event.directObject {
            descriptor.setParam(Self.descriptor(for: direct), forKeyword: AEKeyword(keyDirectObject))
        }
        if let subject = event.subject {
            descriptor.setAttribute(Self.descriptor(for: subject), forKeyword: subjectAttribute.raw)
        }
        for parameter in event.parameters {
            descriptor.setParam(Self.descriptor(for: parameter.value), forKeyword: parameter.key.raw)
        }
        return descriptor
    }

    static func value(of descriptor: NSAppleEventDescriptor) -> EventValue {
        switch descriptor.descriptorType {
        case DescType(typeNull):
            return .missing
        case DescType(typeBoolean), DescType(typeTrue), DescType(typeFalse):
            return .boolean(descriptor.booleanValue)
        case DescType(typeSInt16), DescType(typeSInt32), DescType(typeUInt32), DescType(typeUInt16):
            return .integer(Int(descriptor.int32Value))
        case DescType(typeSInt64):
            return .integer(Int(descriptor.coerce(toDescriptorType: DescType(typeSInt32))?.int32Value ?? 0))
        case DescType(typeIEEE64BitFloatingPoint), DescType(typeIEEE32BitFloatingPoint):
            return .real(descriptor.doubleValue)
        case DescType(typeUnicodeText), DescType(typeUTF8Text), DescType(typeChar):
            return .text(descriptor.stringValue ?? "")
        case DescType(typeLongDateTime):
            return descriptor.dateValue.map(EventValue.date) ?? .missing
        case DescType(typeFileURL), DescType(typeAlias), DescType(typeFSRef):
            let url = descriptor.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue
            return url.map { .file($0.path) } ?? .missing
        case DescType(typeType):
            let code = Code(raw: descriptor.typeCodeValue)
            return code == missingValue ? .missing : .type(code)
        case DescType(typeEnumerated):
            return .enumerated(Code(raw: descriptor.enumCodeValue))
        case DescType(typeAEList):
            return .list((0..<descriptor.numberOfItems).compactMap { position in
                descriptor.atIndex(position + 1).map(value(of:))
            })
        case DescType(typeObjectSpecifier):
            return specifier(of: descriptor).map(EventValue.specifier) ?? .missing
        case DescType(typeAERecord):
            return .record(
                (0..<descriptor.numberOfItems).compactMap { position in
                    let key = descriptor.keywordForDescriptor(at: position + 1)
                    return descriptor.atIndex(position + 1).map { RecordField(Code(raw: key), value(of: $0)) }
                })
        case DescType(typeRGBColor):
            let words = words(of: descriptor, count: 3)
            return .list(words.map { .integer(Int(UInt16(bitPattern: $0))) })
        case DescType(typeQDPoint):
            let words = words(of: descriptor, count: 2)
            return .list([.integer(Int(words[1])), .integer(Int(words[0]))])
        case DescType(typeQDRectangle):
            let words = words(of: descriptor, count: 4)
            return .list([.integer(Int(words[1])), .integer(Int(words[0])), .integer(Int(words[3])), .integer(Int(words[2]))])
        default:
            if let text = descriptor.stringValue { return .text(text) }
            return .missing
        }
    }

    private static func words(of descriptor: NSAppleEventDescriptor, count: Int) -> [Int16] {
        let bytes = [UInt8](descriptor.data)
        return (0..<count).map { position in
            guard bytes.count >= (position + 1) * 2 else { return 0 }
            return Int16(bitPattern: UInt16(bytes[position * 2]) | (UInt16(bytes[position * 2 + 1]) << 8))
        }
    }

    static func specifier(of descriptor: NSAppleEventDescriptor) -> Specifier? {
        guard
            let wanted = descriptor.forKeyword(objectDesiredClass),
            let form = descriptor.forKeyword(objectForm),
            let data = descriptor.forKeyword(objectData)
        else { return nil }
        let container: Specifier
        if let from = descriptor.forKeyword(objectContainer), from.descriptorType == DescType(typeObjectSpecifier) {
            guard let parent = specifier(of: from) else { return nil }
            container = parent
        } else {
            container = .application
        }
        let kind = Code(raw: wanted.typeCodeValue)
        switch Code(raw: form.enumCodeValue) {
        case formProperty:
            return .property(Code(raw: data.typeCodeValue), container)
        case formIndex:
            if data.descriptorType == DescType(typeAbsoluteOrdinal) { return .element(kind, .all, container) }
            return .element(kind, .index(Int(data.int32Value)), container)
        case formName:
            return .element(kind, .name(data.stringValue ?? ""), container)
        case let other:
            return .element(kind, .other(other), container)
        }
    }
}
