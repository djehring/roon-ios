import Foundation
import Testing

@MainActor
@Suite("Recent music searches")
struct RecentMusicSearchTests {
  private let query = "Beethoven sonatas"
  private let albumPath = CinemaMusicPath(hierarchy: "search", query: "Beethoven", steps: [
    CinemaMusicStep(title: "Albums", index: 1),
    CinemaMusicStep(title: "Sonatas", subtitle: "[[42|Pianist]]", imageKey: "cover", index: 3)
  ])

  private var album: MusicDiscoveryResult {
    let tracks = ["Extra", "Adagio", "Allegro"].enumerated().map { index, title in
      var path = albumPath
      path.steps.append(CinemaMusicStep(title: title, index: index))
      return CapsuleTrack(artist: "Pianist", track: title, album: "Sonatas", entryId: "id-\(index)",
        imageKey: "cover", roonPath: path, matchPolicy: "exact")
    }
    return MusicDiscoveryResult(id: "expired-id", kind: "album", title: "Sonatas", artist: "Pianist",
      album: "Sonatas", available: true, tracks: tracks, workTracks: Array(tracks.dropFirst()),
      workTitle: "Sonata", path: albumPath)
  }

  private func discovery(_ results: [MusicDiscoveryResult]) -> RecentMusicSearch.Results {
    .discovery(MusicDiscoveryResponse(mode: "albums", query: query, message: "Verified", results: results),
      CapsuleSearchContext(query: query))
  }

