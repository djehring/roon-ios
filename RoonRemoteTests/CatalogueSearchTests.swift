import Foundation
import Testing

@MainActor
@Suite("Direct Roon search")
struct CatalogueSearchTests {
  private func row(_ name: String, _ subtitle: String, index: Int = 0, hint: String = "list") -> BrowseNode {
    let path = CinemaMusicPath(hierarchy: "search", query: "Cara Dillon", steps: [
      CinemaMusicStep(title: name, subtitle: subtitle, index: index)
    ])
    return BrowseNode(id: name, title: name, subtitle: subtitle, symbol: "music.note", actions: [],
      isPrompt: false, children: [], itemKey: "key-\(name)", imageKey: "image-\(name)", hierarchy: "search",
      hint: hint, musicPath: path)
  }

  @Test(arguments: ["Cara Dillon", "Cara Dillon albums", "list all of Cara Dillon's albums",
    "Show me all albums by Cara Dillon", "Cara Dillon’s albums", "Albums by Cara Dillon", "Cara Dillon discography"])
  func artistListDoesNotOpenRecordings(query: String) async throws {
    let request = try #require(CatalogueSearch(query, mode: .auto))
    #expect(request.term == "Cara Dillon")
    var calls: [String] = []
    let result = await request.lookup { key, input in
      calls.append(key ?? input ?? "")
      if key == nil {
        return BrowsePage(title: "Search", items: [row("Cara Dillon", "5 Albums"), row("Albums", "32 Results")])
      }
      return BrowsePage(title: "Albums", items: [
        row("Cara Dillon", "Cara Dillon"), row("After the Morning", "Cara Dillon", index: 1),
        row("After the Morning", "[[12|Cara Dillon]]", index: 2),
        row("River", "[[12|Cara Dillon]] / [[13|Sam Lakeman]]"), row("Other", "Cara Dillon Tribute"),
        row("Play", "Cara Dillon", hint: "action")
      ])
    }
    #expect(calls == ["Cara Dillon", "key-Albums"])
    let match = try #require(result)
    #expect(match.artist == "Cara Dillon")
    #expect(match.portrait == "image-Cara Dillon")
    #expect(match.count == 4)
    #expect(match.releases.map(\.first.title) == ["Cara Dillon", "After the Morning", "River"])
    #expect(match.releases[1].editions.count == 2)
    #expect(match.releases[2].first.credits.count == 2)
  }

  @Test func leavesInterpretationToDiscovery() async throws {
    #expect(CatalogueSearch("Cara Dillon", mode: .tracks) == nil)
    #expect(CatalogueSearch("Latest recordings of Elgar", mode: .albums) == nil)
    #expect(CatalogueSearch("Latest Cara Dillon albums", mode: .auto) == nil)
    #expect(CatalogueSearch("UK top ten", mode: .auto) == nil)
    let request = try #require(CatalogueSearch("Yesterday", mode: .auto))
    let result = await request.lookup { key, _ in
      #expect(key == nil)
      return BrowsePage(title: "Search", items: [row("Yesterday", "The Beatles", hint: "action_list"), row("Albums", "5 Results")])
    }
    #expect(result == nil)
  }

  @Test func namedAlbumRequiresExactArtistAndTitle() async throws {
    let request = try #require(CatalogueSearch("Old Sock by Eric Clapton", mode: .auto))
    #expect(request.term == "Old Sock Eric Clapton")
    let result = await request.lookup { key, _ in
      if key == nil { return BrowsePage(title: "Search", items: [row("Albums", "3 Results")]) }
      return BrowsePage(title: "Albums", items: [row("Old Sock", "Eric Clapton Tribute"),
        row("Old Sock (MFiT Version)", "Eric Clapton"), row("Old Sock (Live)", "Eric Clapton")])
    }
    #expect(result?.artist == nil)
    #expect(result?.releases.map(\.first.title) == ["Old Sock (MFiT Version)"])
  }

  @Test func metadataRequiresConsistentYearsAndRespectsEdition() throws {
    let item = try #require(CatalogueEdition(row("River", "Cara Dillon")))
    let release = CatalogueRelease(editions: [item])
    func entry(_ name: String, _ artist: String, _ date: String) -> CatalogueMetadata {
      CatalogueMetadata(collectionName: name, artistName: artist, releaseDate: date)
    }
    let matches = [entry("River - Single", "Cara Dillon", "2018-12-01"),
                   entry("River (Live) - Single", "Cara Dillon", "2017-11-02"),
                   entry("River", "Another artist", "2015-01-01")]
    let updated = CatalogueMetadata.enrich(release, with: matches)
    #expect(updated.single)
    #expect(updated.year == 2018)
    #expect(CatalogueMetadata.enrich(release, with: matches + [entry("River", "Cara Dillon", "2019")]).year == nil)
  }

