import Foundation
import CryptoKit

/// The Keychain and defaults cannot be committed together. A stale
/// account must never authorize a send with a replacement credential.
public enum AccountBinding {
  private static let key = "account.binding"

  private static func proof(_ token: String, _ account: String) -> Data {
    Data(SHA256.hash(data: Data((token + "\0" + account).utf8)))
  }

  public static func save(_ account: String?, for token: String, in defaults: UserDefaults?) {
    defaults?.set(account.map { proof(token, $0) }, forKey: key)
    defaults?.set(account, forKey: AppGroup.accountKey)
  }

  public static func verified(for token: String, in defaults: UserDefaults?) -> String? {
    guard let account = defaults?.string(forKey: AppGroup.accountKey),
          defaults?.data(forKey: key) == proof(token, account) else { return nil }
    return account
  }
}

/// A new sign-in invalidates every old response, even for the same
/// credential. Locking invalidates archive reads while capture continues.
public struct ReadSession: Equatable, Sendable {
  public private(set) var id = UUID()
  private var access = UUID()
  public init() {}
  public mutating func lock() { access = UUID() }
}
