import SwiftUI

struct AISearchView: View {
  var regularWidth = false
  @Environment(MockStore.self) private var store
  @State private var recorder = VoiceRecorder()
  @State private var selectedIDs = Set<String>()
  @State private var details: MusicDiscoveryResult?
  @FocusState private var queryFocused: Bool

  var body: some View {
    // Previously saved Siri results remain reviewable until a new search starts.
    if store.discoveryResponse == nil && !store.aiResults.isEmpty {
      LegacyAISearchView(regularWidth: regularWidth)
    } else {
      content
        .onAppear { store.catalogue.configure(bridge: store.siriMusicBridgeScope) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
          if !regularWidth, !queryFocused, let track = store.currentTrack {
            compactPlayer(track)
          }
        }
        .sheet(item: $details) { item in
          NavigationStack { MusicDiscoveryDetail(result: item) }
        }
        .onChange(of: store.discoveryResponse?.results.map(\.id), initial: true) { _, _ in
          selectedIDs = Set(results.filter(\.canPlay).map(\.id))
        }
        .toolbar {
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { queryFocused = false }
          }
        }
    }
  }

  private var results: [MusicDiscoveryResult] { store.discoveryResponse?.results ?? [] }

  private var content: some View {
    VStack(spacing: 14) {
      queryControls
      if let error = store.aiError {
        Text(error).font(.callout).foregroundStyle(.red).padding(.horizontal)
          .accessibilityIdentifier("discovery-error")
      }
      if store.aiLoading {
        if store.catalogue.checking {
          Spacer()
          ProgressView("Searching Roon…")
          Button("Cancel", role: .cancel, action: store.cancelAISearch)
          Spacer()
        } else {
          DiscoverySearching(query: store.aiQuery, cancel: store.cancelAISearch)
        }
      } else if let result = store.catalogue.result {
        CatalogueView(result: result).id(result.id)
      } else if let response = store.discoveryResponse {
        discovery(response)
      } else {
        startPage
      }
    }.padding(.top, 8)
  }

  private func compactPlayer(_ track: Track) -> some View {
    HStack(spacing: 10) {
      Button { store.selectedTab = .nowPlaying } label: {
        HStack {
          CoverArt(title: track.album, image: store.imageData(for: track.imageKey), corner: 6)
            .frame(width: 36, height: 36)
          VStack(alignment: .leading) {
            Text(track.title).font(.footnote.bold())
            Text(store.selectedZone.name).font(.caption).foregroundStyle(Palette.secondary)
          }.lineLimit(1)
          Spacer()
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
      Button { store.togglePlay() } label: {
        Image(systemName: store.isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
      }.accessibilityLabel(store.isPlaying ? "Pause" : "Play current track")
    }.padding(.leading, 10).padding(4).background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
      .padding(.horizontal, 12).padding(.bottom, 5)
  }

  private var queryControls: some View {
    @Bindable var store = store
    return VStack(spacing: 12) {
      HStack(spacing: 8) {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
          TextField("Artist, album or mood", text: $store.aiQuery)
            .focused($queryFocused).submitLabel(.search).onSubmit(search)
            .accessibilityIdentifier("discovery-query")
            .disabled(store.aiPlaying)
          if !store.aiQuery.isEmpty {
            // Keep the keyboard out of the way when returning to Recent searches.
            // Clearing while editing leaves the field focused.
            Button { store.aiQuery = "" } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                .frame(width: 30, height: 44)
            }.accessibilityLabel("Clear search").disabled(store.aiPlaying)
          }
          Button {
            queryFocused = false
            Task {
              do { if let audio = try await recorder.toggle() { store.transcribeAI(audio: audio) } }
              catch { store.aiError = error.localizedDescription }
            }
          } label: {
            Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
              .frame(width: 34, height: 44)
          }.disabled(recorder.isChanging || store.aiLoading || store.aiPlaying)
            .accessibilityLabel(recorder.isRecording ? "Stop voice search recording" : "Record voice search")
        }.padding(.leading, 12).padding(.trailing, 4)
          .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13))
        if queryFocused || (store.catalogue.result == nil && store.discoveryResponse == nil && !store.aiLoading) {
          Button("Go", action: search).disabled(!store.canSubmitAISearch || store.aiPlaying)
        }
        Button { queryFocused = false; store.searchSegment = .camera } label: {
          Image(systemName: "camera").font(.title3).frame(width: 38, height: 44)
        }.accessibilityLabel("Cover Camera")
      }
      if queryFocused || store.catalogue.result == nil && !store.aiLoading {
        Picker("Search for", selection: $store.discoveryMode) {
          ForEach(MusicSearchMode.allCases) { mode in Text(mode.title).tag(mode) }
        }.pickerStyle(.segmented).disabled(store.aiLoading || store.aiPlaying)
          .accessibilityIdentifier("discovery-mode")
      }
      if let saved = store.restoredSearch, !queryFocused {
        HStack {
          Text("Saved \(saved.savedAt, format: .dateTime.day().month().hour().minute())")
            .foregroundStyle(Palette.secondary)
          Spacer()
          Button {
            store.runAISearch(discoveryOnly: saved.discoveryOnly)
          } label: {
            Label("Search again", systemImage: "arrow.clockwise")
          }.disabled(store.aiPlaying || store.browsePlayback.isRunning)
        }.font(.footnote)
      }
    }.padding(.horizontal)
  }

  private var startPage: some View {
    let catalogue = store.catalogue
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if catalogue.favourites.isEmpty && catalogue.recent.isEmpty {
          ContentUnavailableView("Ask for some music", systemImage: "magnifyingglass",
            description: Text("Search for an artist or album, or describe the music you want to hear."))
          Text("Try a search").font(.headline)
          suggestion("Cara Dillon", symbol: "person.crop.circle")
          suggestion("Latest recordings of Elgar’s Enigma Variations", symbol: "sparkles")
        }
        if !catalogue.favourites.isEmpty {
          Text("Favourite artists").font(.headline)
          ForEach(catalogue.favourites, id: \.self) { name in suggestion(name, symbol: "heart.fill") }
        }
        if !catalogue.recent.isEmpty {
          HStack {
            Text("Recent searches").font(.headline)
            Spacer()
            Button("Clear") { catalogue.clearRecent() }.font(.footnote)
          }
          ForEach(catalogue.recent) { entry in suggestion(entry.query, symbol: "clock", recent: entry) }
        }
      }.padding()
    }.scrollDismissesKeyboard(.interactively)
  }

  private func suggestion(_ query: String, symbol: String, recent: RecentMusicSearch? = nil) -> some View {
    Button {
      queryFocused = false
      if let recent {
        store.openRecentSearch(recent)
      } else {
        store.discoveryMode = .auto
        store.aiQuery = query
        store.runAISearch()
      }
    } label: {
      HStack(spacing: 12) {
        Image(systemName: symbol).foregroundStyle(Palette.accent).frame(width: 26)
        Text(query).multilineTextAlignment(.leading)
        Spacer()
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.secondary)
      }.frame(minHeight: 44).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  private func discovery(_ response: MusicDiscoveryResponse) -> some View {
    let selected = results.filter { selectedIDs.contains($0.id) }
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 16) {
        if response.mode == "tracks" && results.contains(where: \.canPlay) {
          discoveryBanner(response, selected: selected)
          HStack {
            Text("Tracks").font(.title3.bold())
            Text("\(results.count)").foregroundStyle(Palette.secondary)
            Spacer()
            SearchQueueButton()
          }
        } else {
          Text(response.message).font(.footnote).foregroundStyle(Palette.secondary)
        }
        if results.isEmpty {
          ContentUnavailableView("No verified recordings", systemImage: "music.note.list",
            description: Text("Try a performer or album title, or change the search mode."))
        }
        ForEach(results) { result in
          if result.isAlbum { resultRow(result) }
          else { trackRow(result) }
        }
        if !selected.isEmpty && response.mode == "tracks" {
          Button("Create Cinema") { store.createDiscoveryCinema(selected) }
            .frame(maxWidth: .infinity, minHeight: 44).disabled(store.aiPlaying)
        }
      }.padding(.horizontal).padding(.bottom, 24)
    }.scrollDismissesKeyboard(.interactively)
  }

  private func discoveryBanner(_ response: MusicDiscoveryResponse, selected: [MusicDiscoveryResult]) -> some View {
    var seen = Set<String>()
    let keys = results.compactMap(\.imageKey).filter { seen.insert($0).inserted }
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 8) {
          Label("DISCOVERY", systemImage: "sparkles").font(.caption2.bold()).tracking(1.4)
            .foregroundStyle(Palette.accent)
          Text(response.query).font(.title2.bold()).lineLimit(4)
        }
        Spacer()
        if !keys.isEmpty {
          ZStack {
            ForEach(Array(keys.prefix(3).enumerated().reversed()), id: \.offset) { index, key in
              CoverArt(title: response.query, image: store.imageData(for: key, pixels: ArtworkCache.gridPixels), corner: 7)
                .frame(width: regularWidth ? 108 : 64, height: regularWidth ? 108 : 64)
                .rotationEffect(.degrees(Double(index - 1) * 10))
                .offset(x: CGFloat(index * 6), y: CGFloat(-index * 3))
                .shadow(radius: 4)
            }
          }.padding(.trailing, 12)
        }
      }
      Text(response.message).font(.subheadline).foregroundStyle(.white.opacity(0.8))
      HStack {
        Button {
          store.playDiscoveryResults(selected)
        } label: {
          Label(store.aiPlaying ? "Waiting for Roon…" : selected.count == results.count ? "Play all" : "Play selected",
            systemImage: "play.fill")
        }.buttonStyle(.borderedProminent).foregroundStyle(Palette.onAccent)
        Button { store.queueDiscovery(selected) } label: {
          Label("Queue", systemImage: "text.badge.plus")
        }.buttonStyle(.bordered).tint(.white)
      }.buttonBorderShape(.capsule).disabled(selected.isEmpty || store.aiPlaying || store.browsePlayback.isRunning)
    }
    .padding(20).foregroundStyle(.white)
    .background(LinearGradient(colors: [Color(hex: 0x282723), Color(hex: 0x354249)],
      startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
  }

  private func trackRow(_ result: MusicDiscoveryResult) -> some View {
    HStack {
      Button {
        if !selectedIDs.insert(result.id).inserted { selectedIDs.remove(result.id) }
      } label: {
        Image(systemName: selectedIDs.contains(result.id) ? "checkmark.circle.fill" : "circle")
          .frame(width: 28, height: 44)
      }.disabled(!result.canPlay || store.aiPlaying).accessibilityLabel("Select \(result.title)")
      Button { store.playDiscoveryResults([result]) } label: {
        HStack(spacing: 10) {
          CoverArt(title: result.album, image: store.imageData(for: result.imageKey), corner: 6)
            .frame(width: 48, height: 48)
          VStack(alignment: .leading, spacing: 4) {
            Text(result.title).font(.subheadline.weight(.semibold))
            Text([result.artist, result.album].filter { !$0.isEmpty }.joined(separator: " · "))
              .font(.caption).foregroundStyle(Palette.secondary).lineLimit(2)
            if let reason = result.reason { Text(reason).font(.caption) }
          }.multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(!result.canPlay || store.aiPlaying || store.browsePlayback.isRunning)
      Button { store.queueDiscovery([result]) } label: {
        Image(systemName: "plus").frame(width: 38, height: 44)
      }.disabled(!result.canPlay || store.aiPlaying || store.browsePlayback.isRunning)
        .accessibilityLabel("Queue \(result.title)")
    }.accessibilityIdentifier("discovery-result-\(result.id)")
  }

  private func resultRow(_ result: MusicDiscoveryResult) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        CoverArt(title: result.album,
          image: store.imageData(for: result.imageKey), corner: 10)
          .frame(width: regularWidth ? 100 : 72, height: regularWidth ? 100 : 72)
        VStack(alignment: .leading, spacing: 5) {
          Text(result.title).font(.headline)
          Text(result.artist).font(.subheadline).foregroundStyle(Palette.secondary)
          if let date = result.dateLabel {
            Text(date).font(.caption).foregroundStyle(Palette.secondary)
          }
          Text("\(result.tracks.count) tracks").font(.caption).foregroundStyle(Palette.secondary)
        }
        Spacer(minLength: 0)
      }
      if let reason = result.reason {
        Label(reason, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Palette.secondary)
      }
      HStack {
        Button(store.aiPlaying ? "Waiting for Roon…" : "Play album") {
          store.playDiscoveryResults([result])
        }.buttonStyle(.borderedProminent).tint(Palette.accent)
          .disabled(!result.canPlay || store.aiPlaying)
        Button("Details") { details = result }.buttonStyle(.bordered)
      }
      if result.canPlayWork {
        Button("Play \(result.workTitle ?? "work") only") {
          store.playDiscoveryResults([result], workOnly: true)
        }.font(.subheadline).disabled(store.aiPlaying)
      }
      Button("Create Cinema") { store.createDiscoveryCinema([result]) }
        .font(.subheadline).disabled(!result.canPlay || store.aiPlaying)
    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.surface).clipShape(RoundedRectangle(cornerRadius: 14))
      .accessibilityIdentifier("discovery-result-\(result.id)")
  }

  private func search() { queryFocused = false; store.runAISearch() }
}