  @Test func albumTrackActionsPreserveTheSelectedOccurrence() {
    let album = CinemaMusicPath(hierarchy: "search", query: "Miles Davis",
      steps: [CinemaMusicStep(title: "Kind of Blue", index: 2)])
    var tracks = ["First", "Same", "Same", "Last"].enumerated().map { index, title in
      var path = album
      path.steps.append(CinemaMusicStep(title: title, index: index))
      return CapsuleTrack(artist: "Miles Davis", track: title, album: "Kind of Blue", roonPath: path)
    }
    for action in [SearchTrackAction.fromHere, .play, .next, .queue] {
      let result = action.requests(tracks: tracks, index: 2, album: album)
      #expect(result.count == 1)
      #expect(result.first?.path == tracks[2].roonPath)
      #expect(result.first?.action == action)
    }

    tracks[2].roonPath?.steps.insert(CinemaMusicStep(title: "Disc 2", index: 4), at: 1)
    let grouped = SearchTrackAction.fromHere.requests(tracks: tracks, index: 1, album: album)
    #expect(grouped.map(\.action) == [.play, .queue, .queue])
    #expect(grouped.map(\.path) == tracks.dropFirst().compactMap(\.roonPath))
    tracks[3].roonPath = nil
    #expect(SearchTrackAction.fromHere.requests(tracks: tracks, index: 1, album: album).isEmpty)
    #expect(SearchTrackAction.queue.requests(tracks: tracks, index: 1, album: album).count == 1)
  }

  @Test func changingBridgeDropsCachedResults() {
    let store = CatalogueStore()
    store.configure(bridge: "test-1")
    let result = CatalogueResult(artist: "Cara Dillon", portrait: nil, canShuffle: false, editions: [])
    store.show(result, key: "artist")
    #expect(store.cached("artist")?.id == result.id)
    store.configure(bridge: "test-2")
    #expect(store.cached("artist") == nil)
    #expect(store.result == nil)
  }
}

@MainActor
@Suite("Search album playback confirmation")
struct SearchTrackPlaybackTests {
  private let path = CinemaMusicPath(hierarchy: "search", query: "Miles Davis")
  private let selected = CapsuleTrack(artist: "[[12|Miles Davis]]", track: "Blue in Green", album: "Kind of Blue")
  private let current = Track(id: "3", title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue",
    position: "0:01", remaining: "5:36", progress: 0, imageKey: nil)

  @Test func confirmedTimeoutOpensNowPlayingWithoutRetrying() async {
    let playback = SearchTrackPlayback(zoneId: "office", selected: selected, previous: nil)
    let feedback = BrowsePlayback()
    var sends = 0
    var opened = false
    await feedback.run(actionTitle: "Play From Here", room: "Office", feedbackDuration: .zero) {
      try await playback.run([.init(path: path, action: .fromHere)]) { _ in
        sends += 1
        playback.observe(zoneId: "office", state: .playing, track: current)
        throw URLError(.timedOut)
      }
    } showNowPlaying: { opened = true }
    #expect(sends == 1)
    #expect(opened)
    #expect(feedback.error == nil)
  }

  @Test func acceptsZoneEventJustAfterBridgeTimeout() async throws {
    let playback = SearchTrackPlayback(zoneId: "office", selected: selected, previous: nil)
    try await playback.run([.init(path: path, action: .fromHere)]) { _ in
      Task { @MainActor in playback.observe(zoneId: "office", state: .playing, track: current) }
      throw RoonAPIError.httpStatus(400, "Operation timed out.")
    }
  }

  @Test(arguments: ["no event", "other room", "album opener", "other album", "other artist", "paused", "already playing"])
  func unconfirmedTimeoutStillFails(_ scenario: String) async {
    let previous = Zone(id: "office", name: "Office", track: current, state: .playing)
    let playback = SearchTrackPlayback(zoneId: "office", selected: selected,
      previous: scenario == "already playing" ? previous : nil)
    var track = current
    if scenario == "album opener" { track.title = "So What" }
    if scenario == "other album" { track.album = "Live" }
    if scenario == "other artist" { track.artist = "Another musician" }
    await #expect(throws: URLError(.timedOut)) {
      try await playback.run([.init(path: path, action: .fromHere)], confirmationWindow: .zero) { _ in
        if scenario != "no event" {
          playback.observe(zoneId: scenario == "other room" ? "kitchen" : "office",
            state: scenario == "paused" ? .paused : .playing, track: track)
        }
        throw URLError(.timedOut)
      }
    }
  }

  @Test(arguments: [SearchTrackAction.next, .queue, .play])
  func neverMasksQueueTimeoutsOrExplicitPlayFailures(_ action: SearchTrackAction) async {
    let playback = SearchTrackPlayback(zoneId: "office", selected: selected, previous: nil)
    let failure: URLError = action == .play ? URLError(.notConnectedToInternet) : URLError(.timedOut)
    await #expect(throws: failure) {
      try await playback.run([.init(path: path, action: action)], confirmationWindow: .zero) { _ in
        playback.observe(zoneId: "office", state: .playing, track: current)
        throw failure
      }
    }
  }

  @Test func groupedAlbumContinuesOnceAndReportsLaterQueueTimeout() async {
    let playback = SearchTrackPlayback(zoneId: "office", selected: selected, previous: nil)
    let requests = [SearchTrackAction.play, .queue, .queue].map { SearchTrackAction.Request(path: path, action: $0) }
    var sent: [SearchTrackAction] = []
    do {
      try await playback.run(requests) { request in
        sent.append(request.action)
        playback.observe(zoneId: "office", state: .playing, track: current)
        throw URLError(.timedOut)
      }
      Issue.record("Expected a partial queue failure")
    } catch {
      #expect(error.localizedDescription.contains("only 0 of 2 following tracks were queued"))
    }
    #expect(sent == [.play, .queue])
  }
}
