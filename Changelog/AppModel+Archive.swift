import ChangelogKit

extension AppModel {
  func days(before: String?) async throws(APIError) -> DayList {
    try await reading { (client) async throws(APIError) in try await client.days(before: before) }
  }

  func day(_ date: String) async throws(APIError) -> DayDetail {
    try await reading { (client) async throws(APIError) in try await client.day(date, urls: true) }
  }

  func moreNotes(on date: String, after: String) async throws(APIError) -> NoteList {
    try await reading { (client) async throws(APIError) in
      try await client.notes(from: date, to: date, after: after, urls: true)
    }
  }

  func search(_ search: NoteSearch, after: String?) async throws(APIError) -> SearchResults {
    try await reading { (client) async throws(APIError) in try await client.search(search, after: after, urls: true) }
  }

  func onThisDay(before: String?) async throws(APIError) -> OnThisDay {
    try await reading { (client) async throws(APIError) in try await client.onThisDay(before: before, urls: true) }
  }
}