/// The record shared by music search and track stories.
struct VinylActivityIndicator: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var started = Date.now

  var body: some View {
    ZStack {
      if reduceMotion {
        FindingVinyl(size: 96)
      } else {
        TimelineView(.animation) { context in
          let elapsed = context.date.timeIntervalSince(started)
          ZStack {
            ForEach(0..<3, id: \.self) { ring in
              // Three rings leave the record a third of a cycle apart and fade as they grow.
              let phase = (elapsed / 2.4 + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
              Circle().stroke(Palette.accent, lineWidth: 2)
                .scaleEffect(0.5 + 0.5 * phase).opacity(0.8 * (1 - phase))
            }
            FindingVinyl(size: 96)
            // A plain disc shows no rotation, so a pair of highlights turns with it.
            Circle().fill(AngularGradient(
              colors: [.clear, .white.opacity(0.28), .clear, .clear, .white.opacity(0.18), .clear, .clear],
              center: .center))
              .frame(width: 96, height: 96).blendMode(.plusLighter)
              .rotationEffect(.degrees(elapsed * 200))
            Circle().fill(Palette.accent).frame(width: 29, height: 29)
            Circle().fill(Palette.background).frame(width: 8, height: 8)
          }
        }
      }
    }.frame(width: 190, height: 190).accessibilityHidden(true)
  }
}

