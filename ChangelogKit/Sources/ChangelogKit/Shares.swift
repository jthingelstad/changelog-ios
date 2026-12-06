import Foundation

/// What the app and its share extension share: the token's Keychain item,
/// the server and the sticky tag, and notes shared from other apps.
public enum AppGroup {
  public static let id = "group.com.yourversionnumber.changelog"

  /// The group's folder; nil in a build without the App Group (CI, or a
  /// simulator build that isn't signed).
  public static var folder: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
  }

  public static var defaults: UserDefaults? { UserDefaults(suiteName: id) }

  /// The account the app last read from `/v1/me` (API 1.4.0), mirrored
  /// here at each read as the server is, so a share or Siri's note is
  /// stamped with the account it was written under (`OutboxItem.account`).
  /// It stays after signing out: a share made then belongs to the account
  /// last signed in, and goes once that account is signed in again.
  public static let accountKey = "account"

  public static var account: String? { defaults?.string(forKey: accountKey) }
}

/// Notes shared from other apps. The share extension keeps each share in a
/// small queue of its own in `shares/`, sends it if it can, and leaves what
/// is left for the app, which adopts it into its Outbox under the same key:
/// a share sent by both is still one note.
public struct ShareInbox: Sendable {
  public let folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  public static var shared: ShareInbox? {
    AppGroup.folder.map { ShareInbox(folder: $0.appending(path: "shares", directoryHint: .isDirectory)) }
  }

  /// Where shared files wait, for every share.
  public var files: URL { folder.appending(path: "files", directoryHint: .isDirectory) }

  /// A share left mid-send this long ago is taken to have been ended with
  /// its extension.
  public static let abandoned: TimeInterval = 600

  /// A draft open this long is taken to have gone with its extension (the
  /// sheet swiped away), and its files with it.
  public static let draftLife: TimeInterval = 24 * 60 * 60

  /// A new share's queue, while the extension sends it. Should the app take
  /// it in while the extension is suspended, the queue writes and sends no
  /// more once the extension wakes.
  public func open() -> (outbox: Outbox, file: URL) {
    let file = folder.appending(path: UUID().uuidString.lowercased() + ".sending.json")
    return (Outbox(file: file, files: files, claimable: true), file)
  }

