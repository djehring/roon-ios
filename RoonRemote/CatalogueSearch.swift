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

struct CatalogueEdition: Identifiable, Codable {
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

struct CatalogueRelease: Identifiable, Codable {
  let editions: [CatalogueEdition]
  var first: CatalogueEdition { editions[0] }
  var id: CinemaMusicPath { first.id }
  var year: Int?
  var single = false
}

struct CatalogueResult: Identifiable, Codable {
  let id: UUID
  let artist: String?
  let portrait: String?
  let canShuffle: Bool
  var releases: [CatalogueRelease]
  var enriched = false
  struct LoadedAlbum: Codable {
    let path: CinemaMusicPath
    let tracks: [CapsuleTrack]
    var resolvedPath: CinemaMusicPath?
    var playbackPath: CinemaMusicPath { resolvedPath ?? path }

    @MainActor
    static func load(_ path: CinemaMusicPath,
                     importTracks: (CinemaMusicPath) async throws -> [CapsuleTrack],
                     browse: (CinemaMusicPath) async throws -> CinemaMusicPage) async throws -> Self {
      func read(_ source: CinemaMusicPath) async throws -> Self {
        try Task.checkCancellation()
        let tracks = try await importTracks(source)
        guard !tracks.isEmpty, tracks.allSatisfy({ $0.roonPath != nil }) else {
          throw RoonAPIError.browseAction("This edition is unavailable. Choose another release.")
        }
        return Self(path: path, tracks: tracks, resolvedPath: source == path ? nil : source)
      }

      do {
        return try await read(path)
      } catch let error as RoonAPIError {
        switch error {
        case .httpStatus(400, _), .browseAction: break
        default: throw error
        }
        // An artist search can lose a release between displaying the grid and
        // reopening it. Search by title, requiring one unambiguous edition.
        try Task.checkCancellation()
        guard path.hierarchy == "search", let album = path.steps.last,
              let cover = album.imageKey, !cover.isEmpty,
              let credit = album.subtitle, !credit.isEmpty else { throw error }
        let query = ArtistCredits.searchQuery(album.title)
        guard query != path.query else { throw error }
        let root = try await browse(CinemaMusicPath(hierarchy: "search", query: query))
        guard let albums = root.items.first(where: { $0.kind == "list" && $0.title == "Albums" })
        else { throw error }
        try Task.checkCancellation()
        let page = try await browse(albums.path)
        let matches = page.items.filter {
          $0.kind == "list" && $0.imageKey == cover && $0.title == album.title && $0.subtitle == credit
        }
        guard matches.count == 1, let match = matches.first else { throw error }
        return try await read(match.path)
      }
    }
  }
  private var loadedAlbums: [LoadedAlbum] = []
  var count: Int { releases.reduce(0) { $0 + $1.editions.count } }
  var lookupName: String? { artist ?? releases.first?.first.credits.first }

  func cachedAlbum(for path: CinemaMusicPath) -> LoadedAlbum? {
    loadedAlbums.first { $0.path == path }
  }

  mutating func cacheAlbum(_ album: LoadedAlbum) {
    // An artist can have hundreds of editions. Keep the full grid but only
    // the last ten track lists loaded from it.
    loadedAlbums.removeAll { $0.path == album.path }
    loadedAlbums = [album] + loadedAlbums.prefix(9)
  }