/// Shown while a search runs, which can take from a few seconds to about a minute.
private struct DiscoverySearching: View {
  let query: String
  let cancel: () -> Void
  @State private var started = Date.now

  var body: some View {
    VStack(spacing: 18) {
      Spacer()
      VinylActivityIndicator()
      Text("Searching for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”")
        .font(.headline).multilineTextAlignment(.center).lineLimit(3)
        .accessibilityIdentifier("discovery-loading")
      Text("Finding recordings and checking each one in Roon.")
        .font(.footnote).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
      TimelineView(.periodic(from: started, by: 1)) { context in
        Text("Classical and latest-release searches can take up to a minute.")
          .font(.footnote).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
          .opacity(context.date.timeIntervalSince(started) >= 12 ? 1 : 0)
      }
      Button("Cancel", role: .cancel, action: cancel).buttonStyle(.bordered).controlSize(.large)
        .accessibilityIdentifier("discovery-cancel")
      Spacer()
    }.padding(.horizontal, 24).frame(maxWidth: .infinity)
  }
}

private struct MusicDiscoveryDetail: View {
  let result: MusicDiscoveryResult
  @Environment(MockStore.self) private var store
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    List {
      Section {
        Text(result.artist)
        if let date = result.dateLabel { Text(date) }
        if let release = result.release {
          if !release.recordingDate.isEmpty { Text("Recorded \(release.recordingDate)") }
          if let url = release.sourceURL { Link("Release information", destination: url) }
        }
      }
      Section("Tracks in album order") {
        ForEach(result.tracks.indices, id: \.self) { index in
          SearchAlbumTrackRow(tracks: result.tracks, index: index, album: result.path)
            .disabled(!result.available)
        }
      }
    }.navigationTitle(result.title).navigationBarTitleDisplayMode(.inline)
      .modifier(BrowsePlaybackPresentation())
      .onChange(of: store.selectedTab) { _, tab in
        if tab == .nowPlaying { dismiss() }
      }
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
  }
}
