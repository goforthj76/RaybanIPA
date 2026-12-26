import Foundation
import Security

enum Vault {
  static func query(_ name: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier ?? "RayVision",
      kSecAttrAccount as String: name,
    ]
  }
  static func read(_ name: String) -> String {
    var q = query(name)
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data
    else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
  static func save(_ name: String, _ value: String) throws {
    var q = query(name)
    let data = Data(value.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    var result = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if result == errSecItemNotFound {
      q[kSecValueData as String] = data
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      result = SecItemAdd(q as CFDictionary, nil)
    }
    if result != errSecSuccess { throw Issue("Keychain save failed") }
  }
}
enum Disk {
  static func file(_ name: String) -> URL { URL.documentsDirectory.appendingPathComponent(name) }
  static func write<T: Encodable>(_ item: T, _ name: String) throws {
    try JSONEncoder().encode(item).write(
      to: file(name), options: [.atomic, .completeFileProtection])
  }
  static func read<T: Decodable>(_ name: String) -> T? {
    guard let data = try? Data(contentsOf: file(name)) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }
}
