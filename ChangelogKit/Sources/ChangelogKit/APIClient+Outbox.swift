import Foundation

public extension APIClient {
  /// Sends one queued write under its own idempotency key.
  func perform(_ item: OutboxItem) async throws(APIError) -> OutboxResult {
    let key = item.idempotencyKey
    switch item.operation {
    case .note(let text, let date, let writtenAt):
      return .filed(try await createNote(NoteRequest(text: text, date: date, writtenAt: writtenAt), idempotencyKey: key))
    case .edit(let date, let id, let text, let revision, let tags):
      return .edited(try await editNote(date: date, id: id, text: text, revision: revision, tags: tags, idempotencyKey: key))
    case .delete(let date, let id):
      try await deleteNote(date: date, id: id, idempotencyKey: key)
      return .deleted
    case .pins(let pinned):
      return .pinned(try await setPinned(pinned, idempotencyKey: key))
    case .post(let post):
      return .filed(try await createNote(post.request, idempotencyKey: key))
    case .checkIn(let stop):
      let receipt = try await report(stop, idempotencyKey: key)
      return receipt.kept ? .checkedIn(receipt.checkIn) : .notKept(at: receipt.ignoredAt)
    case .attach(let attach):
      return .edited(try await addFiles(date: attach.date, id: attach.id, uploads: attach.uploads, idempotencyKey: key).note)
    case .removeFile(let date, let id, let n):
      do {
        return .edited(try await removeFile(date: date, id: id, n: n, idempotencyKey: key).note)
      } catch where error.status == 404 {
        // Gone already, the file or its note, as the owner wanted.
        return .done
      }
    }
  }

  /// Posts the first file not posted yet, filling in its upload.
  private func upload(_ files: inout [QueuedFile], from folder: URL?) async throws(APIError) {
    if let i = files.firstIndex(where: { $0.upload == nil }) {
      let file = files[i]
      guard let url = folder?.appending(path: file.fileName),
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size]) as? Int else {
        throw APIError(status: 400, code: "file_missing", message: Self.fileMissing)
      }
      let start = UploadStart(name: file.name, type: file.type, size: size)
      var form = try await startUpload(start)
      do { try await self.post(fileAt: url, name: file.name, to: form) } catch {
        // A form can expire before its file goes (the app suspended between,
        // say): one more with a new form, then the refusal is the note's.
        guard error.code == "upload_refused" else { throw error }
        form = try await startUpload(start)
        try await self.post(fileAt: url, name: file.name, to: form)
      }
      files[i].upload = form.upload
      files[i].type = form.type
    }
  }

  /// The next step in getting a queued note ready to send: one file posted,
  /// or, once they all are, its place named. The Outbox saves each step and
  /// asks again until the note is ready, so a connection lost at the fourth
  /// file doesn't post the first three over again.
  /// A place that can't be named (no city for the spot, or the day's 100
  /// spots used) is left off: a note is never held back for its place.
  func prepare(_ item: OutboxItem, files folder: URL?) async throws(APIError) -> OutboxItem {
    if case .attach(var attach) = item.operation {
      try await upload(&attach.files, from: folder)
      var ready = item
      ready.operation = .attach(attach)
      return ready
    }
    guard case .post(var post) = item.operation else { return item }
    try await upload(&post.files, from: folder)
    if let spot = post.spot, post.place == nil, post.files.allSatisfy({ $0.upload != nil }) {
      do {
        post.place = try await here(spot).place
        if let venue = post.venue { post.place?.venue = venue }
      } catch {
        if error.signedOut || (error.retryable && error.status != 429) { throw error }
        post.spot = nil
      }
    }
    var ready = item
    ready.operation = .post(post)
    return ready
  }
}
