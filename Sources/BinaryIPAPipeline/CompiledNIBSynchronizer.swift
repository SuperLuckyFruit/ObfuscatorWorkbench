import Foundation
import WorkbenchModels

public enum CompiledNIBFormat: String, Codable, Sendable, Equatable, Hashable {
    case nibArchive = "nib_archive"
    case nsKeyedArchiver = "ns_keyed_archiver"
}

public struct NIBInspectionResult: Codable, Sendable, Equatable, Hashable {
    public var format: CompiledNIBFormat
    public var classNames: [String]
    public var stringValues: [String]
    public var outletNames: [String]

    public init(
        format: CompiledNIBFormat,
        classNames: [String],
        stringValues: [String],
        outletNames: [String]
    ) {
        self.format = format
        self.classNames = classNames
        self.stringValues = stringValues
        self.outletNames = outletNames
    }
}

public struct CompiledNIBSynchronizer: Sendable {
    private static let nibArchiveMagic = Data("NIBArchive".utf8)

    public init() {}

    public static func inspect(at nibURL: URL) throws -> NIBInspectionResult {
        guard FileManager.default.fileExists(atPath: nibURL.path) else {
            throw WorkbenchError.fileNotFound(nibURL.path)
        }
        let data = try Data(contentsOf: nibURL)
        return try inspect(data: data)
    }

    public static func inspect(data: Data) throws -> NIBInspectionResult {
        if data.starts(with: nibArchiveMagic) {
            let archive = try NIBArchiveDocument.parse(data: data)
            var classNames = archive.classes.map(\.name)
            var stringValues: [String] = []
            var outletNames: [String] = []

            for obj in archive.objects {
                let start = Int(obj.valuesIndex)
                let end = min(archive.values.count, start + Int(obj.valueCount))
                guard start <= end else { continue }
                for valIdx in start..<end {
                    let val = archive.values[valIdx]
                    let keyName = val.keyIndex < archive.keys.count ? archive.keys[Int(val.keyIndex)] : ""
                    switch val.payload {
                    case let .data(bytes):
                        if let str = String(data: bytes, encoding: .utf8), !str.isEmpty {
                            stringValues.append(str)
                            if keyName == "UIClassName" || keyName == "UIOriginalClassName" || keyName == "NSClassName" {
                                classNames.append(str)
                            } else if keyName == "UILabel" || keyName == "NSLabel" {
                                outletNames.append(str)
                            }
                        }
                    case let .objectRef(refData):
                        if let targetObjIdx = Self.readObjectRefIndex(refData),
                           let resolved = archive.extractNSString(objectIndex: targetObjIdx) {
                            stringValues.append(resolved)
                            if keyName == "UIClassName" || keyName == "UIOriginalClassName" || keyName == "NSClassName" {
                                classNames.append(resolved)
                            } else if keyName == "UILabel" || keyName == "NSLabel" {
                                outletNames.append(resolved)
                            }
                        }
                    default:
                        break
                    }
                }
            }
            return NIBInspectionResult(
                format: .nibArchive,
                classNames: uniqueOrdered(classNames),
                stringValues: uniqueOrdered(stringValues),
                outletNames: uniqueOrdered(outletNames)
            )
        }

        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            var classNames: [String] = []
            var stringValues: [String] = []
            var outletNames: [String] = []
            collectStringsFromPlist(plist, parentKey: nil, classNames: &classNames, stringValues: &stringValues, outletNames: &outletNames)
            return NIBInspectionResult(
                format: .nsKeyedArchiver,
                classNames: uniqueOrdered(classNames),
                stringValues: uniqueOrdered(stringValues),
                outletNames: uniqueOrdered(outletNames)
            )
        }

