import Foundation

/// A `Sendable` mirror of a property list, used to carry entitlements around safely.
public indirect enum PropertyListValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case date(Date)
    case data(Data)
    case array([PropertyListValue])
    case dictionary([String: PropertyListValue])

    public init?(_ any: Any) {
        switch any {
        // NSNumber bridges to both Bool and Int, so check the CF type for booleans first.
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): self = .bool(n.boolValue)
        case let n as NSNumber where CFNumberIsFloatType(n): self = .double(n.doubleValue)
        case let n as NSNumber: self = .int(n.intValue)
        case let s as String: self = .string(s)
        case let d as Date: self = .date(d)
        case let d as Data: self = .data(d)
        case let a as [Any]: self = .array(a.compactMap(PropertyListValue.init))
        case let d as [String: Any]: self = .dictionary(d.compactMapValues(PropertyListValue.init))
        default: return nil
        }
    }

    public var anyValue: Any {
        switch self {
        case .bool(let v): v
        case .int(let v): v
        case .double(let v): v
        case .string(let v): v
        case .date(let v): v
        case .data(let v): v
        case .array(let v): v.map(\.anyValue)
        case .dictionary(let v): v.mapValues(\.anyValue)
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public static func dictionary(fromAny any: [String: Any]) -> [String: PropertyListValue] {
        any.compactMapValues(PropertyListValue.init)
    }

    public static func xmlData(_ dict: [String: PropertyListValue]) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: dict.mapValues(\.anyValue), format: .xml, options: 0
        )
    }
}
