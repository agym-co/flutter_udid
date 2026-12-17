import Flutter
import Security
import UIKit

public class FlutterUdidPlugin: NSObject, FlutterPlugin {
  /// Keeps the ID readable in the background once the phone was unlocked
  /// after a restart. Backups and Quick Start don't copy it to a new phone,
  /// so every phone gets its own ID.
  private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "flutter_udid", binaryMessenger: registrar.messenger())
    let instance = FlutterUdidPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getUDID":
      self.getUniqueDeviceIdentifierAsString(result: result);
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Returns the ID stored in the Keychain and stores one on the first call.
  ///
  /// Never returns an ID that isn't stored. The stored ID differs from
  /// `identifierForVendor` once the app was reinstalled or the phone was set
  /// up from another one. Older versions answered with `identifierForVendor`
  /// whenever the Keychain couldn't be read, for example while the phone was
  /// locked, so the app looked like a different device.
  private func getUniqueDeviceIdentifierAsString(result: FlutterResult) {
    // Older versions stored the ID through SAMKeychain under this service and
    // account, so existing installs keep their ID.
    let entry: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.infoDictionary!["CFBundleName"] as! String,
      kSecAttrAccount as String: Bundle.main.bundleIdentifier!,
      kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
    ]

    var query = entry
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    query[kSecReturnData as String] = true
    query[kSecReturnAttributes as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)

    switch status {
    case errSecSuccess:
      let attributes = item as? [String: Any] ?? [:]
      guard let data = attributes[kSecValueData as String] as? Data,
            let applicationUUID = String(data: data, encoding: .utf8),
            !applicationUUID.isEmpty else {
        // Older versions replaced an unusable value too.
        storeNewId(in: entry, replacing: true, result: result)
        return
      }
      if attributes[kSecAttrAccessible as String] as? String != FlutterUdidPlugin.accessibility {
        // Converts an entry of an older version in place, so the ID stays the
        // same. If this fails, the next call tries again.
        let update = [kSecAttrAccessible as String: FlutterUdidPlugin.accessibility]
        SecItemUpdate(entry as CFDictionary, update as CFDictionary)
      }
      result(applicationUUID)
    case errSecItemNotFound:
      storeNewId(in: entry, replacing: false, result: result)
    default:
      result(keychainError(status))
    }
  }

  /// Stores `identifierForVendor` as the ID and returns it once it is stored.
  private func storeNewId(in entry: [String: Any], replacing: Bool, result: FlutterResult) {
    guard let applicationUUID = UIDevice.current.identifierForVendor?.uuidString else {
      // iOS has no vendor ID before the first unlock after a restart.
      result(FlutterError(code: "LOCKED",
                          message: "UDID not available before the first unlock",
                          details: nil))
      return
    }

    let values: [String: Any] = [
      kSecValueData as String: Data(applicationUUID.utf8),
      kSecAttrAccessible as String: FlutterUdidPlugin.accessibility,
    ]
    let status: OSStatus
    if replacing {
      status = SecItemUpdate(entry as CFDictionary, values as CFDictionary)
    } else {
      var newEntry = entry.merging(values) { _, new in new }
      newEntry[kSecAttrSynchronizable as String] = false
      status = SecItemAdd(newEntry as CFDictionary, nil)
    }

    guard status == errSecSuccess else {
      result(keychainError(status))
      return
    }
    result(applicationUUID)
  }

  private func keychainError(_ status: OSStatus) -> FlutterError {
    if status == errSecInteractionNotAllowed {
      // The entry is protected until the phone is unlocked.
      return FlutterError(code: "LOCKED",
                          message: "UDID not readable while the phone is locked",
                          details: Int(status))
    }
    return FlutterError(code: "UNAVAILABLE",
                        message: "UDID not available, Keychain error \(status)",
                        details: Int(status))
  }
}
