import Foundation
import Observation

/// Roon search results contain temporary item keys. Only the descriptive paths
/// survive this lookup, so cached covers and rows cannot replay a stale key.
struct CatalogueSearch {
  let term: String
  let artistOnly: Bool
  let albumArtist: String?
  let albumTitle: String?
  let mode: MusicSearchMode

  init?(_ query: String, mode: MusicSearchMode) {
    let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      .trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
    guard mode != .tracks, !text.isEmpty, text.count <= 130 else { return nil }
    self.mode = mode
    guard text.range(of: #"(?i)\b(latest|newest|recent|recordings|containing|featuring|songs|tracks|chart|versions|best|top|compilation)\b"#,
                     options: .regularExpression) == nil else { return nil }
    let patterns = [
      #"^(?:(?:list|show|find)(?: me)? )?(?:all )?(?:of )?(?:the )?albums (?:by|from) (.+)$"#,
      #"^(?:(?:list|show|find)(?: me)? )?(?:all )?(?:of )?(.+?)(?:['’]s|['’])? (?:albums|discography)$"#,
      #"^(?:the )?discography of (.+)$"#,
    ]
    for pattern in patterns {
      guard let expression = try? Regex(pattern).ignoresCase(),
            let match = text.firstMatch(of: expression),
            let name = match.output[1].substring, !name.isEmpty else { continue }
      term = ArtistCredits.searchQuery(String(name))
      artistOnly = true
      albumTitle = nil
      albumArtist = nil
      return
    }
    // Descriptions, rankings, and complete-work searches need discovery.
    guard text.range(of: #"(?i)\balbums\b"#, options: .regularExpression) == nil else { return nil }
    artistOnly = false
    if let by = text.range(of: " by ", options: [.caseInsensitive, .backwards]) {
      let title = String(text[..<by.lowerBound])
      let artist = String(text[by.upperBound...])
      albumTitle = title
      albumArtist = artist
      term = ArtistCredits.searchQuery(title + " " + artist)
    } else {
      term = ArtistCredits.searchQuery(text)
      albumTitle = nil
      albumArtist = nil
    }
  }

  static func key(_ text: String) -> String {
    RoonDisplayText.format(text).folding(options: [.diacriticInsensitive, .caseInsensitive],
      locale: Locale(identifier: "en_US_POSIX")).replacingOccurrences(of: "’", with: "'")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func artistHit(in root: BrowsePage) -> BrowseNode? {
    root.items.first { row in
      row.hint == "list" && !row.isPrompt && Self.key(row.listedTitle) == Self.key(term)
        && row.listedSubtitle.range(of: #"(?i)^[0-9,]+ albums?$"#, options: .regularExpression) != nil
    }
  }

  @MainActor
  func lookup(using browse: (String?, String?) async -> BrowsePage) async -> CatalogueResult? {
    guard !Task.isCancelled else { return nil }
    var root = await browse(nil, term)
    // The Core can briefly omit every section on a valid search.
    if !Task.isCancelled, root.items.count == 1, root.items.first?.title.lowercased() == "no results" {
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled else { return nil }
      root = await browse(nil, term)
    }
    guard !Task.isCancelled, root.errorMessage == nil,
          let albums = root.items.first(where: { $0.title == "Albums" && $0.hint == "list" && !$0.isPrompt }),
          let key = albums.itemKey else { return nil }
    let hit = artistHit(in: root)
    let top = root.items.first
    let possibleTitle = top?.hint == "list" && Self.key(top?.title ?? "") == Self.key(term)
    guard hit != nil || artistOnly || albumArtist != nil || possibleTitle || mode == .albums else { return nil }
    let page = await browse(key, nil)
    guard !Task.isCancelled, page.errorMessage == nil else { return nil }
    let entries = page.items.compactMap { CatalogueEdition($0) }
    let artist = hit?.listedTitle ?? term
    if hit != nil || artistOnly || (mode == .albums && albumArtist == nil) {
      let credited = entries.filter { $0.credits.contains(where: { Self.key($0) == Self.key(artist) }) }
      if let first = credited.first {
        let name = first.credits.first { Self.key($0) == Self.key(artist) } ?? artist
        return CatalogueResult(artist: name, portrait: hit?.imageKey, canShuffle: hit != nil, editions: credited)
      }
      if artistOnly || hit != nil { return nil }
    }
    // A title shared by a song and an album follows Roon's top hit in Auto.
    guard mode == .albums || top?.hint == "list" else { return nil }
    let wanted = Self.key(albumTitle ?? term)
    let exact = entries.filter { item in
      let title = Self.key(item.title).replacingOccurrences(of: #" \(mfit version\)$"#, with: "", options: .regularExpression)
      guard wanted == title else { return false }
      if let albumArtist { return item.credits.contains { Self.key($0) == Self.key(albumArtist) } }
      return mode == .albums || Self.key(item.credit) == Self.key(top?.listedSubtitle ?? "")
    }
    guard let first = exact.first else { return nil }
    let matching = exact.filter { Self.key($0.credit) == Self.key(first.credit) && $0.title == first.title }
    return CatalogueResult(artist: nil, portrait: nil, canShuffle: false, editions: matching)
  }
}

struct CatalogueEdition: Identifiable {
  let title: String
  let credits: [String]
  let imageKey: String?
  let id: CinemaMusicPath
  var credit: String { credits.joined(separator: " / ") }

  init?(_ row: BrowseNode) {
    guard row.hint == "list", !row.isPrompt, let path = row.musicPath else { return nil }
    title = row.listedTitle
    credits = ArtistCredits.names(in: row.subtitle ?? "")
    imageKey = row.imageKey
    id = path
  }
}

struct CatalogueRelease: Identifiable {
  let editions: [CatalogueEdition]
  var first: CatalogueEdition { editions[0] }
  var id: CinemaMusicPath { first.id }
  var year: Int?
  var single = false
}

struct CatalogueResult: Identifiable {
  let id = UUID()
  let artist: String?
  let portrait: String?
  let canShuffle: Bool
  var releases: [CatalogueRelease]
  var count: Int { releases.reduce(0) { $0 + $1.editions.count } }
  var lookupName: String? { artist ?? releases.first?.first.credits.first }

  init(artist: String?, portrait: String?, canShuffle: Bool, editions: [CatalogueEdition]) {
    self.artist = artist
    self.portrait = portrait
    self.canShuffle = canShuffle
    // Preserve catalogue order and every path, even for identical covers.
    let groups = Dictionary(grouping: editions) { [CatalogueSearch.key($0.title), CatalogueSearch.key($0.credit)] }
    releases = editions.compactMap { item in
      let key = [CatalogueSearch.key(item.title), CatalogueSearch.key(item.credit)]
      guard let matches = groups[key], matches.first?.id == item.id else { return nil }
      return CatalogueRelease(editions: matches)
    }
  }
}

/// Optional secondary metadata never decides which recordings are playable.
struct CatalogueMetadata: Decodable {
  let collectionName: String
  let artistName: String
  let releaseDate: String
  var trackCount: Int? = nil

  static func fetch(artist: String) async throws -> [Self] {
    struct Response: Decodable { let results: [CatalogueMetadata] }
    var url = URLComponents(string: "https://itunes.apple.com/search")!
    url.queryItems = [URLQueryItem(name: "term", value: artist), URLQueryItem(name: "entity", value: "album"),
      URLQueryItem(name: "media", value: "music"), URLQueryItem(name: "country", value: "GB"),
      URLQueryItem(name: "limit", value: "200")]
    guard let endpoint = url.url else { return [] }
    let (data, _) = try await URLSession.shared.data(for: URLRequest(url: endpoint, timeoutInterval: 8))
    return try JSONDecoder().decode(Response.self, from: data).results
  }

  private static func title(_ name: String) -> String {
    CatalogueSearch.key(name)
      .replacingOccurrences(of: #"\s*[\[(]feat\.? [^\])]+[\])]"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"\s*[-–] (single|ep)$"#, with: "", options: .regularExpression)
  }

  static func enrich(_ release: CatalogueRelease, with entries: [Self]) -> CatalogueRelease {
    let title = title(release.first.title)
    let credits = release.first.credits.map(CatalogueSearch.key)
    let matches = entries.filter { entry in
      guard Self.title(entry.collectionName) == title else { return false }
      let artist = CatalogueSearch.key(entry.artistName)
      var names = artist.components(separatedBy: " & ")
      if let feature = entry.collectionName.firstMatch(of: #/(?i)feat\.? ([^\])]+)/#) {
        names.append(CatalogueSearch.key(String(feature.1)))
      }
      return credits.contains(artist) || (!credits.isEmpty && Set(names) == Set(credits))
    }
    var result = release
    guard !matches.isEmpty else { return result }
    let years = Set(matches.compactMap { Int($0.releaseDate.prefix(4)) })
    if years.count == 1, let year = years.first, year > 0, year <= Calendar.current.component(.year, from: Date()) {
      result.year = year
    }
    result.single = matches.allSatisfy {
      $0.trackCount == 1 || $0.collectionName.range(of: #"(?i) [-–] (single|ep)$"#, options: .regularExpression) != nil
    }
    return result
  }
}


@MainActor @Observable
final class CatalogueStore {
  var result: CatalogueResult?
  var recent: [String] = []
  var favourites: [String] = []
  var checking = false
  private let defaults: UserDefaults?
  init(defaults: UserDefaults? = .standard) { self.defaults = defaults }

  private var scope = ""
  private var cache: [String: (date: Date, result: CatalogueResult)] = [:]
  private var metadata: [String: [CatalogueMetadata]] = [:]

  func configure(bridge: String) {
    guard scope != bridge else { return }
    scope = bridge
    result = nil
    cache.removeAll()
    metadata.removeAll()
    recent = defaults?.stringArray(forKey: "music.recent." + scope) ?? []
    favourites = defaults?.stringArray(forKey: "music.favourites." + scope) ?? []
  }

  func remember(_ query: String) {
    recent.removeAll { CatalogueSearch.key($0) == CatalogueSearch.key(query) }
    recent = [query] + recent.prefix(9)
    defaults?.set(recent, forKey: "music.recent." + scope)
  }

  func clearRecent() {
    recent = []
    defaults?.removeObject(forKey: "music.recent." + scope)
  }

  func favourite(_ name: String) {
    if favourites.contains(name) { favourites.removeAll { $0 == name } }
    else { favourites.insert(name, at: 0) }
    defaults?.set(favourites, forKey: "music.favourites." + scope)
  }

  func cached(_ key: String) -> CatalogueResult? {
    guard let entry = cache[key], Date().timeIntervalSince(entry.date) < 300 else { return nil }
    return entry.result
  }

  func show(_ value: CatalogueResult, key: String) {
    if cache[key]?.result.id == value.id {
      result = value
      return
    }
    if cache.count >= 20, let oldest = cache.min(by: { $0.value.date < $1.value.date }) {
      cache.removeValue(forKey: oldest.key)
    }
    cache[key] = (Date(), value)
    result = value
  }

  func enrich(_ value: CatalogueResult) async {
    guard let name = value.lookupName, !name.isEmpty else { return }
    let entries: [CatalogueMetadata]
    if let saved = metadata[name] { entries = saved }
    else {
      guard let fetched = try? await CatalogueMetadata.fetch(artist: name), !Task.isCancelled,
            result?.id == value.id else { return }
      if metadata.count >= 20 { metadata.removeAll() }
      metadata[name] = fetched
      entries = fetched
    }
    guard result?.id == value.id else { return }
    var updated = value
    updated.releases = value.releases.map { CatalogueMetadata.enrich($0, with: entries) }
    if let key = cache.first(where: { $0.value.result.id == value.id })?.key {
      cache[key]?.result = updated
    }
    result = updated
  }
}

enum SearchTrackAction: String {
  case fromHere = "Play From Here"
  case play = "Play Now"
  case next = "Play Next"
  case queue = "Queue"

  struct Request: Equatable {
    let path: CinemaMusicPath
    let action: SearchTrackAction
  }

  func requests(tracks: [CapsuleTrack], index: Int, album: CinemaMusicPath?) -> [Request] {
    guard tracks.indices.contains(index), let path = tracks[index].roonPath else { return [] }
    guard self == .fromHere else { return [Request(path: path, action: self)] }

    // The bridge can jump within an album only when its tracks are direct children.
    // For grouped works and discs, follow the flattened album order shown on screen.
    if let album, tracks.allSatisfy({ track in
      guard var parent = track.roonPath, !parent.steps.isEmpty else { return false }
      parent.steps.removeLast()
      return parent == album
    }) {
      return [Request(path: path, action: .fromHere)]
    }
    var requests: [Request] = []
    for track in tracks[index...] {
      guard let path = track.roonPath else { return [] }
      requests.append(Request(path: path, action: requests.isEmpty ? .play : .queue))
    }
    return requests
  }
}

/// A play request may time out after Roon has already changed the room's queue.
/// Only a new start of the selected recording can stand in for its acknowledgement.
@MainActor
final class SearchTrackPlayback {
  private enum Status { case alreadyPlaying, waiting, confirmed }
  private let zoneId: String
  private let selected: CapsuleTrack
  private var status: Status

  init(zoneId: String, selected: CapsuleTrack, previous: Zone?) {
    self.zoneId = zoneId
    self.selected = selected
    status = previous?.state == .playing && Self.matches(previous?.track, selected) ? .alreadyPlaying : .waiting
  }

  private static func matches(_ track: Track?, _ selected: CapsuleTrack) -> Bool {
    guard let track, !selected.track.isEmpty,
          CatalogueSearch.key(track.title) == CatalogueSearch.key(selected.track) else { return false }
    if !selected.album.isEmpty, CatalogueSearch.key(track.album) != CatalogueSearch.key(selected.album) {
      return false
    }
    // The transport may credit the composer while the album lists performers.
    if let image = selected.imageKey, !image.isEmpty, image == track.imageKey { return true }
    return AISearchPlayback.artistsAlign(selected.artist, track.artist)
  }

  func observe(zoneId: String, state: PlaybackState, track: Track?) {
    guard zoneId == self.zoneId else { return }
    // A progress tick for a song already playing doesn't confirm a new command.
    if state != .playing || (track != nil && !Self.matches(track, selected)) {
      status = .waiting
    } else if track != nil && status == .waiting {
      status = .confirmed
    }
  }

  func run(
    _ requests: [SearchTrackAction.Request],
    confirmationWindow: Duration = .seconds(2),
    send: (SearchTrackAction.Request) async throws -> Void
  ) async throws {
    for (offset, request) in requests.enumerated() {
      try Task.checkCancellation()
      do {
        try await send(request)
      } catch {
        guard offset == 0 else {
          throw RoonAPIError.browseAction(
            "Playback started, but only \(offset - 1) of \(requests.count - 1) following tracks were queued. \(error.localizedDescription)")
        }
        guard request.action == .play || request.action == .fromHere,
              Self.isTimeout(error) else { throw error }
        // The zone event can arrive just after the HTTP failure. Never resend.
        let deadline = ContinuousClock.now + confirmationWindow
        while status != .confirmed && ContinuousClock.now < deadline {
          try await Task.sleep(for: .milliseconds(100))
        }
        guard status == .confirmed else { throw error }
      }
    }
  }

  private static func isTimeout(_ error: Error) -> Bool {
    if let error = error as? URLError { return error.code == .timedOut }
    if let error = error as? POSIXError { return error.code == .ETIMEDOUT }
    guard case let RoonAPIError.httpStatus(status, message) = error else { return false }
    if status == 408 || status == 504 { return true }
    // The history route wraps Roon and bridge errors in HTTP 400.
    guard status == 400, let message else { return false }
    return message.localizedCaseInsensitiveContains("timed out")
      || message.hasPrefix("Roon is taking too long.")
  }
}
