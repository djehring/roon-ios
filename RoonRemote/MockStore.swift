import Foundation
import SwiftUI
import UIKit

@MainActor
@Observable
final class MockStore {
  var session: AppSession
  var selectedTab: AppTab = .nowPlaying
  var browsePlayback = BrowsePlayback()
  var appearance: Appearance
  var pinDigits = ""
  var pinError = false
  var pairFailure: String?
  var selectedZoneId: String
  var isPlaying: Bool = false
  var showZonePicker = false
  var showVolume = false
  var showQueue = false
  var showStory = false
  var showZonePanel = false
  /// Transient hardware/keyboard volume readout (Roon-style overlay).
  var volumeHUD: VolumeHUD?
  @ObservationIgnored private var volumeHUDHideTask: Task<Void, Never>?
  var zonePanelTab: ZonePanelTab = .switchZone
  var showSharePreview = false
  var isRecordingAction = false
  var searchSegment: SearchSegment = .ai
  #if os(iOS)
  @ObservationIgnored private var searchPlayback: SearchTrackPlayback?
  private(set) var restoredSearch: RecentMusicSearch?
  #if DEBUG
  let catalogue = CatalogueStore(defaults: MockStore.wantsDemoContent ? MockStore.demoSearchDefaults : .standard)
  #else
  let catalogue = CatalogueStore()
  #endif
  #endif
  var aiQuery = "" {
    didSet {
      guard aiQuery != oldValue else { return }
      #if os(iOS)
      cancelAISearch()
      restoredSearch = nil
      catalogue.result = nil
      #endif
      aiSearchContext = nil
      aiResults = []
      discoveryResponse = nil
      aiError = nil
    }
  }
  var aiResults: [SuggestedTrack] = []
  var discoveryResponse: MusicDiscoveryResponse?
  var discoveryMode: MusicSearchMode = .auto {
    didSet {
      guard oldValue != discoveryMode else { return }
      #if os(iOS)
      cancelAISearch()
      restoredSearch = nil
      catalogue.result = nil
      #endif
      discoveryResponse = nil
      aiResults = []
      aiError = nil
    }
  }
  @ObservationIgnored private var discoveryPlayback: DiscoveryPlaybackConfirmation?
  var aiPlaying = false
  var aiSearchContext: CapsuleSearchContext?
  var cinema = CapsuleLibrary()
  var aiLoading = false
  @ObservationIgnored private var aiSearchTask: Task<Void, Never>?
  @ObservationIgnored private var aiSearchID = 0
  var aiError: String?
  var canSubmitAISearch: Bool {
    !aiLoading && !aiQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  var cameraHint = ""
  var hasPhoto = false
  var recognizedAlbums: [BrowseNode] = []
  var recognizeLoading = false

  /// What the queue screens should show: the tracks still to come. `queue` keeps
  /// the bridge's payload verbatim, current track included, because
  /// `playFromHere` addresses items by their queue id.
  var upcomingQueue: [QueueItem] {
    QueueTimeline.upcoming(queue: queue, current: currentTrack)
  }

  var upNext: QueueItem? {
    QueueTimeline.upNext(queue: queue, current: currentTrack)
  }
  var toolbar: [ToolbarAction]
  var customActions: [CustomAction] = []
  var groupedOutputIds: Set<String> = []
  var pendingGroupIds: Set<String> = []
  var zones: [Zone] = []
  var queue: [QueueItem] = []
  private var queuesByZone: [String: [QueueItem]] = [:]
  /// Latest outputs for every room, so switching rooms never shows the
  /// previous room's outputs while waiting for the next zone event.
  private var outputsByZone: [String: [Output]] = [:]
  var outputs: [Output] = []
  var library: [LibraryEntry]
  var discoveredBridges: [DiscoveredBridge] = []
  var selectedBridge: DiscoveredBridge?
  var manualHost = ""
  var discoveryError: String?
  var isDiscovering = false
  /// Paired launch starts `.main` before the first state event. The overlay
  /// stays up until rooms or SYNC arrive, or reconnect gives up.
  var isAwaitingServer = false
  var historyConnectionRevision = 0
  var syncState: RoonSyncState = .starting
  var pairingPinDisplay = ""
  var bridgeVersion = ""
  var storyTitle = ""
  var storyBody = ""
  var storyLoading = false
  var storyError: String?
  var artwork = ArtworkCache(budget: 32 * 1024 * 1024)
  var browseCache: [String: [BrowseNode]] = [:]
  var recordingPath: [String] = []
  var recordingHierarchy: String?
  var houseOutputs: [OutputDescription] = []
  var libraryLaunchHierarchy: String?
  var libraryLaunchArtist: ArtistDiscography?
  private var albumArtistCredits: [NowPlayingAlbum: [String]] = [:]

  static let shared = MockStore()

  let client = RoonAPIClient()
  private let discovery = BonjourDiscovery()
  private let zoneDefaults = UserDefaults.standard
  private var pinnedTrack: Track?
  private var replacedTrack: Track?
  /// Zone ticks arrive about once a second. A local pause/play must not be
  /// overwritten by a tick that still says the previous state.
  private var holdPlaybackUntil: Date?
  /// Optimistic skip/play-from-here is the same idea. It must yield once
  /// the core has had time to catch up, or a change from another client
  /// stays hidden behind the pin.
  private var holdPinnedUntil: Date?
  private var lastEventAt: Date? = Date()
  private var lastZoneEventAt: [String: Date] = [:]
  var selectedZoneUpdatedAt: Date? { lastZoneEventAt[selectedZoneId] }
  private var lastLivenessRefreshAt: Date?
  private var livenessTask: Task<Void, Never>?
  private var holdQueueUntil: Date?
  private var heldQueue: [QueueItem]?
  private var browseChain: Task<Void, Never> = Task {}
  private var cinemaBrowsePaths: [String: CinemaMusicPath] = [:]
  private var coverInFlight = 0
  private var coverWaiters: [CheckedContinuation<Void, Never>] = []
  private var coverPauseCount = 0
  private var coverRequests: Set<ArtworkCache.Key> = []
  // A regular-width grid shows several times the artwork of a phone list, so the
  // throttle that suited one column would leave iPad cells blank far too long.
  private let coverLimit = 6

  init() {
    library = Self.libraryRoots
    toolbar = Self.defaultToolbar
    if let stored = zoneDefaults.string(forKey: "appearance"),
       let value = Appearance(rawValue: stored)
    {
      appearance = value
    } else {
      appearance = .system
    }
    selectedZoneId = zoneDefaults.string(forKey: "selectedZoneId") ?? ""
    if let data = zoneDefaults.data(forKey: "toolbar"),
       let saved = try? JSONDecoder().decode([ToolbarAction].self, from: data)
    {
      toolbar = saved
    }
    if client.isPaired {
      session = .main
      isAwaitingServer = true
    } else {
      session = .onboarding(.localNetwork)
    }
    client.onState = { [weak self] state in
      Task { @MainActor in self?.applyState(state) }
    }
    client.onZone = { [weak self] zone in
      Task { @MainActor in self?.applyZone(zone) }
    }
    client.onQueue = { [weak self] queue in
      Task { @MainActor in self?.applyQueue(queue) }
    }
    client.onConfig = { [weak self] config in
      Task { @MainActor in self?.applyConfig(config) }
    }
    client.onEventsFailed = { [weak self] error in
      NowPlayingDiagnostics.record("events.failed", detail: error.localizedDescription)
      Task { @MainActor in self?.discoveryError = error.localizedDescription }
    }
    client.onHeartbeat = { [weak self] in
      Task { @MainActor in self?.noteEvent() }
    }
    if client.isPaired {
      Task { await self.reconnect() }
    }
    startEventLiveness()
    #if os(iOS)
    PhoneWatchSync.shared.activate(store: self)
    #endif
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.artwork.evictUnpinned() }
    }
    #if DEBUG
    if Self.wantsDemoContent || Self.wantsDemoOnboarding {
      applyDemoContent()
      applyCinemaPreviewIfRequested()
      if Self.wantsDemoOnboarding {
        session = .onboarding(.localNetwork)
      }
    }
    #endif
  }

  var selectedZone: Zone {
    zones.first { $0.id == selectedZoneId } ?? zones.first ?? Zone(
      id: "",
      name: "No zone",
      track: nil,
      state: .stopped
    )
  }

  var currentTrack: Track? { selectedZone.track }

  func artistNames(for track: Track) -> [String] {
    if let names = albumArtistCredits[NowPlayingAlbum(track: track)], !names.isEmpty { return names }
    return ArtistCredits.names(in: track.artist)
  }

  func loadArtistCredits(for track: Track) async {
    let album = NowPlayingAlbum(track: track)
    guard albumArtistCredits[album] == nil else { return }
    let zoneId = selectedZoneId
    do {
      let names = try await album.artistNames { path in
        #if DEBUG
        if Self.wantsDemoContent { return self.demoArtistCreditPage(path: path) }
        #endif
        // This read-only browser uses its own session, preserving Library's
        // current browse keys while Now Playing resolves album credits.
        return try await self.client.browseCinemaMusic(path, zoneId: zoneId)
      }
      guard !Task.isCancelled else { return }
      if albumArtistCredits.count >= 64 { albumArtistCredits.removeAll() }
      albumArtistCredits[album] = names ?? []
    } catch {
      // Preserve the supplied credit if metadata is temporarily unavailable.
      // An unsuccessful request can retry when Now Playing is opened again.
    }
  }

  var colorScheme: ColorScheme? {
    switch appearance {
    case .system: nil
    case .dark: .dark
    case .light: .light
    }
  }

  func replayOnboarding() {
    #if os(iOS)
    cancelAISearch()
    catalogue.configure(bridge: "")
    aiQuery = ""
    #endif
    Task { await client.unpair() }
    pinDigits = ""
    pinError = false
    zones = []
    queue = []
    queuesByZone = [:]
    albumArtistCredits = [:]
    outputs = []
    isAwaitingServer = false
    isDiscovering = false
    session = .onboarding(.localNetwork)
    publishWatchSnapshot()
  }

  func advanceOnboarding() {
    guard case let .onboarding(step) = session else { return }
    switch step {
    case .localNetwork:
      session = .onboarding(.findingBridge)
      isDiscovering = true
      Task { await discoverBridges() }
    case .findingBridge:
      session = .onboarding(.pin)
    case .pin:
      session = .onboarding(.waitingForCore)
      Task { await waitForCore() }
    case .waitingForCore:
      session = .onboarding(.chooseZone)
    case .chooseZone:
      session = .main
      publishWatchSnapshot()
    }
  }

  func useManualHost() {
    let trimmed = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parsed = Self.parseHost(trimmed) else {
      discoveryError = "Use host:port, for example 192.168.0.14:3000"
      return
    }
    client.setBridge(host: parsed.host, port: parsed.port)
    selectedBridge = DiscoveredBridge(
      name: parsed.host,
      host: parsed.host,
      port: parsed.port,
      version: nil
    )
    session = .onboarding(.pin)
  }

  func selectBridge(_ bridge: DiscoveredBridge) {
    selectedBridge = bridge
    client.setBridge(host: bridge.host, port: bridge.port)
    session = .onboarding(.pin)
  }

  func submitPin() {
    guard pinDigits.count == 6 else {
      pinError = true
      return
    }
    Task { await pair(pin: pinDigits) }
  }

  func selectZone(_ id: String) {
    clearPinnedTrack()
    holdPlaybackUntil = nil
    selectedZoneId = id
    zoneDefaults.set(id, forKey: "selectedZoneId")
    isPlaying = selectedZone.state == .playing || selectedZone.state == .loading
    loadCurrentArtwork(selectedZone.track?.imageKey)
    // Empty rather than the previous room's tracks: a stale queue reads as this
    // room's, which is worse than showing nothing until the event arrives.
    queue = queuesByZone[selectedZone.id] ?? []
    outputs = outputsByZone[selectedZone.id] ?? []
    groupedOutputIds = Set(outputs.map(\.id))
    pendingGroupIds = groupedOutputIds
    showZonePicker = false
    publishWatchSnapshot()
  }

  func finishOnboarding() {
    session = .main
    isAwaitingServer = false
    publishWatchSnapshot()
  }

  var showsFindingServer: Bool {
    FindingServerGate.isVisible(
      isAwaitingServer: isAwaitingServer,
      isDiscovering: isDiscovering
    )
  }

  func resumeSync() {
    guard client.isPaired, session == .main else { return }
    NowPlayingDiagnostics.record("events.reconnect")
    lastLivenessRefreshAt = Date()
    client.refreshEvents()
  }

  func togglePlay() {
    let nextPlaying = !isPlaying
    isPlaying = nextPlaying
    holdPlaybackUntil = Date().addingTimeInterval(4)
    if let index = zones.firstIndex(where: { $0.id == selectedZoneId }) {
      var next = zones
      next[index].state = nextPlaying ? .playing : .paused
      zones = next
    }
    publishWatchSnapshot()
    #if DEBUG
    if Self.wantsDemoContent { return }
    #endif
    Task {
      try? await client.command([
        "type": "PLAY_PAUSE",
        "data": ["zone_id": selectedZoneId],
      ])
    }
  }

  /// Keep background controls alive until the bridge accepts the command.
  /// A Live Activity's room may differ from the phone's current selection.
  func togglePlayRemotely(zoneID: String?) async throws {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let targetID = zoneID ?? selectedZoneId
    let available = await waitForZones()
    try Task.checkCancellation()
    guard let zone = available.first(where: { $0.id == targetID }) else {
      throw PlayInRoomError.noRoom("the selected room")
    }
    let nextPlaying = zone.state != .playing && zone.state != .loading
    try await sendCommand("PLAY_PAUSE", zoneId: zone.id)
    if let index = zones.firstIndex(where: { $0.id == zone.id }) {
      zones[index].state = nextPlaying ? .playing : .paused
    }
    if selectedZoneId == zone.id {
      isPlaying = nextPlaying
      holdPlaybackUntil = Date().addingTimeInterval(4)
    }
    publishWatchSnapshot()
  }

  func setVolumeRemotely(outputID: String, value: Double) async throws {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let zoneID = selectedZoneId
    let available = await waitForOutputs(in: zoneID)
    try Task.checkCancellation()
    guard let output = available.first(where: { $0.id == outputID }), !output.isFixed else {
      throw PlayInRoomError.volumeFixed("the selected output")
    }
    let clamped = min(output.max, max(output.min, value))
    try await applyVolume(output, value: clamped, zoneId: zoneID)
  }

  func skip() {
    if let next = upNext {
      showNowPlaying(Self.track(from: next), playing: isPlaying)
    } else {
      clearPinnedTrack()
    }
    #if DEBUG
    if Self.wantsDemoContent { return }
    #endif
    Task {
      try? await client.command([
        "type": "NEXT",
        "data": ["zone_id": selectedZoneId],
      ])
    }
  }

  func previous() {
    clearPinnedTrack()
    #if DEBUG
    if Self.wantsDemoContent { return }
    #endif
    Task {
      try? await client.command([
        "type": "PREVIOUS",
        "data": ["zone_id": selectedZoneId],
      ])
    }
  }

  /// Seeks the current track to an absolute position (`progress` is 0...1).
  func seek(toProgress progress: Double) {
    guard var track = currentTrack, let duration = track.durationSeconds, duration > 0 else { return }
    let clamped = min(1, max(0, progress))
    let seconds = duration * clamped
    track.progress = clamped
    track.position = TimeCode.string(from: seconds)
    track.remaining = TimeCode.string(from: max(0, duration - seconds))
    if let index = zones.firstIndex(where: { $0.id == selectedZoneId }) {
      zones[index].track = track
    }
    publishWatchSnapshot()
    Task {
      try? await client.command([
        "type": "SEEK",
        "data": [
          "zone_id": selectedZoneId,
          "seconds": Int(seconds.rounded()),
          "how": "absolute",
        ],
      ])
    }
  }

  func stop() {
    clearPinnedTrack()
    Task {
      try? await client.command([
        "type": "STOP",
        "data": ["zone_id": selectedZoneId],
      ])
    }
  }

  func playFromHere(_ item: QueueItem) {
    showNowPlaying(Self.track(from: item), playing: true)
    Task {
      try? await client.command([
        "type": "PLAY_FROM_HERE",
        "data": ["zone_id": selectedZoneId, "queue_item_id": item.id],
      ])
    }
  }

  func setVolume(_ output: Output, value: Double) {
    if let index = outputs.firstIndex(where: { $0.id == output.id }) {
      outputs[index].volume = value
    }
    publishWatchSnapshot()
    Task {
      try? await client.command([
        "type": "VOLUME",
        "data": [
          "zone_id": selectedZoneId,
          "output_id": output.id,
          "strategy": "ABSOLUTE",
          "value": value,
        ],
      ])
    }
  }

  func toggleMute(_ output: Output) {
    if let index = outputs.firstIndex(where: { $0.id == output.id }) {
      outputs[index].muted.toggle()
    }
    publishWatchSnapshot()
    Task {
      try? await client.command([
        "type": "MUTE",
        "data": [
          "zone_id": selectedZoneId,
          "output_id": output.id,
          "type": "TOGGLE",
        ],
      ])
    }
  }

  func adjustVolume(by delta: Double) {
    guard let output = outputs.first(where: { !$0.isFixed }) else { return }
    let next = PlaybackAdjustment.volume(
      current: output.volume,
      minimum: output.min,
      maximum: output.max,
      delta: delta
    )
    #if os(iOS)
    if abs(next - output.volume) >= 0.5 {
      UISelectionFeedbackGenerator().selectionChanged()
    }
    #endif
    setVolume(output, value: next)
    flashVolumeHUD(for: output, value: next)
  }

  func flashVolumeHUD(for output: Output? = nil, value: Double? = nil) {
    let target = output ?? outputs.first(where: { !$0.isFixed })
    guard let target else { return }
    let level = value ?? target.volume
    volumeHUD = VolumeHUD(
      value: level,
      muted: target.muted,
      minimum: target.min,
      maximum: target.max
    )
    volumeHUDHideTask?.cancel()
    volumeHUDHideTask = Task {
      try? await Task.sleep(nanoseconds: 900_000_000)
      guard !Task.isCancelled else { return }
      volumeHUD = nil
    }
  }

  func transfer(to zoneId: String) {
    Task {
      try? await client.command([
        "type": "TRANSFER_ZONE",
        "data": ["zone_id": selectedZoneId, "to_zone_id": zoneId],
      ])
      selectZone(zoneId)
    }
  }

  func openZonePanel(tab: ZonePanelTab = .switchZone) {
    prepareGrouping()
    zonePanelTab = tab
    // Volume and the zone panel are sibling sheets on the same
    // presenter. Dismiss the slider first or the large modal never
    // appears; yield so SwiftUI can tear the form sheet down.
    if showVolume {
      showVolume = false
      Task { @MainActor in
        await Task.yield()
        showZonePanel = true
      }
    } else {
      showZonePanel = true
    }
  }

  func prepareGrouping() {
    pendingGroupIds = Set(outputs.map(\.id))
    groupedOutputIds = pendingGroupIds
  }

  var groupableHouseOutputs: [OutputDescription] {
    guard let first = outputs.first else { return [] }
    let inZone = Set(outputs.map(\.id))
    return houseOutputs
      .filter { first.canGroupWith.contains($0.outputId) && !inZone.contains($0.outputId) }
      .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
  }

  func saveGrouping() {
    guard let main = outputs.first else {
      showZonePanel = false
      return
    }
    let plan = ZoneSelection.groupingPlan(
      main: main.id, current: outputs.map(\.id), pending: pendingGroupIds
    )
    Task {
      if !plan.ungroup.isEmpty {
        let ungroup = plan.ungroup.compactMap(outputDescription(for:))
        try? await client.command([
          "type": "GROUP",
          "data": ["outputs": ungroup, "mode": "ungroup"],
        ])
      }
      if plan.group.count > 1 {
        let group = plan.group.compactMap(outputDescription(for:))
        if group.count > 1 {
          try? await client.command([
            "type": "GROUP",
            "data": ["outputs": group, "mode": "group"],
          ])
        }
      }
      showZonePanel = false
    }
  }

  #if os(iOS)
  func openRecentSearch(_ entry: RecentMusicSearch) {
    guard !aiPlaying, !aiLoading else { return }
    let scope = siriMusicBridgeScope
    catalogue.configure(bridge: scope)
    guard catalogue.recent.contains(where: { $0.id == entry.id }) else { return }
    cancelAISearch()
    aiQuery = entry.query
    discoveryMode = entry.mode
    aiError = nil
    // Keep the list visible during local I/O. Only a miss needs the search screen.
    aiSearchTask = Task {
      let saved = await catalogue.reopen(entry)
      guard !Task.isCancelled, siriMusicBridgeScope == scope else { return }
      aiSearchTask = nil
      guard let saved else {
        guard catalogue.recent.contains(where: { $0.id == entry.id }) else { return }
        runAISearch(discoveryOnly: entry.discoveryOnly, refresh: true)
        return
      }
      restoredSearch = entry
      switch saved {
      case .catalogue(let result):
        catalogue.result = result
      case .discovery(let response, let context):
        aiSearchContext = context
        discoveryResponse = response
      }
    }
  }
  #endif

  func runAISearch(discoveryOnly: Bool = false, refresh: Bool = false) {
    let query = aiQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, !aiLoading, !aiPlaying else { return }
    aiSearchTask?.cancel()
    let searchContext = CapsuleSearchContext(query: query)
    aiSearchContext = nil
    aiLoading = true
    aiError = nil
    aiResults = []
    discoveryResponse = nil
    #if os(iOS)
    let refreshing = refresh || restoredSearch != nil
    restoredSearch = nil
    catalogue.configure(bridge: siriMusicBridgeScope)
    catalogue.result = nil
    #else
    let refreshing = false
    #endif
    let mode = discoveryMode
    let scope = siriMusicBridgeScope
    aiSearchID += 1
    let id = aiSearchID
    aiSearchTask = Task {
      // A cancelled search must not end the loading state of the search that replaced it.
      defer {
        if aiSearchID == id {
          aiLoading = false
          aiSearchTask = nil
          #if os(iOS)
          catalogue.checking = false
          #endif
        }
      }
      do {
        // Opening history is read-only, even if a room now matches the query.
        if !refreshing, try await playSearchCommand(query) { return }
        #if os(tvOS)
        let items = try await AIMusicSearch.search(query, using: client.aiSearch)
        guard aiSearchID == id, isCurrentAIQuery(query) else { return }
        aiSearchContext = searchContext
        aiResults = items
        #else
        guard aiSearchID == id, siriMusicBridgeScope == scope else { return }
        if !discoveryOnly, let search = CatalogueSearch(query, mode: mode) {
          let key = mode.rawValue + "|" + CatalogueSearch.key(query)
          catalogue.checking = true
          let match: CatalogueResult?
          if !refreshing, let cached = catalogue.cached(key) {
            match = cached
          } else {
            match = await withBrowseSession {
              await search.lookup { key, input in
                #if DEBUG
                if Self.wantsDemoContent {
                  return self.demoBrowsePage(hierarchy: "search", itemKey: key, input: input)
                }
                #endif
                return await self.performLoadLibrary(hierarchy: "search", itemKey: key, input: input, readOnly: true)
              }
            }
          }
          guard aiSearchID == id, !Task.isCancelled, siriMusicBridgeScope == scope else { return }
          catalogue.checking = false
          if let match {
            catalogue.remember(query, mode: mode, results: .catalogue(match))
            catalogue.show(match, key: key)
            return
          }
        }
        let response = try await client.discoverMusic(query: query, mode: mode)
        guard aiSearchID == id, isCurrentAIQuery(query), discoveryMode == mode, siriMusicBridgeScope == scope
        else { return }
        aiSearchContext = searchContext
        catalogue.remember(query, mode: mode, discoveryOnly: discoveryOnly, results: .discovery(response, searchContext))
        discoveryResponse = response
        #endif
      } catch RoonAPIError.missingOpenAI {
        guard aiSearchID == id, isCurrentAIQuery(query) else { return }
        aiError = "OpenAI API key is missing. Add yours in the web Settings."
      } catch {
        guard aiSearchID == id, isCurrentAIQuery(query) else { return }
        aiError = error.localizedDescription
      }
    }
  }

  /// Stops waiting for a search and discards its result. The query is kept for editing.
  func cancelAISearch() {
    guard aiLoading || aiSearchTask != nil else { return }
    aiSearchID += 1
    #if os(iOS)
    catalogue.checking = false
    #endif
    aiSearchTask?.cancel()
    aiSearchTask = nil
    aiLoading = false
  }

  /// Plays "Play Radio 3 in the Kitchen" directly. A bare description without
  /// a room, such as "Miles Davis", stays a search with reviewable results.
  private func playSearchCommand(_ query: String) async throws -> Bool {
    let command = MusicRequestHeuristics.command(query)
    let rooms = zones.map(\.name)
    guard command != nil || MusicRequestHeuristics.splitRoom(query, roomNames: rooms).room != nil else { return false }
    let request = await MusicRequestInterpreter.interpret(command ?? query, roomNames: rooms, bridge: musicRequestBridge)
    guard isCurrentAIQuery(query), !request.query.isEmpty, command != nil || request.room != nil,
          let zone = zones.first(where: { $0.name == request.room }) ?? zones.first(where: { $0.id == selectedZoneId })
    else { return false }
    SiriMusicTrace.record("search.command", detail: "kind=\(request.kind?.rawValue ?? "any"), query=\(request.query), room=\(zone.name)")
    _ = try await playInRoom(request, roomName: zone.name, zoneId: zone.id)
    selectedTab = .nowPlaying
    return true
  }

  private func isCurrentAIQuery(_ query: String) -> Bool {
    aiQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query
  }

  func playDiscoveryResults(_ results: [MusicDiscoveryResult], workOnly: Bool = false) {
    let playable = results.filter(\.canPlay)
    guard !playable.isEmpty, !aiPlaying, !browsePlayback.isRunning else { return }
    guard let zone = zones.first(where: { $0.id == selectedZoneId }) else {
      aiError = "Choose an available room before playing."
      return
    }
    let scope = siriMusicBridgeScope
    #if os(iOS)
    let restored = restoredSearch != nil
    #else
    let restored = false
    #endif
    let originTab = selectedTab
    let confirmation = DiscoveryPlaybackConfirmation(zoneId: zone.id)
    discoveryPlayback = confirmation
    aiPlaying = true
    aiError = nil
    Task {
      defer {
        discoveryPlayback = nil
        aiPlaying = false
      }
      do {
        let playback = try await MusicDiscoveryPlayback.play(playable, workOnly: workOnly, restored: restored) {
          try await client.playDiscovery(ids: playable.map(\.id), zoneId: zone.id, workOnly: workOnly)
        } resolve: { path in
          guard siriMusicBridgeScope == scope else { throw SiriMusicError.expiredSelection }
          return try await client.importCinemaMusic(path, zoneId: zone.id)
        } playAlbum: { path in
          guard siriMusicBridgeScope == scope else { throw SiriMusicError.expiredSelection }
          try await client.playHistoryMusic(path, zoneId: zone.id, action: "Play Now")
        } playTracks: { tracks in
          guard siriMusicBridgeScope == scope else { throw SiriMusicError.expiredSelection }
          return try await client.playSavedDiscoveryTracks(zoneId: zone.id, tracks: tracks)
        }
        guard siriMusicBridgeScope == scope else { throw SiriMusicError.expiredSelection }
        let album = !workOnly && playable.count == 1 && playable[0].isAlbum ? playable[0] : nil
        let confirmed = try await confirmation.wait(for: playback.tracks, album: album) {
          self.resumeSync()
        }
        guard siriMusicBridgeScope == scope, selectedZoneId == zone.id,
              selectedTab == originTab, session == .main else { return }
        guard confirmed else { throw SiriMusicError.playbackNotConfirmed(zone.name) }
        selectedTab = .nowPlaying
      } catch {
        guard siriMusicBridgeScope == scope else { return }
        aiError = error.localizedDescription
      }
    }
  }

  func createDiscoveryCinema(_ results: [MusicDiscoveryResult]) {
    guard let context = aiSearchContext else { return }
    guard !cinema.preparing else { cinema.openLibrary(); return }
    let tracks = results.filter(\.canPlay).flatMap(\.tracks)
    guard !tracks.isEmpty else { return }
    var request = CapsuleRequest(context: context, tracks: [])
    request.tracks = tracks
    cinema.setup = CapsuleSetup(request: request)
  }

  func playAIResults(_ tracks: [SuggestedTrack]? = nil) {
    let playable = (tracks ?? aiResults).filter { $0.error == nil }
    guard !playable.isEmpty else { return }
    replaceQueue(with: playable)
    selectedTab = .nowPlaying
    Task {
      let unfound = await playAIResultsViaBridge(playable)
      aiError = AISearchPlayback.applyUnfound(unfound, to: &aiResults)
      if AISearchPlayback.allFailed(playable: playable, unfound: unfound) {
        abandonFailedAIPlayback()
      } else {
        holdQueueUntil = Date().addingTimeInterval(8)
      }
    }
  }

  private func playAIResultsViaBridge(_ playable: [SuggestedTrack]) async -> [SuggestedTrackPayload] {
    let payload = playable.map {
      ["artist": $0.artist, "album": $0.album, "track": $0.title]
    }
    let zoneId = selectedZoneId
    // The bridge owns matching and queueing. Keep local browsing from changing
    // its Roon session while the shared resolver is choosing playback keys.
    return await withBrowseSession {
      do {
        return try await self.client.playTracks(zoneId: zoneId, tracks: payload)
      } catch {
        return playable.map {
          SuggestedTrackPayload(
            artist: $0.artist,
            album: $0.album,
            track: $0.title,
            error: error.localizedDescription
          )
        }
      }
    }
  }

  func transcribeAI(audio: Data) {
    Task {
      do {
        aiQuery = try await client.transcribe(audio: audio)
        runAISearch()
      } catch RoonAPIError.missingOpenAI {
        aiError = "OpenAI API key is missing. Add yours in the web Settings."
      } catch {
        aiError = error.localizedDescription
      }
    }
  }

  func recognizeAlbum(image: Data?, mimeType: String?) {
    guard !recognizeLoading else { return }
    recognizeLoading = true
    aiError = nil
    Task {
      defer { recognizeLoading = false }
      do {
        let result = try await client.recognizeAlbum(
          zoneId: selectedZoneId,
          image: image,
          mimeType: mimeType,
          textHint: cameraHint
        )
        hasPhoto = image != nil
        recognizedAlbums = result.libraryResults.map {
          BrowseNode(
            id: $0.itemKey,
            title: RoonDisplayText.format($0.title),
            subtitle: RoonDisplayText.format($0.subtitle ?? ""),
            symbol: "opticaldisc",
            actions: ["Play Now"],
            isPrompt: false,
            children: [],
            itemKey: $0.itemKey,
            imageKey: $0.imageKey,
            hierarchy: "albums",
            hint: nil
          )
        }
      } catch RoonAPIError.missingOpenAI {
        aiError = "OpenAI API key is missing. Add yours in the web Settings."
      } catch let error as URLError where error.code == .timedOut {
        aiError = "Recognising the cover took too long. Try again, or add a description to narrow it down."
      } catch {
        aiError = error.localizedDescription
      }
    }
  }

  func playRecognized(_ album: BrowseNode) {
    guard let key = album.itemKey else { return }
    performBrowsePlayback(itemKey: key, actionTitle: "Play Now") { zoneId in
      try await self.client.playItem(zoneId: zoneId, itemKey: key, actionTitle: "Play Now")
    }
  }

  func loadTrackStory() {
    guard let track = currentTrack else { return }
    #if DEBUG
    // Demo fixtures already carry a story; fetching would replace it with a
    // pairing error and hide the layout under an empty state.
    if Self.wantsDemoContent, !storyBody.isEmpty { return }
    #endif
    storyLoading = true
    storyError = nil
    Task {
      do {
        let story = try await client.trackStory(artist: track.artist, track: track.title)
        storyTitle = story.title
        storyBody = story.content
      } catch RoonAPIError.missingOpenAI {
        storyError = "OpenAI API key is missing. Add yours in the web Settings."
      } catch {
        storyError = error.localizedDescription
      }
      storyLoading = false
    }
  }

  /// `childTitled` opens that row of the hierarchy's root rather than the root
  /// itself. Both loads share one browse session: an item key is only valid
  /// against the position it was read from, and loading the root pops the
  /// session back to the top.
  func loadLibrary(
    hierarchy: String,
    itemKey: String? = nil,
    input: String? = nil,
    childTitled: String? = nil
  ) async -> BrowsePage {
    #if DEBUG
    if Self.wantsDemoContent {
      return LibraryIndex.alphabetizedPlaylists(
        demoBrowsePage(
          hierarchy: hierarchy,
          itemKey: itemKey,
          input: input,
          childTitled: childTitled
        ),
        hierarchy: hierarchy,
        itemKey: itemKey
      )
    }
    #endif
    return await withBrowseSession {
      let page = await self.performLoadLibrary(
        hierarchy: hierarchy,
        itemKey: itemKey,
        input: input
      )
      // Follow the single version in this session so its key stays valid.
      if hierarchy == "search", input == nil, childTitled == nil, let itemKey,
         let album = self.cinemaBrowsePaths["search|\(itemKey)"],
         let key = page.singleAlbumKey(for: album), key != itemKey {
        return await self.performLoadLibrary(hierarchy: hierarchy, itemKey: key, input: nil)
      }
      guard let childTitled, let key = page.itemKey(forChildTitled: childTitled) else {
        return LibraryIndex.alphabetizedPlaylists(page, hierarchy: hierarchy, itemKey: itemKey)
      }
      let child = await self.performLoadLibrary(hierarchy: hierarchy, itemKey: key, input: nil)
      return LibraryIndex.alphabetizedPlaylists(child, hierarchy: hierarchy, itemKey: key)
    }
  }

  func openArtistDiscography(_ artist: String) {
    guard let destination = ArtistDiscography(artist) else { return }
    libraryLaunchHierarchy = nil
    libraryLaunchArtist = destination
    selectedTab = .library
  }

  func loadArtistDiscography(_ artist: ArtistDiscography) async -> BrowsePage {
    // Keep search, artist resolution, and album loading together so another
    // browse request cannot invalidate their session keys between steps.
    await withBrowseSession {
      await artist.load { itemKey, input in
        #if DEBUG
        if Self.wantsDemoContent {
          return self.demoBrowsePage(hierarchy: "search", itemKey: itemKey, input: input)
        }
        #endif
        return await self.performLoadLibrary(hierarchy: "search", itemKey: itemKey, input: input)
      }
    }
  }

  private var musicRequestBridge: MusicRequestInterpreter.Bridge {
    let client = client
    return { text, rooms in try await client.interpretMusicRequest(text, rooms: rooms) }
  }

  func playInRoom(query: String, roomName: String, zoneId: String?) async throws -> String {
    let classified = MusicRequestHeuristics.classify(query)
    let request = MusicPlayRequest(query: classified.query, room: roomName, kind: classified.kind)
    return try await playInRoom(request, roomName: roomName, zoneId: zoneId)
  }

  private func playInRoom(_ request: MusicPlayRequest, roomName: String, zoneId: String?) async throws -> String {
    SiriMusicTrace.record("legacy.play", detail: "kind=\(request.kind?.rawValue ?? "any"), query=\(request.query)")
    let zone = try await zoneForSiri(named: roomName, zoneId: zoneId)
    selectZone(zone.id)
    let result: Result<String, Error> = await withBrowseSession {
      do {
        return .success(try await self.performPlayQuery(request, zoneId: zone.id))
      } catch {
        return .failure(error)
      }
    }
    do {
      return "Playing \(try result.get()) in \(zone.name)."
    } catch PlayInRoomError.notFound {
      // Named stations, albums, playlists, artists and genres use the fast
      // library path. Descriptive requests use the Search tab's AI search.
      let selection = try await makeSiriMusicSelection(query: request.query, zone: zone)
      return try await playSiriMusicSelection(selection)
    }
  }

  func playSiriRequest(_ phrase: String) async throws -> String {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let rooms = await waitForZones()
    let request = await MusicRequestInterpreter.interpret(phrase, roomNames: rooms.map(\.name), bridge: musicRequestBridge)
    SiriMusicTrace.record("request.interpreted",
      detail: "kind=\(request.kind?.rawValue ?? "any"), query=\(request.query), room=\(request.room ?? "")")
    guard !request.query.isEmpty else { throw SiriMusicError.emptyQuery }
    guard let room = request.room, !room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw SiriMusicError.roomRequired
    }
    return try await playInRoom(request, roomName: room, zoneId: nil)
  }

  func showAISearchFromSiri(_ query: String) throws {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { throw SiriMusicError.emptyQuery }
    guard !aiLoading else { throw SiriMusicError.busy }
    aiQuery = query
    searchSegment = .ai
    selectedTab = .search
    runAISearch()
  }

  var siriMusicBridgeScope: String { "\(client.host.lowercased()):\(client.port)" }

  func searchMusicForSiri(_ phrase: String) async throws -> SiriMusicSelection {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let rooms = await waitForZones()
    let request = SiriMusicRequest.parse(phrase, roomNames: rooms.map(\.name))
    // Audio search can arrive without a room, even when Siri extracted one
    // separately. Defer that choice to the play intent; never assume a zone.
    let zone = rooms.first { $0.name == request.roomName }
    if request.isFollowUp {
      guard var selection = SiriMusicSelections.shared.recentMusicSelection(
        bridgeScope: siriMusicBridgeScope, roomNames: rooms.map(\.name)) else {
        throw SiriMusicError.missingMusicContext
      }
      selection.id = UUID().uuidString
      // An unspecified room must still prompt, even if a previous result had one.
      selection.zoneId = zone?.id ?? ""
      selection.roomName = zone?.name ?? ""
      selection.roomWasExplicit = zone != nil
      try SiriMusicSelections.shared.save(selection)
      SiriMusicTrace.record("search.followup", detail: "query=\(selection.context.query), room=\(selection.roomName)")
      return selection
    }
    let interpreted = await MusicRequestInterpreter.interpret(phrase, roomNames: rooms.map(\.name), bridge: musicRequestBridge)
    if let kind = interpreted.kind, kind != .described, !interpreted.query.isEmpty {
      let named = zone ?? rooms.first { $0.name == interpreted.room }
      return try makeSiriLibrarySelection(title: request.query, query: interpreted.query, kind: kind, zone: named)
    }
    return try await makeSiriMusicSelection(query: request.query, zone: zone)
  }

  private func makeSiriLibrarySelection(
    title: String, query: String, kind: MusicPlayRequest.Kind, zone: Zone?
  ) throws -> SiriMusicSelection {
    let scope = siriMusicBridgeScope
    if let selection = SiriMusicSelections.shared.recentSelection(query: title, zoneId: zone?.id ?? "", bridgeScope: scope),
       selection.library == kind, selection.libraryQuery == query, zone == nil || selection.hasRoom {
      SiriMusicTrace.record("search.reused", detail: selection.id)
      return selection
    }
    let selection = SiriMusicSelection(context: CapsuleSearchContext(query: title), tracks: [],
      zoneId: zone?.id ?? "", roomName: zone?.name ?? "", bridgeScope: scope,
      roomWasExplicit: zone != nil, libraryKind: kind.rawValue, libraryQuery: query)
    try SiriMusicSelections.shared.save(selection)
    SiriMusicTrace.record("search.library", detail: "id=\(selection.id), kind=\(kind.rawValue), title=\(title), query=\(query), room=\(selection.roomName)")
    return selection
  }

  func siriRoomChoices(for selection: SiriMusicSelection) async throws -> [SiriMusicSelection] {
    guard selection.bridgeScope == siriMusicBridgeScope else { throw SiriMusicError.expiredSelection }
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let rooms = await waitForZones()
    guard !rooms.isEmpty else { throw PlayInRoomError.noRoom("an available room") }
    return try rooms.map { room in
      var choice = selection.inRoom(room)
      choice.id = "\(selection.id):\(room.id)"
      try SiriMusicSelections.shared.save(choice)
      return choice
    }
  }

  private func makeSiriMusicSelection(query: String, zone: Zone?) async throws -> SiriMusicSelection {
    SiriMusicTrace.record("search.started", detail: query)
    let context = CapsuleSearchContext(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
    let scope = siriMusicBridgeScope
    if let selection = SiriMusicSelections.shared.recentSelection(query: context.query, zoneId: zone?.id ?? "", bridgeScope: scope),
       zone == nil || selection.hasRoom {
      SiriMusicTrace.record("search.reused", detail: selection.id)
      return selection
    }
    let startedAt = Date()
    let tracks: [SuggestedTrack]
    do {
      tracks = try await AIMusicSearch.search(context.query, using: client.aiSearch)
    } catch {
      SiriMusicTrace.record("search.failed",
        detail: "after=\(Int(Date().timeIntervalSince(startedAt)))s, cancelled=\(Task.isCancelled), \(error)")
      throw error
    }
    SiriMusicTrace.record("search.finished", detail: "after=\(Int(Date().timeIntervalSince(startedAt)))s, tracks=\(tracks.count)")
    guard tracks.contains(where: { $0.error == nil }) else { throw SiriMusicError.noResults }
    guard scope == siriMusicBridgeScope else { throw SiriMusicError.expiredSelection }
    let selection = SiriMusicSelection(context: context, tracks: tracks, zoneId: zone?.id ?? "",
      roomName: zone?.name ?? "", bridgeScope: scope, roomWasExplicit: zone != nil)
    try SiriMusicSelections.shared.save(selection)
    SiriMusicTrace.record("search.saved", detail: "id=\(selection.id), tracks=\(tracks.count), room=\(selection.roomName)")
    return selection
  }

  func playSiriMusicSelection(_ selection: SiriMusicSelection, shuffled: Bool = false) async throws -> String {
    SiriMusicTrace.record("selection.play", detail: "id=\(selection.id), room=\(selection.roomName)")
    guard selection.bridgeScope == siriMusicBridgeScope else { throw SiriMusicError.expiredSelection }
    guard selection.hasRoom else { throw SiriMusicError.roomRequired }
    // Never silently send a resolved request to a different room if its zone
    // disappeared between search and playback.
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let rooms = await waitForZones()
    guard let zone = rooms.first(where: { $0.id == selection.zoneId }) else {
      throw PlayInRoomError.noRoom(selection.roomName)
    }
    if let kind = selection.library {
      return try await playSiriLibrarySelection(selection.libraryQuery ?? selection.context.query, kind: kind, zone: zone)
    }
    let tracks = shuffled ? selection.tracks.shuffled() : selection.tracks
    let requestedAt = Date()
    let result: Result<AIMusicSearch.Playback, Error> = await withBrowseSession {
      do {
        guard selection.bridgeScope == self.siriMusicBridgeScope else { throw SiriMusicError.expiredSelection }
        guard self.client.isPaired else { throw PlayInRoomError.unpaired }
        SiriMusicTrace.record("bridge.play.send", detail: "tracks=\(tracks.count), room=\(zone.name), state=\(zone.state)")
        return .success(try await AIMusicSearch.play(tracks, zoneId: zone.id, using: self.client.playTracks))
      } catch {
        return .failure(error)
      }
    }
    let playback = try result.get()
    SiriMusicTrace.record("bridge.play.acknowledged", detail: "room=\(zone.name), state=\(String(describing: zones.first { $0.id == zone.id }?.state))")
    // Update the screen only after the bridge acknowledges playback. A failed
    // Siri request must not leave an optimistic, fictional queue on the phone.
    guard selection.bridgeScope == siriMusicBridgeScope else { throw SiriMusicError.expiredSelection }
    selectZone(zone.id)
    if !aiLoading {
      aiQuery = selection.context.query
      aiSearchContext = selection.context
      aiResults = playback.tracks
      aiError = playback.warning
    }
    selectedTab = .nowPlaying
    resumeSync()
    try await confirmSiriPlayback(zone: zone, tracks: playback.tracks, requestedAt: requestedAt)
    return playback.dialog(room: zone.name)
  }

  private func playSiriLibrarySelection(_ query: String, kind: MusicPlayRequest.Kind, zone: Zone) async throws -> String {
    let request = MusicPlayRequest(query: query, room: zone.name, kind: kind)
    let requestedAt = Date()
    let result: Result<String, Error> = await withBrowseSession {
      do {
        return .success(try await self.performPlayQuery(request, zoneId: zone.id))
      } catch {
        return .failure(error)
      }
    }
    let title: String
    do {
      title = try result.get()
    } catch PlayInRoomError.notFound {
      SiriMusicTrace.record("library.notFound", detail: "kind=\(kind.rawValue), query=\(query)")
      return try await playSiriMusicSelection(try await makeSiriMusicSelection(query: query, zone: zone))
    }
    selectZone(zone.id)
    selectedTab = .nowPlaying
    resumeSync()
    try await confirmSiriPlayback(zone: zone, tracks: [], requestedAt: requestedAt)
    return "Playing \(title) in \(zone.name)."
  }

  private func confirmSiriPlayback(zone: Zone, tracks: [SuggestedTrack], requestedAt: Date) async throws {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
      try Task.checkCancellation()
      let live = zones.first { $0.id == zone.id }
      if SiriPlaybackConfirmation.isPlaying(live, tracks: tracks,
        eventAt: lastZoneEventAt[zone.id], requestedAt: requestedAt) {
        SiriMusicTrace.record("playback.confirmed", detail: "room=\(zone.name), track=\(live?.track?.title ?? "")")
        return
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    SiriMusicTrace.record("playback.unconfirmed", detail: "room=\(zone.name), state=\(String(describing: zones.first { $0.id == zone.id }?.state))")
    throw SiriMusicError.playbackNotConfirmed(zone.name)
  }

  func siriStop(roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    clearPinnedTrack()
    try await sendCommand("STOP", zoneId: zone.id)
    return "Stopped \(zone.name)."
  }

  func siriPlayPause(roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    let wasPlaying = zone.state == .playing
    try await sendCommand("PLAY_PAUSE", zoneId: zone.id)
    return wasPlaying ? "Paused \(zone.name)." : "Playing in \(zone.name)."
  }

  func siriSkip(roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    clearPinnedTrack()
    try await sendCommand("NEXT", zoneId: zone.id)
    return "Skipped in \(zone.name)."
  }

  func siriPrevious(roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    clearPinnedTrack()
    try await sendCommand("PREVIOUS", zoneId: zone.id)
    return "Previous track in \(zone.name)."
  }

  func siriAdjustVolume(steps: Int, roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    let adjustable = await waitForOutputs(in: zone.id).filter { !$0.isFixed }
    if adjustable.isEmpty {
      throw PlayInRoomError.volumeFixed(zone.name)
    }
    var lastValue = 0
    var moved = false
    for output in adjustable {
      if output.muted {
        try await sendMuteToggle(output, zoneId: zone.id)
      }
      let step = max(1, (output.max - output.min) / 10)
      let target = min(output.max, max(output.min, output.volume + Double(steps) * step))
      if abs(target - output.volume) < 0.5 { continue }
      moved = true
      try await applyVolume(output, value: target, zoneId: zone.id)
      lastValue = Int(target.rounded())
    }
    if !moved {
      return steps > 0
        ? "\(zone.name) is already at full volume."
        : "\(zone.name) is already as quiet as it goes."
    }
    return "\(zone.name) is at \(lastValue)."
  }

  func siriSetMute(_ muted: Bool, roomName: String) async throws -> String {
    let zone = try await zoneForSiri(named: roomName)
    selectZone(zone.id)
    let adjustable = await waitForOutputs(in: zone.id).filter { !$0.isFixed }
    if adjustable.isEmpty {
      throw PlayInRoomError.volumeFixed(zone.name)
    }
    var changed = false
    for output in adjustable where output.muted != muted {
      changed = true
      try await sendMuteToggle(output, zoneId: zone.id)
    }
    if muted {
      return changed ? "Muted \(zone.name)." : "\(zone.name) is already muted."
    }
    return changed ? "Unmuted \(zone.name)." : "\(zone.name) is not muted."
  }

  func loadActions(hierarchy: String, itemKey: String) async -> [String] {
    if hierarchy == "playlists" {
      return ["Play From Here", "Play Now", "Queue", "Play Next"]
    }
    return ["Play Now", "Queue", "Play Next"]
  }

  /// Loads the real Roon action rows for an item (handles nested action_list).
  func loadItemActions(hierarchy: String, itemKey: String) async -> [BrowseNode] {
    #if DEBUG
    if Self.wantsDemoContent {
      return demoBrowsePage(hierarchy: hierarchy, itemKey: itemKey, input: nil).items
        .filter { $0.hint == "action" }
    }
    #endif
    return await withBrowseSession {
      await self.collectActions(hierarchy: hierarchy, itemKey: itemKey, depth: 0)
    }
  }

  private func collectActions(
    hierarchy: String,
    itemKey: String,
    depth: Int,
    zoneId: String? = nil
  ) async -> [BrowseNode] {
    guard depth < 3 else { return [] }
    let page = await performLoadLibrary(
      hierarchy: hierarchy,
      itemKey: itemKey,
      input: nil,
      zoneId: zoneId
    )
    let actions = page.items.filter { $0.hint == "action" && $0.itemKey != nil }
    if !actions.isEmpty { return actions }
    if let nested = page.items.first(where: { $0.hint == "action_list" }),
       let nestedKey = nested.itemKey
    {
      return await collectActions(hierarchy: hierarchy, itemKey: nestedKey, depth: depth + 1, zoneId: zoneId)
    }
    return []
  }

  func runBrowseAction(
    hierarchy: String,
    itemKey: String,
    title: String,
    hint: String? = nil
  ) {
    performBrowsePlayback(itemKey: itemKey, actionTitle: title) { zoneId in
      try await self.executeLibraryAction(
        hierarchy: hierarchy,
        itemKey: itemKey,
        actionTitle: title,
        hint: hint,
        zoneId: zoneId
      )
    }
  }

  /// Plays a library item, preferring playlist "Play From Here" when present.
  func playLibraryItem(hierarchy: String, itemKey: String, hint: String? = nil) {
    performBrowsePlayback(itemKey: itemKey, actionTitle: "Play") { zoneId in
      try await self.performPlayLibraryItem(hierarchy: hierarchy, itemKey: itemKey, hint: hint, zoneId: zoneId)
    }
  }

  func playLibraryTracks(_ tracks: [BrowseNode], hierarchy: String) {
    guard let first = tracks.first, let key = first.itemKey else { return }
    performBrowsePlayback(itemKey: key, actionTitle: "Play From Here", demoTracks: tracks) { zoneId in
      try await BrowseTrackPlayback.play(tracks) { track in
        guard let itemKey = track.itemKey else { return [] }
        return await self.collectActions(hierarchy: hierarchy, itemKey: itemKey, depth: 0, zoneId: zoneId)
      } execute: { action in
        guard let itemKey = action.itemKey else { return }
        _ = try await self.client.browse([
          "hierarchy": hierarchy,
          "item_key": itemKey,
          "zone_or_output_id": zoneId,
        ])
      }
    }
  }

  func playHistory(path: CinemaMusicPath, action: String) {
    performBrowsePlayback(itemKey: "demo-track-so-what", actionTitle: action) { zoneId in
      try await self.client.playHistoryMusic(path, zoneId: zoneId, action: action)
    }
  }

  #if os(iOS)
  func loadSearchAlbum(_ path: CinemaMusicPath) async throws -> CatalogueResult.LoadedAlbum {
    if let saved = catalogue.result?.cachedAlbum(for: path) { return saved }
    let resultID = catalogue.result?.id
    #if DEBUG
    if Self.wantsDemoContent {
      let titles = ["So What", "Freddie Freeloader", "Blue in Green", "All Blues", "Flamenco Sketches"]
      let tracks = titles.enumerated().map { index, title in
        var track = path
        track.steps.append(CinemaMusicStep(title: title, index: index))
        return CapsuleTrack(artist: "Miles Davis", track: title, album: "Kind of Blue", roonPath: track)
      }
      return .init(path: path, tracks: tracks)
    }
    #endif
    let album = try await CatalogueResult.LoadedAlbum.load(path) {
      try await client.importCinemaMusic($0, zoneId: nil)
    } browse: {
      try await client.browseCinemaMusic($0, zoneId: selectedZoneId)
    }
    if let resultID, !Task.isCancelled {
      catalogue.rememberAlbum(album, resultID: resultID)
    }
    return album
  }

  func performSearchTrackAction(
    _ action: SearchTrackAction, tracks: [CapsuleTrack], index: Int, album: CinemaMusicPath?
  ) {
    let requests = action.requests(tracks: tracks, index: index, album: album)
    guard !requests.isEmpty else {
      browsePlayback.error = "This track is unavailable. Please reopen the album."
      return
    }
    performBrowsePlayback(itemKey: "demo-track-\(index)", actionTitle: action.rawValue) { zone in
      let playback = SearchTrackPlayback(zoneId: zone, selected: tracks[index],
        previous: self.zones.first { $0.id == zone })
      self.searchPlayback = playback
      defer { self.searchPlayback = nil }
      try await playback.run(requests) { request in
        try await self.client.playHistoryMusic(request.path, zoneId: zone, action: request.action.rawValue)
      }
    }
  }

  /// Use the Core's artist action, resolving every key inside this one session.
  func shuffleArtist(_ name: String) {
    guard let search = CatalogueSearch(name, mode: .albums) else { return }
    performBrowsePlayback(itemKey: "artist", actionTitle: "Shuffle") { zone in
      let root = await self.performLoadLibrary(hierarchy: "search", itemKey: nil, input: search.term, zoneId: zone)
      guard let artist = search.artistHit(in: root)?.itemKey else {
        throw RoonAPIError.browseAction("The artist is no longer available in Roon.")
      }
      let page = await self.performLoadLibrary(hierarchy: "search", itemKey: artist, input: nil, zoneId: zone)
      guard let control = page.items.first(where: { $0.title == "Play Artist" && $0.hint == "action_list" })?.itemKey,
            let shuffle = await self.collectActions(hierarchy: "search", itemKey: control, depth: 0, zoneId: zone)
              .first(where: { $0.title == "Shuffle" })?.itemKey else {
        throw RoonAPIError.browseAction("Roon doesn't offer Shuffle for this artist.")
      }
      _ = try await self.client.browse(["hierarchy": "search", "item_key": shuffle, "zone_or_output_id": zone])
    }
  }

  func queueDiscovery(_ results: [MusicDiscoveryResult]) {
    let paths = results.filter(\.canPlay).compactMap { $0.tracks.first?.roonPath }
    guard !paths.isEmpty else { return }
    performBrowsePlayback(itemKey: "discovery", actionTitle: "Queue") { zone in
      for (index, path) in paths.enumerated() {
        do { try await self.client.playHistoryMusic(path, zoneId: zone, action: "Queue") }
        catch {
          throw RoonAPIError.browseAction("Queued \(index) of \(paths.count) tracks before an error. \(error.localizedDescription)")
        }
      }
    }
  }
  #endif

  private func performBrowsePlayback(
    itemKey: String,
    actionTitle: String,
    demoTracks: [BrowseNode]? = nil,
    operation: @escaping (String) async throws -> Void
  ) {
    // Pin the destination before waiting for the shared browse session. Changing
    // rooms during a slow request must not send the music to the new room.
    let zone = selectedZone
    let originTab = selectedTab
    Task {
      await browsePlayback.run(actionTitle: actionTitle, room: zone.name) {
        guard !zone.id.isEmpty else { throw PlayInRoomError.noRoom("the selected room") }
        #if DEBUG
        if Self.wantsDemoContent {
          try await self.performDemoBrowseAction(itemKey: itemKey, actionTitle: actionTitle, zoneId: zone.id)
          if let demoTracks {
            self.queue = demoTracks.map {
              QueueItem(id: $0.id, title: $0.title, artist: $0.subtitle ?? "", album: "Kind of Blue", imageKey: $0.imageKey)
            }
          }
          return
        }
        #endif
        let result: Result<Void, Error> = await self.withBrowseSession {
          do {
            try await operation(zone.id)
            return .success(())
          } catch {
            return .failure(error)
          }
        }
        try result.get()
      } showNowPlaying: {
        guard self.selectedZoneId == zone.id, self.selectedTab == originTab,
              case .main = self.session else { return }
        self.selectedTab = .nowPlaying
      }
    }
  }

  private func performPlayLibraryItem(
    hierarchy: String,
    itemKey: String,
    hint: String?,
    zoneId: String
  ) async throws {
    if hint == "action" {
      try await executeLibraryAction(
        hierarchy: hierarchy, itemKey: itemKey, actionTitle: "Play", hint: hint, zoneId: zoneId
      )
      return
    }

    let actions = await collectActions(hierarchy: hierarchy, itemKey: itemKey, depth: 0, zoneId: zoneId)
    let preferredNames = hierarchy == "playlists"
      ? ["Play From Here", "Play Playlist", "Play Now", "Play"]
      : ["Play Now", "Play Album", "Play From Here", "Play Playlist", "Play"]
    let preferred = preferredNames.lazy.compactMap { name in
      actions.first { $0.title.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }.first ?? actions.first { Self.isPlayAction($0.title) }
    if let key = preferred?.itemKey {
      _ = try await client.browse([
        "hierarchy": hierarchy,
        "item_key": key,
        "zone_or_output_id": zoneId,
      ])
      return
    }

    // Only try another name when that action is absent. A rejected command
    // should surface its error, rather than accidentally issuing another play.
    for title in preferredNames {
      do {
        try await executeLibraryAction(
          hierarchy: hierarchy, itemKey: itemKey, actionTitle: title, hint: hint, zoneId: zoneId
        )
        return
      } catch PlayInRoomError.notFound {
        continue
      }
    }
    throw PlayInRoomError.notFound("a play action for this item")
  }

  private func executeLibraryAction(
    hierarchy: String,
    itemKey: String,
    actionTitle: String,
    hint: String?,
    zoneId: String
  ) async throws {
    // Roon action rows are executed by browsing their item_key — not via play-item.
    if hint == "action" {
      _ = try await client.browse([
        "hierarchy": hierarchy,
        "item_key": itemKey,
        "zone_or_output_id": zoneId,
      ])
      return
    }

    if hint == "action_list" {
      try await browseNamedAction(
        hierarchy: hierarchy,
        itemKey: itemKey,
        actionTitle: actionTitle,
        zoneId: zoneId
      )
      return
    }

    // Container / track: open it in the same hierarchy and run the named action.
    do {
      try await browseNamedAction(
        hierarchy: hierarchy,
        itemKey: itemKey,
        actionTitle: actionTitle,
        zoneId: zoneId
      )
    } catch PlayInRoomError.notFound {
      // Bridge play-item always uses hierarchy "browse"; fine for albums/search, not playlists.
      if hierarchy == "browse" || hierarchy == "albums" || hierarchy == "artists" {
        try await client.playItem(
          zoneId: zoneId,
          itemKey: itemKey,
          actionTitle: actionTitle
        )
      } else {
        throw PlayInRoomError.notFound(actionTitle)
      }
    }
  }

  private func browseNamedAction(
    hierarchy: String,
    itemKey: String,
    actionTitle: String,
    zoneId: String
  ) async throws {
    let page = await performLoadLibrary(
      hierarchy: hierarchy,
      itemKey: itemKey,
      input: nil,
      zoneId: zoneId
    )
    if let key = actionKey(named: actionTitle, in: page.items) {
      _ = try await client.browse([
        "hierarchy": hierarchy,
        "item_key": key,
        "zone_or_output_id": zoneId,
      ])
      return
    }

    let lists = page.items.filter { $0.hint == "action_list" }
    for list in lists {
      guard let listKey = list.itemKey else { continue }
      let actions = await performLoadLibrary(
        hierarchy: hierarchy,
        itemKey: listKey,
        input: nil,
        zoneId: zoneId
      )
      if let key = actionKey(named: actionTitle, in: actions.items) {
        _ = try await client.browse([
          "hierarchy": hierarchy,
          "item_key": key,
          "zone_or_output_id": zoneId,
        ])
        return
      }
    }

    // Playlist/album contents: first row is often a track — open it and look there.
    if let first = page.items.first(where: { $0.hint != "action" && $0.itemKey != nil }),
       let firstKey = first.itemKey,
       firstKey != itemKey
    {
      let nested = await performLoadLibrary(
        hierarchy: hierarchy,
        itemKey: firstKey,
        input: nil,
        zoneId: zoneId
      )
      let nestedTitle =
        Self.isPlayAction(actionTitle) && actionTitle.lowercased().hasPrefix("play") && hierarchy == "playlists"
        ? "Play From Here"
        : actionTitle
      if let key = actionKey(named: nestedTitle, in: nested.items)
        ?? actionKey(named: actionTitle, in: nested.items)
      {
        _ = try await client.browse([
          "hierarchy": hierarchy,
          "item_key": key,
          "zone_or_output_id": zoneId,
        ])
        return
      }
      for list in nested.items where list.hint == "action_list" {
        guard let listKey = list.itemKey else { continue }
        let actions = await performLoadLibrary(
          hierarchy: hierarchy,
          itemKey: listKey,
          input: nil,
          zoneId: zoneId
        )
        if let key = actionKey(named: nestedTitle, in: actions.items)
          ?? actionKey(named: actionTitle, in: actions.items)
        {
          _ = try await client.browse([
            "hierarchy": hierarchy,
            "item_key": key,
            "zone_or_output_id": zoneId,
          ])
          return
        }
      }
    }

    throw PlayInRoomError.notFound(actionTitle)
  }

  private func actionKey(named title: String, in items: [BrowseNode]) -> String? {
    let match = items.first {
      $0.hint == "action"
        && $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
    return match?.itemKey
  }

  private func withBrowseSession<T>(_ work: @escaping () async -> T) async -> T {
    pauseCovers()
    defer { resumeCovers() }
    let previous = browseChain
    let task = Task<T, Never> {
      await previous.value
      return await work()
    }
    browseChain = Task { _ = await task.value }
    return await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  private func performLoadLibrary(
    hierarchy: String,
    itemKey: String?,
    input: String?,
    zoneId: String? = nil,
    readOnly: Bool = false
  ) async -> BrowsePage {
    var musicPath: CinemaMusicPath? = itemKey.flatMap { cinemaBrowsePaths["\(hierarchy)|\($0)"] }
    if itemKey == nil, ["browse", "albums", "playlists", "search"].contains(hierarchy) {
      cinemaBrowsePaths = cinemaBrowsePaths.filter { !$0.key.hasPrefix("\(hierarchy)|") }
      musicPath = CinemaMusicPath(hierarchy: hierarchy, query: input)
    } else if let input, let last = musicPath?.steps.indices.last {
      musicPath?.steps[last].input = input
    }
    var options: [String: Any] = ["hierarchy": hierarchy]
    // Catalogue browsing must also work while Roon is resyncing rooms.
    if !readOnly { options["zone_or_output_id"] = zoneId ?? selectedZoneId }
    if let itemKey {
      options["item_key"] = itemKey
    } else {
      options["pop_all"] = true
      options["set_display_offset"] = true
    }
    if let input {
      options["input"] = input
    }
    do {
      let browse = try await client.browse(options)
      if browse.action == "message" {
        return BrowsePage(title: browse.message ?? "", items: [])
      }
      guard let list = browse.list else {
        return BrowsePage(title: browse.message ?? "Couldn't load", items: [])
      }
      let loadOptions: [String: Any] = [
        "hierarchy": hierarchy,
        "level": list.level,
        "count": min(max(list.count, 1), 500),
      ]
      let loaded = try await client.load(loadOptions)
      let isCollection = loaded.items.contains { ["Play Album", "Play Playlist", "Play Work", "Play Disc"].contains($0.title) }
        || (["playlists", "albums"].contains(hierarchy) && itemKey != nil && list.hint != "action_list"
          && loaded.items.contains { $0.hint == "action_list" })
      let items: [BrowseItem]
      if isCollection {
        items = try await BrowseTrackPlayback.loadCollection(first: loaded) { offset, count in
          try await self.client.load([
            "hierarchy": hierarchy, "level": list.level, "offset": offset, "count": count,
          ])
        }
      } else {
        items = loaded.items
      }
      let nodes = items.enumerated().map { index, item in
        var node = Self.node(from: item, hierarchy: hierarchy)
        node.musicPath = musicPath?.appending(item, index: loaded.offset + index)
        if let key = item.itemKey, let path = node.musicPath { cinemaBrowsePaths["\(hierarchy)|\(key)"] = path }
        return node
      }
      return BrowsePage(
        title: loaded.list.title,
        items: nodes,
        musicSource: isCollection ? musicPath : nil,
        imageKey: loaded.list.imageKey ?? list.imageKey
      )
    } catch {
      return BrowsePage(title: "Couldn't load", items: [], errorMessage: error.localizedDescription)
    }
  }

  private func zoneForSiri(named roomName: String, zoneId: String? = nil) async throws -> Zone {
    guard client.isPaired else { throw PlayInRoomError.unpaired }
    let zones = await waitForZones()
    if let zoneId, let match = zones.first(where: { $0.id == zoneId }) {
      return match
    }
    if let match = bestZone(named: roomName, in: zones) {
      return match
    }
    if roomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       let current = zones.first(where: { $0.id == selectedZoneId }) ?? zones.first
    {
      return current
    }
    throw PlayInRoomError.noRoom(roomName.isEmpty ? "that room" : roomName)
  }

  private func waitForZones() async -> [Zone] {
    if !zones.isEmpty { return zones }
    if client.isPaired {
      client.refreshEvents()
    }
    let deadline = Date().addingTimeInterval(8)
    while !Task.isCancelled && Date() < deadline {
      if !zones.isEmpty { return zones }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return zones
  }

  private func waitForOutputs(in zoneId: String) async -> [Output] {
    let deadline = Date().addingTimeInterval(4)
    while Date() < deadline {
      let found = outputs.filter { $0.zoneId == zoneId }
      if !found.isEmpty { return found }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return outputs.filter { $0.zoneId == zoneId }
  }

  private func sendCommand(_ type: String, zoneId: String, extra: [String: Any] = [:]) async throws {
    var data: [String: Any] = ["zone_id": zoneId]
    extra.forEach { data[$0.key] = $0.value }
    try await client.command(["type": type, "data": data])
  }

  private func applyVolume(_ output: Output, value: Double, zoneId: String) async throws {
    if let index = outputs.firstIndex(where: { $0.id == output.id }) {
      outputs[index].volume = value
    }
    publishWatchSnapshot()
    try await sendCommand(
      "VOLUME",
      zoneId: zoneId,
      extra: [
        "output_id": output.id,
        "strategy": "ABSOLUTE",
        "value": value,
      ]
    )
  }

  private func sendMuteToggle(_ output: Output, zoneId: String) async throws {
    if let index = outputs.firstIndex(where: { $0.id == output.id }) {
      outputs[index].muted.toggle()
    }
    publishWatchSnapshot()
    try await sendCommand(
      "MUTE",
      zoneId: zoneId,
      extra: [
        "output_id": output.id,
        "type": "TOGGLE",
      ]
    )
  }

  private func bestZone(named spoken: String, in zones: [Zone]) -> Zone? {
    let ranked = zones.map { (zone: $0, score: RoonVoiceMatch.score($0.name, query: spoken)) }
    return ranked.max(by: { $0.score < $1.score }).flatMap { $0.score >= 50 ? $0.zone : nil }
  }

  private func performPlayQuery(_ request: MusicPlayRequest, zoneId: String) async throws -> String {
    for kind in request.lookups {
      if let title = try await playLibraryMatch(kind, query: request.query, zoneId: zoneId) {
        SiriMusicTrace.record("library.play", detail: "kind=\(kind.rawValue), title=\(title)")
        return title
      }
    }
    throw PlayInRoomError.notFound(request.query)
  }

  private func playLibraryMatch(_ kind: MusicPlayRequest.Kind, query: String, zoneId: String) async throws -> String? {
    switch kind {
    case .radio:
      let station = RoonVoiceMatch.digits(query)
      if let radio = await findBest(station, hierarchy: "internet_radio", zoneId: zoneId) {
        try await playMatched(radio, hierarchy: "internet_radio", zoneId: zoneId)
        return radio.title
      }
      if let live = await findLiveRadio(station, zoneId: zoneId) {
        try await playMatched(live, hierarchy: "browse", zoneId: zoneId)
        return live.title
      }
    case .album:
      // "Rumours by Fleetwood Mac" names the artist too; prefer that album over covers.
      func score(_ album: LibraryAlbumItem) -> Int {
        max(RoonVoiceMatch.score(album.title, query: query),
          RoonVoiceMatch.score("\(album.title) \(album.subtitle ?? "")", query: query))
      }
      if let albums = try? await client.searchAlbums(zoneId: zoneId, query: query),
         let album = albums.max(by: { score($0) < score($1) }),
         score(album) >= 50
      {
        try await client.playItem(zoneId: zoneId, itemKey: album.itemKey, actionTitle: "Play Now")
        return album.title
      }
    case .playlist, .genre:
      let hierarchy = kind == .playlist ? "playlists" : "genres"
      if let match = await findBest(query, hierarchy: hierarchy, zoneId: zoneId) {
        try await playMatched(match, hierarchy: hierarchy, zoneId: zoneId)
        return match.title
      }
    case .artist:
      if let artist = await findSearchResult(query, section: "Artists", zoneId: zoneId) {
        try await playMatched(artist, hierarchy: "search", zoneId: zoneId)
        return artist.title
      }
    case .described:
      break
    }
    return nil
  }

  private func findSearchResult(_ query: String, section: String, zoneId: String) async -> BrowseNode? {
    let results = await performLoadLibrary(hierarchy: "search", itemKey: nil, input: query, zoneId: zoneId)
    guard let row = results.items.first(where: {
      $0.title.compare(section, options: .caseInsensitive) == .orderedSame
    }), let key = row.itemKey else { return nil }
    let page = await performLoadLibrary(hierarchy: "search", itemKey: key, input: nil, zoneId: zoneId)
    return bestNode(query, in: page.items)
  }

  private func findBest(_ query: String, hierarchy: String, zoneId: String) async -> BrowseNode? {
    let root = await performLoadLibrary(hierarchy: hierarchy, itemKey: nil, input: nil, zoneId: zoneId)
    if let prompt = root.items.first(where: \.isPrompt), let key = prompt.itemKey {
      let results = await performLoadLibrary(
        hierarchy: hierarchy,
        itemKey: key,
        input: query,
        zoneId: zoneId
      )
      if let match = bestNode(query, in: results.items) { return match }
    }
    if let match = bestNode(query, in: root.items) { return match }
    return nil
  }

  private func findLiveRadio(_ query: String, zoneId: String) async -> BrowseNode? {
    let root = await performLoadLibrary(hierarchy: "browse", itemKey: nil, input: nil, zoneId: zoneId)
    let library = root.items.first { $0.title.compare("Library", options: .caseInsensitive) == .orderedSame }
      ?? root.items.first { $0.title.localizedCaseInsensitiveContains("library") }
    let libraryPage: BrowsePage
    if let library, let key = library.itemKey {
      libraryPage = await performLoadLibrary(hierarchy: "browse", itemKey: key, input: nil, zoneId: zoneId)
    } else {
      libraryPage = root
    }
    guard let live = libraryPage.items.first(where: {
      let title = $0.title.lowercased()
      return title.contains("live radio") || title.contains("internet radio")
    }), let liveKey = live.itemKey else { return nil }
    let stations = await performLoadLibrary(hierarchy: "browse", itemKey: liveKey, input: nil, zoneId: zoneId)
    return bestNode(query, in: stations.items)
  }

  private func bestNode(_ query: String, in items: [BrowseNode]) -> BrowseNode? {
    let ranked = items
      .filter { !$0.isPrompt }
      .map { (node: $0, score: RoonVoiceMatch.score($0.title, query: query)) }
    return ranked.max(by: { $0.score < $1.score }).flatMap { $0.score >= 50 ? $0.node : nil }
  }

  private func playMatched(_ node: BrowseNode, hierarchy: String, zoneId: String) async throws {
    guard let key = node.itemKey else { throw PlayInRoomError.notFound(node.title) }
    if node.hint == "action" {
      _ = try await client.browse([
        "hierarchy": hierarchy,
        "item_key": key,
        "zone_or_output_id": zoneId,
      ])
      return
    }
    let page = await performLoadLibrary(hierarchy: hierarchy, itemKey: key, input: nil, zoneId: zoneId)
    let action = page.items.first(where: { $0.hint == "action" && Self.isPlayAction($0.title) })
      ?? page.items.first(where: { $0.hint == "action" })
    if let action, let actionKey = action.itemKey {
      _ = try await client.browse([
        "hierarchy": hierarchy,
        "item_key": actionKey,
        "zone_or_output_id": zoneId,
      ])
      return
    }
    if let list = page.items.first(where: {
      $0.hint == "action_list" && $0.title.localizedCaseInsensitiveContains("play")
    }), let listKey = list.itemKey {
      let actions = await performLoadLibrary(
        hierarchy: hierarchy,
        itemKey: listKey,
        input: nil,
        zoneId: zoneId
      )
      if let playNow = actions.items.first(where: { Self.isPlayAction($0.title) }),
         let actionKey = playNow.itemKey
      {
        _ = try await client.browse([
          "hierarchy": hierarchy,
          "item_key": actionKey,
          "zone_or_output_id": zoneId,
        ])
        return
      }
    }
    try await client.playItem(zoneId: zoneId, itemKey: key, actionTitle: "Play Now")
  }

  private static func isPlayAction(_ title: String) -> Bool {
    BrowsePlayback.startsPlayback(title)
  }

  private enum PlayInRoomError: LocalizedError {
    case unpaired
    case noRoom(String)
    case notFound(String)
    case volumeFixed(String)

    var errorDescription: String? {
      switch self {
      case .unpaired: "Pair this iPhone with your Roon core first."
      case let .noRoom(name): "I couldn't find a room called \(name)."
      case let .notFound(query): "I couldn't find \(query) in Roon."
      case let .volumeFixed(name): "Volume is fixed on \(name)."
      }
    }
  }

  func runToolbar(_ action: ToolbarAction) {
    // Hierarchy first so a Library tab that is already mounted can observe the
    // change before selectedTab switches away from Now Playing.
    libraryLaunchArtist = nil
    libraryLaunchHierarchy = action.hierarchy
    selectedTab = .library
  }

  func beginRecordingAction() {
    isRecordingAction = true
    recordingPath = []
    recordingHierarchy = nil
    selectedTab = .library
  }

  func recordBrowseStep(hierarchy: String, title: String) {
    if recordingHierarchy == nil {
      recordingHierarchy = hierarchy
    }
    if recordingPath.last != title {
      recordingPath.append(title)
    }
  }

  func finishRecording(actionTitle: String, actionIndex: Int) {
    let hierarchy = recordingHierarchy ?? "browse"
    let action = CustomAction(
      id: UUID().uuidString,
      label: recordingPath.last ?? actionTitle,
      symbol: "star",
      hierarchy: hierarchy,
      path: recordingPath,
      actionIndex: actionIndex
    )
    customActions.append(action)
    saveCustomActions()
    isRecordingAction = false
    recordingPath = []
    recordingHierarchy = nil
  }

  func cancelRecording() {
    isRecordingAction = false
    recordingPath = []
    recordingHierarchy = nil
  }

  func runCustomAction(_ action: CustomAction) {
    Task {
      await withBrowseSession {
        var itemKey: String?
        for (index, title) in action.path.enumerated() {
          let page = await self.performLoadLibrary(
            hierarchy: action.hierarchy,
            itemKey: itemKey,
            input: nil
          )
          guard let match = page.items.first(where: { $0.title == title }) else { return }
          itemKey = match.itemKey
          if index == action.path.count - 1, let itemKey {
            let actionTitle = ["Play Now", "Queue", "Play Next"].indices.contains(action.actionIndex ?? 0)
              ? ["Play Now", "Queue", "Play Next"][action.actionIndex ?? 0]
              : "Play Now"
            try? await self.client.playItem(
              zoneId: self.selectedZoneId,
              itemKey: itemKey,
              actionTitle: actionTitle
            )
          }
        }
      }
    }
  }

  func saveToolbar() {
    if let data = try? JSONEncoder().encode(toolbar) {
      zoneDefaults.set(data, forKey: "toolbar")
    }
  }

  func saveAppearance() {
    zoneDefaults.set(appearance.rawValue, forKey: "appearance")
  }

  func refreshPairingPin() {
    Task {
      pairingPinDisplay = (try? await client.pairingPin()) ?? ""
      bridgeVersion = client.version ?? ""
    }
  }

  func rotatePin() {
    Task {
      pairingPinDisplay = (try? await client.rotatePairingPin()) ?? pairingPinDisplay
    }
  }

  func saveCustomActions() {
    let payload: [[String: Any]] = customActions.map {
      var item: [String: Any] = [
        "id": $0.id,
        "label": $0.label,
        "icon": $0.symbol,
        "roonPath": ["hierarchy": $0.hierarchy, "path": $0.path],
      ]
      if let index = $0.actionIndex {
        item["actionIndex"] = index
      }
      return item
    }
    Task { try? await client.sharedConfig(payload) }
  }

  func imageData(for key: String?, pixels: Int = ArtworkCache.thumbnailPixels) -> Data? {
    guard let key else { return nil }
    let wanted = ArtworkCache.Key(imageKey: key, pixels: pixels)
    if let cached = artwork.data(for: wanted) { return cached }
    Task { await fetchCover(wanted) }
    // Stand in with a smaller copy if we hold one, so hero artwork appears at
    // once and sharpens when the full-size fetch lands.
    let thumbnail = ArtworkCache.Key(imageKey: key, pixels: ArtworkCache.thumbnailPixels)
    return artwork.data(for: thumbnail)
  }

  /// Pins and prefetches the playing track's artwork at both the row and hero
  /// sizes, so a long browse session cannot evict the image Now Playing is
  /// showing.
  private func loadCurrentArtwork(_ imageKey: String?) {
    var keys: Set<ArtworkCache.Key> = []
    if let imageKey {
      for pixels in [ArtworkCache.thumbnailPixels, ArtworkCache.heroPixels] {
        keys.insert(ArtworkCache.Key(imageKey: imageKey, pixels: pixels))
      }
    }
    // Zone events arrive about once a second while playing. Writing the pins
    // every time would dirty `artwork` on each tick and redraw every view that
    // reads artwork, so only write when the playing track has actually changed.
    if artwork.pinnedKeys != keys {
      artwork.setPinned(keys)
    }
    for key in keys {
      Task { await fetchCover(key) }
    }
  }

  private func fetchCover(_ key: ArtworkCache.Key) async {
    guard !artwork.contains(key), !coverRequests.contains(key) else { return }
    coverRequests.insert(key)
    defer { coverRequests.remove(key) }
    await acquireCover()
    defer { releaseCover() }
    guard !artwork.contains(key) else { return }
    let data = try? await client.image(
      imageKey: key.imageKey,
      width: key.pixels,
      height: key.pixels
    )
    if let data {
      artwork.insert(data, for: key)
      publishWatchSnapshot()
    }
  }

  private func pauseCovers() {
    coverPauseCount += 1
  }

  private func resumeCovers() {
    coverPauseCount = max(0, coverPauseCount - 1)
    flushCovers()
  }

  private func acquireCover() async {
    if coverInFlight < coverLimit && coverPauseCount == 0 {
      coverInFlight += 1
      return
    }
    await withCheckedContinuation { coverWaiters.append($0) }
  }

  private func releaseCover() {
    coverInFlight = max(0, coverInFlight - 1)
    flushCovers()
  }

  private func flushCovers() {
    while coverInFlight < coverLimit && coverPauseCount == 0 && !coverWaiters.isEmpty {
      coverInFlight += 1
      coverWaiters.removeFirst().resume()
    }
  }

  func publishWatchSnapshot() {
    #if os(iOS)
    PhoneWatchSync.shared.publish()
    NowPlayingBridge.shared.publish()
    LiveActivityBridge.shared.publish()
    #elseif os(tvOS)
    NowPlayingBridge.shared.publish()
    #endif
  }

  func discoverBridges() async {
    isDiscovering = true
    discoveryError = nil
    let results = await discovery.discover()
    let preferred = results.filter { $0.host.hasPrefix("192.168.") }
    discoveredBridges = preferred.isEmpty ? results : preferred
    isDiscovering = false
    if discoveredBridges.count == 1,
       let only = discoveredBridges.first,
       only.host.hasPrefix("192.168.")
    {
      selectBridge(only)
    } else if discoveredBridges.isEmpty {
      discoveryError = "No bridge found. Enter the HTTP host and port."
    }
  }

  private func pair(pin: String) async {
    do {
      if selectedBridge == nil, let parsed = Self.parseHost(manualHost) {
        client.setBridge(host: parsed.host, port: parsed.port)
      }
      try await client.pair(pin: pin)
      pinError = false
      pairFailure = nil
      session = .onboarding(.waitingForCore)
      await waitForCore()
    } catch RoonAPIError.invalidPIN {
      pinError = true
      pairFailure = "That PIN is wrong. Use the code from web Settings on this Mac."
      pinDigits = ""
    } catch {
      pinError = true
      pairFailure = error.localizedDescription
      pinDigits = ""
    }
  }

  private func waitForCore() async {
    do {
      try await client.start()
    } catch {
      discoveryError = error.localizedDescription
    }
  }

  private func reconnect() async {
    do {
      try await client.start()
    } catch {
      isAwaitingServer = false
      session = .onboarding(.localNetwork)
      publishWatchSnapshot()
    }
  }

  private func markServerFoundIfReady() {
    guard isAwaitingServer else { return }
    if !FindingServerGate.stillAwaitingServer(
      hasRooms: !zones.isEmpty,
      isSynced: syncState == .sync,
      reconnectFailed: false
    ) {
      isAwaitingServer = false
    }
  }

  private func applyState(_ state: ApiStatePayload) {
    noteEvent()
    if state.state == .sync && syncState != .sync { historyConnectionRevision += 1 }
    syncState = state.state
    bridgeVersion = client.version ?? bridgeVersion
    houseOutputs = state.outputs
    let snapshot = ZoneSelection.reconcile(
      current: zones,
      selectedZoneId: selectedZoneId,
      state: state,
      followOutputs: outputs.map(\.id)
    )
    zones = snapshot.zones
    if state.state == .sync {
      let currentIds = Set(zones.map(\.id))
      queuesByZone = queuesByZone.filter { currentIds.contains($0.key) }
      outputsByZone = outputsByZone.filter { currentIds.contains($0.key) }
      lastZoneEventAt = lastZoneEventAt.filter { currentIds.contains($0.key) }
    }
    if snapshot.selectedZoneId != selectedZoneId {
      NowPlayingDiagnostics.record("zone.selectionRecovered")
      selectZone(snapshot.selectedZoneId)
    }
    #if os(iOS)
    RoonSiriSupport.roomsUpdated(zones)
    #endif
    if state.state == .sync, case .onboarding(.waitingForCore) = session {
      session = .onboarding(.chooseZone)
    }
    markServerFoundIfReady()
  }

  private func applyZone(_ payload: ZoneStatePayload) {
    noteEvent()
    lastZoneEventAt[payload.zoneId] = Date()
    expirePinnedTrackIfNeeded()
    let incoming = Self.track(from: payload.nowPlaying)
    let playback = PlaybackState(rawValue: payload.state) ?? .stopped
    discoveryPlayback?.observe(zoneId: payload.zoneId, state: playback, track: incoming,
                               omitted: payload.nowPlaying == .omitted)
    #if os(iOS)
    // Only the bridge can confirm a play, before any pinned or retained UI track.
    searchPlayback?.observe(zoneId: payload.zoneId, state: playback, track: incoming)
    #endif
    let previous = zones.first { $0.id == payload.zoneId }
    let zoneOutputs = payload.outputs.map(Self.output(from:))
    outputsByZone[payload.zoneId] = zoneOutputs
    let onSelectedZone = payload.zoneId == selectedZoneId
    let choice = ZoneTrackSelection.choose(
      incoming: incoming,
      previous: previous?.track,
      playback: playback,
      pinned: onSelectedZone ? pinnedTrack : nil,
      replaced: onSelectedZone ? replacedTrack : nil,
      presence: payload.nowPlaying == .omitted ? .omitted : .available
    )
    if choice.clearPin {
      clearPinnedTrack()
    }
    let track = choice.track
    let zone = Zone(id: payload.zoneId, name: payload.displayName, track: track, state: playback)
    if let index = zones.firstIndex(where: { $0.id == payload.zoneId }) {
      var next = zones
      next[index] = zone
      zones = next
    } else {
      zones.append(zone)
    }
    if payload.zoneId == selectedZoneId {
      let incomingPlaying = playback == .playing || playback == .loading
      if let hold = holdPlaybackUntil, Date() < hold, incomingPlaying != isPlaying {
        // Keep the optimistic play/pause until the Core catches up.
      } else {
        holdPlaybackUntil = nil
        isPlaying = incomingPlaying
      }
      outputs = zoneOutputs
      let group = ZoneSelection.group(
        incoming: Set(payload.outputs.map(\.outputId)),
        current: groupedOutputIds,
        pending: pendingGroupIds
      )
      groupedOutputIds = group.current
      pendingGroupIds = group.pending
      loadCurrentArtwork(track?.imageKey)
    }
    publishWatchSnapshot()
    markServerFoundIfReady()
  }

  private func clearPinnedTrack() {
    pinnedTrack = nil
    replacedTrack = nil
    holdPinnedUntil = nil
  }

  private func expirePinnedTrackIfNeeded() {
    guard let holdPinnedUntil else { return }
    if Date() >= holdPinnedUntil {
      clearPinnedTrack()
    }
  }

  private func noteEvent() {
    lastEventAt = Date()
  }

  private func startEventLiveness() {
    livenessTask?.cancel()
    livenessTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        self?.refreshIfEventsWentQuiet()
      }
    }
  }

  /// A half-open SSE stream keeps the app looking connected while zone
  /// ticks stop, so a skip from another client never arrives. Reconnect
  /// even when the phone is locked: Now Playing keep-alive holds the
  /// process so a new stream can start. Do not call `refreshEvents` on
  /// the lock transition itself — that tears down a healthy stream.
  private func refreshIfEventsWentQuiet() {
    guard session == .main, client.isPaired else { return }
    guard EventLiveness.shouldRefresh(
      isPlaying: isPlaying,
      lastEventAt: lastEventAt,
      lastZoneEventAt: lastZoneEventAt[selectedZoneId],
      lastRefreshAt: lastLivenessRefreshAt
    ) else { return }
    resumeSync()
  }

  private func applyQueue(_ payload: QueueStatePayload) {
    noteEvent()
    let items = payload.tracks.map {
      QueueItem(
        id: $0.id,
        title: $0.title,
        artist: $0.artist ?? "",
        album: $0.disk?.title ?? "",
        imageKey: $0.imageKey
      )
    }
    guard let zoneId = QueueRouting.zoneId(
      payloadZoneId: payload.zoneId,
      displayedZoneId: selectedZone.id
    ) else { return }
    if shouldHoldReplacedQueue(incoming: items, zoneId: zoneId) {
      return
    }
    holdQueueUntil = nil
    heldQueue = nil
    queuesByZone[zoneId] = items
    if zoneId == selectedZone.id {
      queue = items
    }
    publishWatchSnapshot()
  }

  private func replaceQueue(with tracks: [SuggestedTrack]) {
    let items = tracks.map {
      QueueItem(
        id: $0.id,
        title: $0.title,
        artist: $0.artist,
        album: $0.album,
        imageKey: nil
      )
    }
    queue = items
    queuesByZone[selectedZoneId] = items
    heldQueue = items
    holdQueueUntil = Date().addingTimeInterval(45)
    if let first = items.first {
      showNowPlaying(Self.track(from: first), playing: true)
    }
    publishWatchSnapshot()
  }

  private func shouldHoldReplacedQueue(incoming: [QueueItem], zoneId: String) -> Bool {
    guard zoneId == selectedZoneId else { return false }
    guard let holdQueueUntil, Date() < holdQueueUntil, let expected = heldQueue else {
      return false
    }
    return !QueueTimeline.hasAdoptedReplacement(
      incoming: incoming,
      expected: expected,
      current: currentTrack
    )
  }

  private func abandonFailedAIPlayback() {
    clearPinnedTrack()
    holdQueueUntil = nil
    heldQueue = nil
    selectedTab = .search
    resumeSync()
  }

  private func applyConfig(_ config: SharedConfigPayload) {
    customActions = config.customActions.map {
      CustomAction(
        id: $0.id,
        label: $0.label,
        symbol: $0.icon.isEmpty ? "star" : $0.icon,
        hierarchy: $0.roonPath.hierarchy,
        path: $0.roonPath.path,
        actionIndex: $0.actionIndex
      )
    }
  }

  private func outputDescription(for id: String) -> [String: String]? {
    if let output = outputs.first(where: { $0.id == id }) {
      return [
        "output_id": output.id,
        "zone_id": output.zoneId,
        "display_name": output.name,
      ]
    }
    if let output = houseOutputs.first(where: { $0.outputId == id }) {
      return [
        "output_id": output.outputId,
        "zone_id": output.zoneId,
        "display_name": output.displayName,
      ]
    }
    return nil
  }

  private func showNowPlaying(_ track: Track, playing: Bool) {
    replacedTrack = selectedZone.track
    pinnedTrack = track
    holdPinnedUntil = Date().addingTimeInterval(4)
    isPlaying = playing
    if let index = zones.firstIndex(where: { $0.id == selectedZoneId }) {
      var zone = zones[index]
      zone.track = track
      zone.state = playing ? .playing : zone.state
      var next = zones
      next[index] = zone
      zones = next
    }
    loadCurrentArtwork(track.imageKey)
    publishWatchSnapshot()
  }

  private static func track(from item: QueueItem) -> Track {
    Track(
      id: item.id,
      title: item.title,
      artist: item.artist,
      album: item.album,
      position: "0:00",
      remaining: "",
      progress: 0,
      imageKey: item.imageKey
    )
  }

  private static func track(from nowPlaying: ZoneNowPlaying) -> Track? {
    guard case let .present(playing) = nowPlaying else { return nil }
    let album = playing.track.disk?.title ?? playing.track.title
    let duration = TimeCode.durationSeconds(
      length: playing.track.length,
      seekPosition: playing.track.seekPosition,
      seekPercentage: playing.track.seekPercentage
    )
    // Remaining is this track. The bridge also sends totalQueueRemainingTime;
    // TV shows Track.remaining as-is, so queue leftover used to land on screen.
    let remaining = TimeCode.remaining(
      duration: duration,
      seekPosition: playing.track.seekPosition,
      seekPercentage: playing.track.seekPercentage
    ) ?? playing.track.length ?? ""
    return Track(
      id: [playing.track.title, playing.track.artist ?? "", playing.track.imageKey ?? ""].joined(separator: "|"),
      title: playing.track.title,
      artist: playing.track.artist ?? "",
      album: album,
      position: playing.track.seekPosition ?? "0:00",
      remaining: remaining,
      progress: (playing.track.seekPercentage ?? 0) / 100,
      imageKey: playing.track.imageKey,
      durationSeconds: duration
    )
  }

  private static func output(from payload: ZoneOutput) -> Output {
    let volume = payload.volume
    let isFixed = volume?.type == "fixed" || volume == nil
    return Output(
      id: payload.outputId,
      zoneId: payload.zoneId,
      name: payload.displayName,
      volume: volume?.value ?? 0,
      min: volume?.min ?? 0,
      max: volume?.max ?? 100,
      muted: volume?.isMuted ?? false,
      isFixed: isFixed,
      canGroupWith: payload.canGroupWithOutputIds ?? []
    )
  }

  private static func node(from item: BrowseItem, hierarchy: String) -> BrowseNode {
    let prompt = item.inputPrompt != nil
    return BrowseNode(
      id: item.itemKey ?? item.title,
      title: item.title,
      subtitle: item.subtitle,
      symbol: Self.symbol(for: item.hint, title: item.title),
      actions: prompt ? [item.inputPrompt?.action ?? "Search"] : ["Play Now", "Queue", "Play Next"],
      isPrompt: prompt,
      children: [],
      itemKey: item.itemKey,
      imageKey: item.imageKey,
      hierarchy: hierarchy,
      hint: item.hint
    )
  }

  private static func symbol(for hint: String?, title: String) -> String {
    switch hint {
    case "action_list": return "ellipsis.circle"
    case "action": return "play.circle"
    default:
      if title.lowercased().contains("album") { return "opticaldisc" }
      if title.lowercased().contains("artist") { return "person.2" }
      return "music.note"
    }
  }

  private static func parseHost(_ raw: String) -> (host: String, port: Int)? {
    let value = raw
      .replacingOccurrences(of: "http://", with: "")
      .replacingOccurrences(of: "https://", with: "")
    let parts = value.split(separator: ":")
    guard let host = parts.first, !host.isEmpty else { return nil }
    let port = parts.count > 1 ? Int(parts[1]) ?? 3000 : 3000
    return (String(host), port)
  }

  private static let libraryRoots: [LibraryEntry] = [
    .init(id: "browse", title: "Browse", symbol: "safari", hierarchy: "browse"),
    .init(
      id: "library",
      title: "Library",
      symbol: "books.vertical",
      hierarchy: "browse",
      openChild: "Library"
    ),
    .init(id: "albums", title: "Albums", symbol: "opticaldisc", hierarchy: "albums"),
    .init(id: "artists", title: "Artists", symbol: "person.2", hierarchy: "artists"),
    .init(id: "composers", title: "Composers", symbol: "music.note", hierarchy: "composers"),
    .init(id: "genres", title: "Genres", symbol: "theatermasks", hierarchy: "genres"),
    .init(id: "playlists", title: "Playlists", symbol: "music.note.list", hierarchy: "playlists"),
    .init(id: "radios", title: "Radios", symbol: "radio", hierarchy: "internet_radio"),
  ]

  private static let defaultToolbar: [ToolbarAction] = [
    .init(id: "playlists", label: "Playlists", symbol: "music.note.list", hierarchy: "playlists"),
    .init(id: "radios", label: "Radios", symbol: "radio", hierarchy: "internet_radio"),
  ]
}