  /// Marks `files` as an open draft's, so the sweep leaves them for as
  /// long as the share sheet stays open. Before Commit no queue holds them.
  public func hold(_ files: [QueuedFile], for file: URL) {
    guard let data = try? JSONEncoder().encode(files) else { return }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? data.write(to: draft(of: file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// The draft is committed or cancelled; its files are no longer held by it.
  public func release(_ file: URL) {
    try? FileManager.default.removeItem(at: draft(of: file))
  }

  private func draft(of file: URL) -> URL {
    folder.appending(path: file.lastPathComponent.replacingOccurrences(of: ".sending.json", with: ".draft"))
  }

  /// Hands what the extension couldn't send to the app, or removes the
  /// queue when everything went.
  public func close(_ file: URL, sent: Bool) {
    release(file)
    if sent {
      try? FileManager.default.removeItem(at: file)
    } else {
      try? FileManager.default.moveItem(at: file, to: ready(file))
    }
  }

  private func ready(_ file: URL) -> URL {
    folder.appending(path: file.lastPathComponent.replacingOccurrences(of: ".sending.json", with: ".json"))
  }

  /// Moves every share the extension finished with into `outbox`, files
  /// and all, keeping each item's key; and any it left mid-send longer ago
  /// than `abandoned`. Answers how many were taken in.
  @discardableResult
  public func adopt(into outbox: Outbox, now: Date = .now) async -> Int {
    let manager = FileManager.default
    guard let manifests = try? manifests() else { return 0 }
    var adopted = 0
    for manifest in manifests {
      let name = manifest.lastPathComponent
      var file = manifest
      if name.hasSuffix(".sending.json") {
        guard Self.changed(file, or: now) < now.addingTimeInterval(-Self.abandoned) else { continue }
        // Take the extension's queue before staging files. If it wakes while
        // the handoff is retried, its claimable Outbox can no longer save.
        file = ready(manifest)
        do { try manager.moveItem(at: manifest, to: file) } catch { continue }
      }
      guard let data = try? Data(contentsOf: file), let items = try? JSONDecoder().decode([OutboxItem].self, from: data) else {
        // Never removed: set aside, with its files, for a build that reads it.
        if !name.hasSuffix(SetAside.suffix) { SetAside.move(file) }
        continue
      }
      var kept = true
      for item in items {
        do {
          if try await outbox.adopt(item, filesFrom: files) { adopted += 1 }
        } catch {
          // Leave the manifest and its source files together for the next try.
          kept = false
          break
        }
      }
      if kept { try? manager.removeItem(at: file) }
    }
    sweep(now: now)
    return adopted
  }

  func manifests() throws -> [URL] {
    let names: [String]
    do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) }
    catch CocoaError.fileReadNoSuchFile { return [] }
    return names.filter { $0.hasSuffix(".json") || $0.hasSuffix(SetAside.suffix) }
      .sorted().map { folder.appending(path: $0) }
  }

  /// Removes shared files no share or open draft holds, once they're old
  /// enough that no extension can still be writing them. A share set aside
  /// keeps the files it names, and all of them should it not read at all.
  private func sweep(now: Date) {
    let manager = FileManager.default
    guard let names = try? manager.contentsOfDirectory(atPath: files.path(percentEncoded: false)) else { return }
    var held = Set<String>()
    var aside: [URL] = []
    guard let manifests = try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) else { return }
    for name in manifests {
      let file = folder.appending(path: name)
      if name.hasSuffix(".draft"), Self.changed(file, or: now) < now.addingTimeInterval(-Self.draftLife) {
        try? manager.removeItem(at: file)
        continue
      }
      if name.hasSuffix(SetAside.suffix) {
        aside.append(file)
        continue
      }
      guard name.hasSuffix(".json") || name.hasSuffix(".draft") else { continue }
      guard let data = try? Data(contentsOf: file) else { return }
      if name.hasSuffix(".json"), let items = try? JSONDecoder().decode([OutboxItem].self, from: data) {
        held.formUnion(items.flatMap(\.files).map(\.fileName))
      } else if name.hasSuffix(".draft"), let drafted = try? JSONDecoder().decode([QueuedFile].self, from: data) {
        held.formUnion(drafted.map(\.fileName))
      } else { return }
    }
    guard let unread = SetAside.contents(of: aside) else { return }
    for name in names where !held.contains(name) {
      if let id = UUID(uuidString: String(name.prefix(36))), SetAside.names(id, in: unread) { continue }
      let file = files.appending(path: name)
      if Self.changed(file, or: now) < now.addingTimeInterval(-Self.abandoned) { try? manager.removeItem(at: file) }
    }
  }

  private static func changed(_ file: URL, or now: Date) -> Date {
    (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.modificationDate]) as? Date ?? now
  }
}

private extension Outbox {
  /// Copy and enqueue in one actor turn, so a flush or sweep can't take the files
  /// between those steps. After a crash the source manifest can be retried.
  func adopt(_ item: OutboxItem, filesFrom source: URL) throws -> Bool {
    guard !knows(item.id) else { return false }
    let manager = FileManager.default
    var copied: [QueuedFile] = []
    do {
      for file in item.files {
        guard let folder = filesFolder, let to = url(for: file) else { throw OutboxNotKept() }
        let from = source.appending(path: file.fileName)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // A previous handoff may already have installed this UUID's complete file.
        let existing = try? to.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        if existing?.isRegularFile == true, existing?.fileSize == file.size { continue }
        // Never replace a directory or another kind of object. A truncated
        // ordinary file can be repaired from the share's intact source.
        if let existing, existing.isRegularFile != true { throw OutboxNotKept() }
        let staging = folder.appending(path: UUID().uuidString + ".copy")
        defer { try? manager.removeItem(at: staging) }
        // Both containers are normally on the same volume. A hard link keeps
        // both copies alive without needing room for a second large attachment.
        do { try manager.linkItem(at: from, to: staging) } catch {
          try manager.copyItem(at: from, to: staging)
        }
        let staged = try staging.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard staged.isRegularFile == true, staged.fileSize == file.size else { throw OutboxNotKept() }
        if existing != nil {
          _ = try manager.replaceItemAt(to, withItemAt: staging)
        } else {
          try manager.moveItem(at: staging, to: to)
        }
        copied.append(file)
      }
      try adopt(item)
    } catch {
      removeFiles(copied)
      throw error
    }
    // The app's queue now owns durable copies. The inbox sweep also cleans up
    // if the process ends here before the manifest and source files go away.
    for file in item.files { try? manager.removeItem(at: source.appending(path: file.fileName)) }
    return true
  }
}
