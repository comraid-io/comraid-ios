import Foundation

public enum ComRaidJSONValue: Codable, Hashable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case array([ComRaidJSONValue])
  case object(ComRaidJSONObject)
  case null

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([ComRaidJSONValue].self) {
      self = .array(value)
    } else if let value = try? container.decode(ComRaidJSONObject.self) {
      self = .object(value)
    } else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value")
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .bool(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }

  public var string: String? { if case .string(let value) = self { value } else { nil } }
  public var double: Double? { if case .number(let value) = self { value } else { nil } }
  public var int: Int? {
    guard case .number(let value) = self, value.rounded() == value, abs(value) < Double(Int.max) else { return nil }
    return Int(value)
  }
  public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
  public var array: [ComRaidJSONValue]? { if case .array(let value) = self { value } else { nil } }
  public var object: ComRaidJSONObject? { if case .object(let value) = self { value } else { nil } }
  public var isNull: Bool { if case .null = self { true } else { false } }
}

public struct ComRaidJSONObject: Codable, Hashable, Sendable, ExpressibleByDictionaryLiteral {
  public var values: [String: ComRaidJSONValue]

  public init(_ values: [String: ComRaidJSONValue] = [:]) {
    self.values = values
  }

  public init(dictionaryLiteral elements: (String, ComRaidJSONValue)...) {
    self.values = Dictionary(elements, uniquingKeysWith: { _, last in last })
  }

  public init(from decoder: Decoder) throws {
    values = try decoder.singleValueContainer().decode([String: ComRaidJSONValue].self)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(values)
  }

  /// Build from a Foundation JSON object (what React Native and Objective-C hand over).
  public init(jsonObject: Any) throws {
    guard JSONSerialization.isValidJSONObject(jsonObject), jsonObject is [String: Any] || jsonObject is NSDictionary else {
      throw ComRaidActivityError.invalidData("Expected a JSON object")
    }
    let data = try JSONSerialization.data(withJSONObject: jsonObject)
    self = try JSONDecoder().decode(ComRaidJSONObject.self, from: data)
  }

  public subscript(key: String) -> ComRaidJSONValue? { values[key] }

  public func string(_ key: String) -> String? { values[key]?.string }
  public func int(_ key: String) -> Int? { values[key]?.int }
  public func double(_ key: String) -> Double? { values[key]?.double }
  public func bool(_ key: String) -> Bool? { values[key]?.bool }
  public func array(_ key: String) -> [ComRaidJSONValue]? { values[key]?.array }
  public func object(_ key: String) -> ComRaidJSONObject? { values[key]?.object }
  public var isEmpty: Bool { values.isEmpty }
}
