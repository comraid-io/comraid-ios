import Foundation
import os
import Security

protocol SubscriptionCredentialStore: Sendable {
  var subscriptionId: String? { get }
  var credential: String? { get }
  var externalUserId: String? { get }
  func save(subscriptionId: String, credential: String?)
  func setExternalUserId(_ externalUserId: String?)
  func clear()
}

/// Persists Subscription id, credential, and External user ID in the Keychain.
final class KeychainSubscriptionStore: SubscriptionCredentialStore, @unchecked Sendable {
  private let lock = NSLock()
  private let service: String
  private let idAccount = "subscription_id"
  private let credentialAccount = "subscription_credential"
  private let externalUserIdAccount = "external_user_id"
  private let logger = Logger(subsystem: "com.comraid.sdk", category: "keychain")
  /// Values the Keychain refused to store, kept for this process. Guarded by `lock`.
  private var memoryFallback: [String: String] = [:]
  private let keychain: KeychainOperations

  convenience init(suiteName: String?) {
    self.init(suiteName: suiteName, keychain: SystemKeychain())
  }

  init(suiteName: String?, keychain: KeychainOperations) {
    self.keychain = keychain
    service = suiteName.map { "com.comraid.subscription.\($0)" } ?? "com.comraid.subscription"
  }

  var subscriptionId: String? {
    lock.withLock { read(service: service, account: idAccount) }
  }

  var credential: String? {
    lock.withLock { read(service: service, account: credentialAccount) }
  }

  var externalUserId: String? {
    lock.withLock { read(service: service, account: externalUserIdAccount) }
  }

  func save(subscriptionId: String, credential: String?) {
    lock.withLock {
      write(service: service, account: idAccount, value: subscriptionId)
      if let credential {
        write(service: service, account: credentialAccount, value: credential)
      }
    }
  }

  func setExternalUserId(_ externalUserId: String?) {
    lock.withLock {
      if let externalUserId {
        write(service: service, account: externalUserIdAccount, value: externalUserId)
      } else {
        delete(service: service, account: externalUserIdAccount)
      }
    }
  }

  func clear() {
    lock.withLock {
      delete(service: service, account: idAccount)
      delete(service: service, account: credentialAccount)
      delete(service: service, account: externalUserIdAccount)
    }
  }

  private func read(service: String, account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = keychain.copyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data {
      return String(data: data, encoding: .utf8)
    }
    return memoryFallback[account]
  }

  private func write(service: String, account: String, value: String) {
    memoryFallback[account] = nil
    let data = Data(value.utf8)
    let match: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    var query = match
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    var status = keychain.add(query as CFDictionary)
    if status == errSecDuplicateItem {
      status = keychain.update(match as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }
    if status != errSecSuccess {
      memoryFallback[account] = value
      logger.error("Keychain write failed for \(account, privacy: .public) with OSStatus \(status, privacy: .public); keeping the value in memory for this process only")
    }
  }

  private func delete(service: String, account: String) {
    memoryFallback[account] = nil
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    _ = keychain.delete(query as CFDictionary)
  }
}

/// The Keychain calls the store makes; tests replace them.
protocol KeychainOperations: Sendable {
  func add(_ attributes: CFDictionary) -> OSStatus
  func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus
  func copyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
  func delete(_ query: CFDictionary) -> OSStatus
}

struct SystemKeychain: KeychainOperations {
  func add(_ attributes: CFDictionary) -> OSStatus { SecItemAdd(attributes, nil) }
  func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus {
    SecItemUpdate(query, attributes)
  }
  func copyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    SecItemCopyMatching(query, result)
  }
  func delete(_ query: CFDictionary) -> OSStatus { SecItemDelete(query) }
}