        throw WorkbenchError.unsupportedFormat("Unrecognized compiled NIB format")
    }

    @discardableResult
    public static func synchronize(
        at nibURL: URL,
        symbolMappings: [String: String],
        resourceMappings: [String: String] = [:]
    ) throws -> Bool {
        guard FileManager.default.fileExists(atPath: nibURL.path) else {
            throw WorkbenchError.fileNotFound(nibURL.path)
        }
        let data = try Data(contentsOf: nibURL)
        let merged = symbolMappings.merging(resourceMappings) { _, new in new }
        guard !merged.isEmpty else { return false }

        if data.starts(with: nibArchiveMagic) {
            var archive = try NIBArchiveDocument.parse(data: data)
            var changed = false

            for i in archive.classes.indices {
                let current = archive.classes[i].name
                if let mapped = merged[current], mapped != current {
                    archive.classes[i].name = mapped
                    changed = true
                }
            }

            for i in archive.values.indices {
                if case let .data(bytes) = archive.values[i].payload,
                   let str = String(data: bytes, encoding: .utf8) {
                    let keyName = archive.values[i].keyIndex < archive.keys.count
                        ? archive.keys[Int(archive.values[i].keyIndex)]
                        : ""
                    // Replace exact matches on class/outlet/action/nib/image/selector metadata values
                    // and avoid altering arbitrary display copy unless explicitly mapped as resource/symbol.
                    let isMetadataKey = Self.nibMetadataKeys.contains(keyName)
                    if let mapped = merged[str], mapped != str, (isMetadataKey || symbolMappings[str] != nil || resourceMappings[str] != nil) {
                        archive.values[i].payload = .data(Data(mapped.utf8))
                        changed = true
                    } else if let replaced = replaceImageBaseNameIfMatched(str, resourceMappings: resourceMappings), replaced != str {
                        archive.values[i].payload = .data(Data(replaced.utf8))
                        changed = true
                    }
                }
            }

            if changed {
                let serialized = archive.serialize()
                try serialized.write(to: nibURL, options: [.atomic])
            }
            return changed
        }

        var format: PropertyListSerialization.PropertyListFormat = .binary
        let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        )
        var changed = false
        let updated = replaceInPlist(plist, merged: merged, resourceMappings: resourceMappings, changed: &changed)
        if changed {
            let outData = try PropertyListSerialization.data(fromPropertyList: updated, format: format, options: 0)
            try outData.write(to: nibURL, options: [.atomic])
        }
        return changed
    }

    // MARK: - NIBArchive Binary Codec

    private struct NIBArchiveDocument {
        struct ObjectEntry {
            var classIndex: UInt32
            var valuesIndex: UInt32
            var valueCount: UInt32
        }

        enum ValuePayload {
            case int8(UInt8)
            case int16(Data)
            case int32(Data)
            case int64(Data)
            case boolFalse
            case boolTrue
            case float32(Data)
            case float64(Data)
            case data(Data)
            case nilValue
            case objectRef(Data)
        }

        struct ValueEntry {
            var keyIndex: UInt32
            var payload: ValuePayload
        }

        struct ClassEntry {
            var extras: [UInt32]
            var name: String
        }

        var unknown1: UInt32
        var unknown2: UInt32
        var objects: [ObjectEntry]
        var keys: [String]
        var values: [ValueEntry]
        var classes: [ClassEntry]
        var trailingBytes: Data

        func extractNSString(objectIndex: Int) -> String? {
            guard objectIndex >= 0, objectIndex < objects.count else { return nil }
            let obj = objects[objectIndex]
            let start = Int(obj.valuesIndex)
            let end = min(values.count, start + Int(obj.valueCount))
            guard start <= end else { return nil }
            for idx in start..<end {
                let val = values[idx]
                let keyName = val.keyIndex < keys.count ? keys[Int(val.keyIndex)] : ""
                if (keyName == "NS.bytes" || keyName == "NS.string"),
                   case let .data(bytes) = val.payload,
                   let str = String(data: bytes, encoding: .utf8),
                   !str.isEmpty {
                    return str
                }
            }
            return nil
        }

        static func parse(data: Data) throws -> NIBArchiveDocument {
            guard data.count >= 50, data.starts(with: CompiledNIBSynchronizer.nibArchiveMagic) else {
                throw WorkbenchError.unsupportedFormat("Invalid NIBArchive header")
            }

            let unknown1 = readUInt32LE(data, at: 10)
            let unknown2 = readUInt32LE(data, at: 14)
            let objectCount = Int(readUInt32LE(data, at: 18))
            let objectsOffset = Int(readUInt32LE(data, at: 22))
            let keyCount = Int(readUInt32LE(data, at: 26))
            let keysOffset = Int(readUInt32LE(data, at: 30))
            let valueCount = Int(readUInt32LE(data, at: 34))
            let valuesOffset = Int(readUInt32LE(data, at: 38))
            let classCount = Int(readUInt32LE(data, at: 42))
            let classesOffset = Int(readUInt32LE(data, at: 46))

            guard objectsOffset >= 50,
                  keysOffset >= objectsOffset,
                  valuesOffset >= keysOffset,
                  classesOffset >= valuesOffset,
                  classesOffset <= data.count else {
                throw WorkbenchError.unsupportedFormat("Corrupt NIBArchive section offsets")
            }

            var pos = objectsOffset
            var objects: [ObjectEntry] = []
            objects.reserveCapacity(objectCount)
            for _ in 0..<objectCount {
                let clsIdx = try readVarint(data, pos: &pos)
                let valIdx = try readVarint(data, pos: &pos)
                let valCnt = try readVarint(data, pos: &pos)
                objects.append(ObjectEntry(classIndex: clsIdx, valuesIndex: valIdx, valueCount: valCnt))
            }

            pos = keysOffset
            var keys: [String] = []
            keys.reserveCapacity(keyCount)
            for _ in 0..<keyCount {
                let len = Int(try readVarint(data, pos: &pos))
                guard pos + len <= data.count else {
                    throw WorkbenchError.unsupportedFormat("Truncated NIBArchive key")
                }
                let str = String(data: data[pos..<(pos + len)], encoding: .utf8) ?? ""
                pos += len
                keys.append(str)
            }

            pos = valuesOffset
            var values: [ValueEntry] = []
            values.reserveCapacity(valueCount)
            for _ in 0..<valueCount {
                let keyIdx = try readVarint(data, pos: &pos)
                guard pos < data.count else {
                    throw WorkbenchError.unsupportedFormat("Truncated NIBArchive value type")
                }
                let vtype = data[pos]
                pos += 1
                let payload: ValuePayload
                switch vtype {
                case 0:
                    guard pos + 1 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive int8") }
                    payload = .int8(data[pos])
                    pos += 1
                case 1:
                    guard pos + 2 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive int16") }
                    payload = .int16(Data(data[pos..<(pos + 2)]))
                    pos += 2
                case 2:
                    guard pos + 4 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive int32") }
                    payload = .int32(Data(data[pos..<(pos + 4)]))
                    pos += 4
                case 3:
                    guard pos + 8 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive int64") }
                    payload = .int64(Data(data[pos..<(pos + 8)]))
                    pos += 8
                case 4:
                    payload = .boolFalse
                case 5:
                    payload = .boolTrue
                case 6:
                    guard pos + 4 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive float32") }
                    payload = .float32(Data(data[pos..<(pos + 4)]))
                    pos += 4
                case 7:
                    guard pos + 8 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive float64") }
                    payload = .float64(Data(data[pos..<(pos + 8)]))
                    pos += 8
                case 8:
                    let len = Int(try readVarint(data, pos: &pos))
                    guard pos + len <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive data") }
                    payload = .data(Data(data[pos..<(pos + len)]))
                    pos += len
                case 9:
                    payload = .nilValue
                case 10:
                    guard pos + 4 <= data.count else { throw WorkbenchError.unsupportedFormat("Truncated NIBArchive objectRef") }
                    payload = .objectRef(Data(data[pos..<(pos + 4)]))
                    pos += 4
                default:
                    throw WorkbenchError.unsupportedFormat("Unknown NIBArchive value type \(vtype)")
                }
                values.append(ValueEntry(keyIndex: keyIdx, payload: payload))
            }

            pos = classesOffset
            var classes: [ClassEntry] = []
            classes.reserveCapacity(classCount)
            for _ in 0..<classCount {
                let nameLen = Int(try readVarint(data, pos: &pos))
                let extraCount = Int(try readVarint(data, pos: &pos))
                guard pos + extraCount * 4 + nameLen <= data.count else {
                    throw WorkbenchError.unsupportedFormat("Truncated NIBArchive class entry")
                }
                var extras: [UInt32] = []
                extras.reserveCapacity(extraCount)
                for _ in 0..<extraCount {
                    extras.append(readUInt32LE(data, at: pos))
                    pos += 4
                }
                let rawNameBytes = data[pos..<(pos + nameLen)]
                pos += nameLen
                let trimmedBytes = rawNameBytes.last == 0 ? rawNameBytes.dropLast() : rawNameBytes
                let name = String(data: trimmedBytes, encoding: .utf8) ?? ""
                classes.append(ClassEntry(extras: extras, name: name))
            }

            let trailing = pos < data.count ? Data(data[pos..<data.count]) : Data()
            return NIBArchiveDocument(
                unknown1: unknown1,
                unknown2: unknown2,
                objects: objects,
                keys: keys,
                values: values,
                classes: classes,
                trailingBytes: trailing
            )
        }

        func serialize() -> Data {
            var objectsBuf = Data()
            for obj in objects {
                appendVarint(obj.classIndex, to: &objectsBuf)
                appendVarint(obj.valuesIndex, to: &objectsBuf)
                appendVarint(obj.valueCount, to: &objectsBuf)
            }

            var keysBuf = Data()
            for key in keys {
                let utf8 = Data(key.utf8)
                appendVarint(UInt32(utf8.count), to: &keysBuf)
                keysBuf.append(utf8)
            }

            var valuesBuf = Data()
            for val in values {
                appendVarint(val.keyIndex, to: &valuesBuf)
                switch val.payload {
                case let .int8(b):
                    valuesBuf.append(0)
                    valuesBuf.append(b)
                case let .int16(d):
                    valuesBuf.append(1)
                    valuesBuf.append(d)
                case let .int32(d):
                    valuesBuf.append(2)
                    valuesBuf.append(d)
                case let .int64(d):
                    valuesBuf.append(3)
                    valuesBuf.append(d)
                case .boolFalse:
                    valuesBuf.append(4)
                case .boolTrue:
                    valuesBuf.append(5)
                case let .float32(d):
                    valuesBuf.append(6)
                    valuesBuf.append(d)
                case let .float64(d):
                    valuesBuf.append(7)
                    valuesBuf.append(d)
                case let .data(d):
                    valuesBuf.append(8)
                    appendVarint(UInt32(d.count), to: &valuesBuf)
                    valuesBuf.append(d)
                case .nilValue:
                    valuesBuf.append(9)
                case let .objectRef(d):
                    valuesBuf.append(10)
                    valuesBuf.append(d)
                }
            }

            var classesBuf = Data()
            for cls in classes {
                var utf8 = Data(cls.name.utf8)
                utf8.append(0)
                appendVarint(UInt32(utf8.count), to: &classesBuf)
                appendVarint(UInt32(cls.extras.count), to: &classesBuf)
                for extra in cls.extras {
                    appendUInt32LE(extra, to: &classesBuf)
                }
                classesBuf.append(utf8)
            }

            let objectsOffset: UInt32 = 50
            let keysOffset = objectsOffset + UInt32(objectsBuf.count)
            let valuesOffset = keysOffset + UInt32(keysBuf.count)
            let classesOffset = valuesOffset + UInt32(valuesBuf.count)

            var out = Data()
            out.reserveCapacity(Int(classesOffset) + classesBuf.count + trailingBytes.count)
            out.append(CompiledNIBSynchronizer.nibArchiveMagic)
            appendUInt32LE(unknown1, to: &out)
            appendUInt32LE(unknown2, to: &out)
            appendUInt32LE(UInt32(objects.count), to: &out)
            appendUInt32LE(objectsOffset, to: &out)
            appendUInt32LE(UInt32(keys.count), to: &out)
            appendUInt32LE(keysOffset, to: &out)
            appendUInt32LE(UInt32(values.count), to: &out)
            appendUInt32LE(valuesOffset, to: &out)
            appendUInt32LE(UInt32(classes.count), to: &out)
            appendUInt32LE(classesOffset, to: &out)
            out.append(objectsBuf)
            out.append(keysBuf)
            out.append(valuesBuf)
            out.append(classesBuf)
            out.append(trailingBytes)
            return out
        }

        private static func readVarint(_ data: Data, pos: inout Int) throws -> UInt32 {
            var value: UInt32 = 0
            var shift: UInt32 = 0
            while pos < data.count {
                let b = data[pos]
                pos += 1
                if shift < 32 {
                    value |= UInt32(b & 0x7F) << shift
                }
                if (b & 0x80) != 0 {
                    return value
                }
                shift += 7
            }
            throw WorkbenchError.unsupportedFormat("Truncated NIBArchive varint")
        }

        private func appendVarint(_ value: UInt32, to data: inout Data) {
            var v = value
            while v >= 0x80 {
                data.append(UInt8(v & 0x7F))
                v >>= 7
            }
            data.append(UInt8((v & 0x7F) | 0x80))
        }

        private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }

        private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 24) & 0xFF))
        }
    }

    // MARK: - NSKeyedArchiver Plist Helpers

    private static func readObjectRefIndex(_ data: Data) -> Int? {
        guard data.count == 4 else { return nil }
        let raw = UInt32(data[0])
            | (UInt32(data[1]) << 8)
            | (UInt32(data[2]) << 16)
            | (UInt32(data[3]) << 24)
        return Int(raw)
    }

    private static let nibMetadataKeys: Set<String> = [
        "UIClassName", "UIOriginalClassName", "NSClassName",
        "UILabel", "NSLabel", "UINibName", "NSNibName",
        "UIImageName", "NSImageName", "NSResourceName", "UIResourceName",
        "NSSelectorName", "UISelectorName", "UIKeyPath", "NSAction",
        "UIStoryboardIdentifier", "UIReuseIdentifier", "UISegueIdentifier"
    ]

    private static func collectStringsFromPlist(
        _ value: Any,
        parentKey: String?,
        classNames: inout [String],
        stringValues: inout [String],
        outletNames: inout [String]
    ) {
        if let str = value as? String, !str.isEmpty {
            stringValues.append(str)
            if parentKey == "$classname" || parentKey == "UIClassName" || parentKey == "UIOriginalClassName" || parentKey == "NSClassName" {
                classNames.append(str)
            } else if parentKey == "UILabel" || parentKey == "NSLabel" {
                outletNames.append(str)
            }
        } else if let array = value as? [Any] {
            for item in array {
                collectStringsFromPlist(item, parentKey: parentKey, classNames: &classNames, stringValues: &stringValues, outletNames: &outletNames)
            }
        } else if let dict = value as? [String: Any] {
            for (k, v) in dict {
                collectStringsFromPlist(v, parentKey: k, classNames: &classNames, stringValues: &stringValues, outletNames: &outletNames)
            }
        }
    }

    private static func replaceInPlist(
        _ value: Any,
        merged: [String: String],
        resourceMappings: [String: String],
        changed: inout Bool
    ) -> Any {
        if let str = value as? String {
            if let mapped = merged[str], mapped != str {
                changed = true
                return mapped
            }
            if let replaced = replaceImageBaseNameIfMatched(str, resourceMappings: resourceMappings), replaced != str {
                changed = true
                return replaced
            }
            return str
        }
        if let array = value as? [Any] {
            return array.map { replaceInPlist($0, merged: merged, resourceMappings: resourceMappings, changed: &changed) }
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = replaceInPlist(v, merged: merged, resourceMappings: resourceMappings, changed: &changed)
            }
            return out
        }
        return value
    }

    private static func replaceImageBaseNameIfMatched(_ value: String, resourceMappings: [String: String]) -> String? {
        for (orig, mapped) in resourceMappings {
            let origStem = URL(fileURLWithPath: orig).deletingPathExtension().lastPathComponent
            let mappedStem = URL(fileURLWithPath: mapped).deletingPathExtension().lastPathComponent
            if !origStem.isEmpty, !mappedStem.isEmpty, value == origStem {
                return mappedStem
            }
        }
        return nil
    }

    private static func uniqueOrdered(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for value in values where seen.insert(value).inserted {
            out.append(value)
        }
        return out
    }
}