  @Test func persistentResultsKeepTheirModeAndPathsButExpireFromOriginalSearch() async throws {
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    let directory = URL.temporaryDirectory.appending(path: suite)
    defer {
      preferences.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let now = Date()
    let first = CatalogueStore(defaults: preferences, directory: directory)
    first.configure(bridge: "one")
    let original = discovery([album])
    first.remember(query, mode: .albums, discoveryOnly: true, results: original, now: now)
    first.remember("another", mode: .tracks, results: discovery([]))

    let store = CatalogueStore(defaults: preferences, directory: directory)
    store.configure(bridge: "one")
    let entry = try #require(store.recent.last)
    #expect(entry.query == query)
    #expect(entry.mode == .albums)
    #expect(entry.discoveryOnly)
    store.configure(bridge: "two")
    #expect(store.recent.isEmpty)
    #expect(await store.reopen(entry) == nil)
    store.clearRecent()
    store.configure(bridge: "one")

    let twoWeeks = now.addingTimeInterval(14 * 86400)
    let saved = await store.reopen(entry, now: twoWeeks.addingTimeInterval(-1))
    guard case let .discovery(response, context) = saved, case let .discovery(_, initial) = original else {
      Issue.record("A recent search should survive a relaunch")
      return
    }
    #expect(context == initial)
    #expect(response.results == [album])
    #expect(response.message == "Verified")
    #expect(store.recent.first?.id == entry.id)
    #expect(await store.reopen(entry, now: twoWeeks) == nil)
    #expect(await RecentSearchFiles(directory: directory).load(entry.id) == nil)
  }

  @Test func legacyHistoryEvictionClearAndCorruptFiles() async throws {
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    let directory = URL.temporaryDirectory.appending(path: suite)
    defer {
      preferences.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    preferences.set([query], forKey: "music.recent.one")
    let store = CatalogueStore(defaults: preferences, directory: directory)
    store.configure(bridge: "one")
    let old = try #require(store.recent.first)
    #expect(old.query == query)
    #expect(old.mode == .auto)
    #expect(await store.reopen(old) == nil)
    store.remember(query.uppercased(), mode: .tracks, results: discovery([album]))
    #expect(store.recent.count == 1)
    let first = try #require(store.recent.first)
    let files = RecentSearchFiles(directory: directory)
    #expect(await files.load(first.id) != nil)
    try Data("bad data".utf8).write(to: directory.appending(path: first.id.uuidString))
    #expect(await store.reopen(first) == nil)
    for i in 0..<10 {
      store.remember("search \(i)", mode: .auto, results: discovery([album]))
    }
    #expect(store.recent.count == 10)
    #expect(await files.load(first.id) == nil)
    let latest = try #require(store.recent.first)
    #expect(await files.load(latest.id) != nil)
    store.clearRecent()
    #expect(store.recent.isEmpty)
    #expect(preferences.object(forKey: "music.recent.one") == nil)
    #expect(await files.load(latest.id) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
  }

  @Test func noPlayableMatchesAreSearchedAgain() async throws {
    let store = CatalogueStore(defaults: nil)
    var unavailable = album
    unavailable.available = false
    for results in [[], [unavailable]] {
      store.remember(query, mode: .albums, results: discovery(results))
      let entry = try #require(store.recent.first)
      #expect(await store.reopen(entry) == nil)
    }
  }

  @Test(arguments: [0, 1, 2])
  func missingArtistAlbumRequiresOneMatchingEdition(matches: Int) async throws {
    let root = CinemaMusicPath(hierarchy: "search", query: "Sonatas")
    var section = root
    section.steps.append(CinemaMusicStep(title: "Albums", index: 2))
    let albums = CinemaMusicItem(title: "Albums", kind: "list", path: section)
    var fresh = section
    fresh.steps.append(try #require(albumPath.steps.last))
    let exact = CinemaMusicItem(title: "Sonatas", subtitle: "[[42|Pianist]]", imageKey: "cover",
      kind: "list", path: fresh)
    var other = exact
    other.imageKey = "remaster"
    var imports: [CinemaMusicPath] = []
    do {
      let loaded = try await CatalogueResult.LoadedAlbum.load(albumPath) { path in
        imports.append(path)
        if path == albumPath { return [] }
        var track = path
        track.steps.append(CinemaMusicStep(title: "Adagio", index: 1))
        return [CapsuleTrack(artist: "Pianist", track: "Adagio", album: "Sonatas", roonPath: track)]
      } browse: { path in
        #expect(path == root || path == section)
        return CinemaMusicPage(title: "Search", kind: "list", path: path,
          items: path == root ? [albums] : [other] + Array(repeating: exact, count: matches))
      }
      #expect(matches == 1)
      #expect(imports == [albumPath, fresh])
      #expect(loaded.path == albumPath)
      #expect(loaded.playbackPath == fresh)
      #expect(SearchTrackAction.fromHere.requests(tracks: loaded.tracks, index: 0,
        album: loaded.playbackPath).first?.action == .fromHere)
    } catch RoonAPIError.browseAction {
      #expect(matches != 1)
      #expect(imports == [albumPath])
    }
  }

  @Test func catalogueRetainsEditionsAndTracksLoadedAfterTheSearch() async throws {
    let row = BrowseNode(id: "row", title: album.title, subtitle: album.artist, symbol: "music.note",
      actions: [], isPrompt: false, children: [], itemKey: "temporary", imageKey: "cover",
      hierarchy: "search", hint: "list", musicPath: albumPath)
    let edition = try #require(CatalogueEdition(row))
    let result = CatalogueResult(artist: nil, portrait: nil, canShuffle: false, editions: [edition])
    let store = CatalogueStore(defaults: nil)
    store.remember(query, mode: .auto, results: .catalogue(result))
    store.show(result, key: query)
    var resolved = albumPath
    resolved.query = "Sonatas"
    store.rememberAlbum(.init(path: albumPath, tracks: album.tracks, resolvedPath: resolved), resultID: result.id)
    store.result = nil
    let entry = try #require(store.recent.first)
    let saved = try #require(await store.reopen(entry))
    let data = try JSONEncoder().encode(saved)
    #expect(!String(decoding: data, as: UTF8.self).contains("temporary"))
    guard case let .catalogue(restored) = try JSONDecoder().decode(RecentMusicSearch.Results.self, from: data)
    else { Issue.record("Missing catalogue"); return }
    #expect(restored.releases.first?.first.id == albumPath)
    #expect(restored.cachedAlbum(for: albumPath)?.tracks == album.tracks)
    #expect(restored.cachedAlbum(for: albumPath)?.playbackPath == resolved)
    var catalogue = restored
    for index in 1...10 {
      var another = albumPath
      another.steps.append(CinemaMusicStep(title: "Edition", index: index))
      catalogue.cacheAlbum(.init(path: another, tracks: album.tracks))
      #expect(catalogue.cachedAlbum(for: another)?.tracks == album.tracks)
    }
    #expect(catalogue.cachedAlbum(for: albumPath)?.tracks == nil)
  }

  @Test(arguments: [false, true])
  func playsRestoredAlbumOrOnlyItsWorkWithoutUsingServerIDs(workOnly: Bool) async throws {
    var played: [CinemaMusicPath] = []
    let response = try await MusicDiscoveryPlayback.play([album], workOnly: workOnly, restored: true) {
      Issue.record("Tried to use a stale discovery ID")
      throw URLError(.badServerResponse)
    } resolve: { path in
      #expect(path == albumPath)
      var current = album.tracks
      current[0].artist = "[[42|Pianist]]"
      current[0].entryId = "new-import"
      return current
    } playAlbum: { played.append($0) } playTracks: { tracks in
      played += tracks.compactMap(\.roonPath)
      return []
    }
    #expect(played == (workOnly ? album.workTracks.compactMap(\.roonPath) : [albumPath]))
    #expect(response.tracks == (workOnly ? album.workTracks : album.tracks))
  }

  @Test func changedSelectionStopsBeforeAnyPlayback() async {
    var actions = 0
    await #expect(throws: RoonAPIError.self) {
      _ = try await MusicDiscoveryPlayback.play([album], workOnly: false, restored: true) {
        Issue.record("Unexpected live request")
        return MusicDiscoveryPlayback(tracks: [])
      } resolve: { _ in album.tracks.reversed() } playAlbum: { _ in actions += 1 }
        playTracks: { _ in actions += 1; return [] }
    }
    #expect(actions == 0)
  }

  @Test func onlyExplicitlyExpiredLiveIDsCanFallBackToSavedTrackPaths() async throws {
    let selections = album.tracks.reversed().map { track in
      MusicDiscoveryResult(id: track.track, kind: "track", title: track.track, artist: track.artist,
        album: track.album, available: true, tracks: [track], workTracks: [], path: track.roonPath)
    }
    var plays = 0
    func play(failingWith error: Error) async throws -> MusicDiscoveryPlayback {
      try await MusicDiscoveryPlayback.play(selections, workOnly: false, restored: false) {
        throw error
      } resolve: { path in album.tracks.filter { $0.roonPath == path } }
        playAlbum: { _ in Issue.record("Unexpected album action") }
        playTracks: { tracks in
          #expect(tracks == Array(album.tracks.reversed()))
          plays += 1
          return []
        }
    }
    await #expect(throws: URLError.self) { try await play(failingWith: URLError(.timedOut)) }
    await #expect(throws: RoonAPIError.self) { try await play(failingWith: RoonAPIError.httpStatus(409, "Busy")) }
    #expect(plays == 0)
    _ = try await play(failingWith: RoonAPIError.httpStatus(409, "These results have expired. Please search again."))
    #expect(plays == 1)
  }
}
