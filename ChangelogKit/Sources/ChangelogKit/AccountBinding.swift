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

  /// Older builds kept only the account. It can label an offline draft
  /// during upgrade but cannot authorize delivery before the next /me.
  public static func draftAccount(for token: String, in defaults: UserDefaults?) -> String? {
    guard defaults?.object(forKey: key) != nil else { return defaults?.string(forKey: AppGroup.accountKey) }
    return verified(for: token, in: defaults)
  }

  public static func invalidate(in defaults: UserDefaults?) {
    defaults?.set(Data(), forKey: key)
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

  public func check(_ started: ReadSession, cancelled: Bool = Task.isCancelled) throws(APIError) {
    guard self == started, !cancelled else {
      throw APIError(status: 0, code: "cancelled", message: URLError(.cancelled).localizedDescription)
    }
  }
}