  init(artist: String?, portrait: String?, canShuffle: Bool, editions: [CatalogueEdition]) {
    id = UUID()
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
  private(set) var recent: [RecentMusicSearch] = []
  var favourites: [String] = []
  var checking = false
  private let defaults: UserDefaults?
  private let files: RecentSearchFiles
  private var recentKey: String { "music.recent." + scope }

  init(defaults: UserDefaults? = .standard, directory: URL = URL.cachesDirectory.appending(path: "MusicSearch")) {
    self.defaults = defaults
    files = RecentSearchFiles(directory: defaults == nil ? nil : directory)
  }

  private var scope = ""
  private var cache: [String: (date: Date, result: CatalogueResult)] = [:]
  private var metadata: [String: [CatalogueMetadata]] = [:]

  func configure(bridge: String) {
    guard scope != bridge else { return }
    scope = bridge
    result = nil
    cache.removeAll()
    metadata.removeAll()
    if let data = defaults?.data(forKey: recentKey),
       let saved = try? JSONDecoder().decode([RecentMusicSearch].self, from: data) {
      recent = saved
      for entry in recent where !entry.isFresh(at: Date()) { files.remove(entry.id) }
    } else {
      // Older versions kept just the query strings. Their first tap populates the cache.
      recent = (defaults?.stringArray(forKey: recentKey) ?? []).map {
        RecentMusicSearch(query: $0, savedAt: .distantPast)
      }
    }
    favourites = defaults?.stringArray(forKey: "music.favourites." + scope) ?? []
  }

  func remember(_ query: String, mode: MusicSearchMode, discoveryOnly: Bool = false,
                results: RecentMusicSearch.Results, now: Date = Date()) {
    let id: UUID
    switch results {
    case .catalogue(let result): id = result.id
    case .discovery: id = UUID()
    }
    let entry = RecentMusicSearch(id: id, query: query, mode: mode, discoveryOnly: discoveryOnly, savedAt: now)
    if results.hasPlayableMusic { files.save(results, for: entry.id) }
    moveToFront(entry)
  }

  func reopen(_ entry: RecentMusicSearch, now: Date = Date()) async -> RecentMusicSearch.Results? {
    guard recent.contains(where: { $0.id == entry.id }) else { return nil }
    guard entry.isFresh(at: now) else { files.remove(entry.id); return nil }
    guard let saved = await files.load(entry.id), saved.hasPlayableMusic,
          !Task.isCancelled, recent.contains(where: { $0.id == entry.id }) else { return nil }
    moveToFront(entry)
    return saved
  }

  private func moveToFront(_ entry: RecentMusicSearch) {
    let key = CatalogueSearch.key(entry.query)
    let updated = [entry] + recent.filter { $0.id != entry.id && CatalogueSearch.key($0.query) != key }.prefix(9)
    let retained = Set(updated.map(\.id))
    for old in recent where !retained.contains(old.id) { files.remove(old.id) }
    recent = updated
    defaults?.set(try? JSONEncoder().encode(recent), forKey: recentKey)
  }

  func clearRecent() {
    for entry in recent { files.remove(entry.id) }
    recent = []
    cache.removeAll()
    defaults?.removeObject(forKey: recentKey)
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
    guard !value.enriched, let name = value.lookupName, !name.isEmpty else { return }
    let entries: [CatalogueMetadata]
    if let saved = metadata[name] { entries = saved }
    else {
      guard let fetched = try? await CatalogueMetadata.fetch(artist: name), !Task.isCancelled,
            result?.id == value.id else { return }
      if metadata.count >= 20 { metadata.removeAll() }
      metadata[name] = fetched
      entries = fetched
    }
    guard var updated = result, updated.id == value.id else { return }
    updated.releases = value.releases.map { CatalogueMetadata.enrich($0, with: entries) }
    updated.enriched = true
    updateCatalogue(updated)
  }

  func rememberAlbum(_ album: CatalogueResult.LoadedAlbum, resultID: UUID) {
    guard var updated = result, updated.id == resultID, !album.tracks.isEmpty,
          album.tracks.allSatisfy({ $0.roonPath != nil }) else { return }
    updated.cacheAlbum(album)
    updateCatalogue(updated)
  }

  private func updateCatalogue(_ updated: CatalogueResult) {
    if let key = cache.first(where: { $0.value.result.id == updated.id })?.key {
      cache[key]?.result = updated
    }
    result = updated
    if recent.contains(where: { $0.id == updated.id }) {
      files.save(.catalogue(updated), for: updated.id)
    }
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
