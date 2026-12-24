import SwiftUI

struct CatalogueView: View {
  let result: CatalogueResult
  @Environment(MockStore.self) private var store
  @State private var section = Section.albums
  @State private var sort = Sort.newest
  @State private var selected: CinemaMusicPath?

  private enum Section: String, CaseIterable {
    case albums = "Albums", singles = "Singles & EPs", collaborations = "Collaborations"
  }
  private enum Sort: String, CaseIterable {
    case newest = "Newest first", oldest = "Oldest first", name = "Title A–Z", roon = "Roon order"
  }

  private func entries(_ section: Section) -> [CatalogueRelease] {
    result.releases.filter { item in
      switch section {
      case .albums: !item.single
      case .singles: item.single
      case .collaborations: item.first.credits.count > 1
      }
    }
  }

  private var sorted: [CatalogueRelease] {
    let items = entries(section)
    switch sort {
    case .name: return items.sorted { $0.first.title.localizedStandardCompare($1.first.title) == .orderedAscending }
    case .oldest, .newest:
      return items.sorted {
        guard let a = $0.year else { return false }
        guard let b = $1.year else { return true }
        return sort == .newest ? a > b : a < b
      }
    case .roon: return items
    }
  }

  var body: some View {
    Group {
      if let artist = result.artist {
        artistPage(artist)
      } else if let album = result.releases.first {
        CatalogueAlbumView(release: album)
      }
    }
    .task(id: result.id) {
      #if DEBUG
      if MockStore.wantsDemoContent { return }
      #endif
      await store.catalogue.enrich(result)
    }
  }

  private func artistPage(_ artist: String) -> some View {
    let items = sorted
    let sections = Section.allCases.filter { !entries($0).isEmpty }
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        ArtistBanner(artist: artist, result: result)
        if sections.count > 1 {
          ScrollView(.horizontal) {
            HStack(spacing: 20) {
              ForEach(sections, id: \.self) { option in
                Button(option.rawValue) { section = option }
                  .foregroundStyle(section == option ? Palette.accent : Palette.secondary)
                  .font(.subheadline.weight(.semibold)).padding(.vertical, 10)
                  .overlay(alignment: .bottom) {
                    if section == option { Capsule().fill(Palette.accent).frame(height: 2) }
                  }
                  .accessibilityAddTraits(section == option ? .isSelected : [])
              }
            }
          }.scrollIndicators(.hidden).overlay(alignment: .bottom) { Divider() }
        }
        HStack {
          Text(section.rawValue).font(.title3.bold())
          Text("\(items.count)").foregroundStyle(Palette.secondary)
          Spacer()
          Menu {
            Picker("Sort", selection: $sort) {
              ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
          } label: {
            Label(items.contains(where: { $0.year != nil }) || sort == .name ? sort.rawValue : Sort.roon.rawValue,
              systemImage: "arrow.up.arrow.down").font(.footnote)
          }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], alignment: .leading, spacing: 20) {
          ForEach(items) { item in
            Button { selected = item.id } label: {
              VStack(alignment: .leading, spacing: 5) {
                CoverArt(title: item.first.title, image: store.imageData(for: item.first.imageKey, pixels: ArtworkCache.gridPixels), corner: 10)
                  .aspectRatio(1, contentMode: .fit).padding(.bottom, 3)
                Text(item.first.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(subtitle(item)).font(.caption).foregroundStyle(Palette.secondary).lineLimit(2)
                Spacer(minLength: 0)
              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("catalogue-release-\(item.first.title)")
          }
        }
        Button("Search with AI instead") { store.runAISearch(discoveryOnly: true) }
          .frame(maxWidth: .infinity, minHeight: 44)
      }.padding(.horizontal).padding(.bottom, 20)
    }
    .scrollDismissesKeyboard(.interactively)
    .onChange(of: sections, initial: true) { _, available in
      if !available.contains(section) { section = available.first ?? .albums }
    }
    .navigationDestination(item: $selected) { id in
      if let album = result.releases.first(where: { $0.id == id }) {
        CatalogueAlbumView(release: album)
          .navigationTitle(artist).navigationBarTitleDisplayMode(.inline)
          .background(Palette.background)
      }
    }
  }

  private func subtitle(_ item: CatalogueRelease) -> String {
    var pieces = [String]()
    if let year = item.year { pieces.append(String(year)) }
    if item.editions.count > 1 { pieces.append("\(item.editions.count) editions") }
    if pieces.isEmpty || item.first.credits.count > 1 { pieces.append(item.first.credit) }
    return pieces.joined(separator: " · ")
  }
}

private struct ArtistBanner: View {
  let artist: String
  let result: CatalogueResult
  @Environment(MockStore.self) private var store

  var body: some View {
    let favourite = store.catalogue.favourites.contains(artist)
    let backdrop = Color(red: 0.065, green: 0.10, blue: 0.09)
    VStack(alignment: .leading, spacing: 7) {
      Text("ARTIST").font(.caption2.bold()).tracking(1.6).foregroundStyle(Palette.accent)
      Text(artist).font(.largeTitle.bold()).lineLimit(3).minimumScaleFactor(0.72)
        .padding(.trailing, 95)
        .accessibilityIdentifier("catalogue-artist")
      Text("\(result.count) \(result.count == 1 ? "release" : "releases")")
        .foregroundStyle(.white.opacity(0.82)).font(.subheadline)
      HStack(spacing: 10) {
        if result.canShuffle {
          Button { store.shuffleArtist(artist) } label: { Label("Shuffle", systemImage: "shuffle") }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .foregroundStyle(Palette.onAccent).disabled(store.browsePlayback.isRunning)
        }
        Button { store.catalogue.favourite(artist) } label: {
          Image(systemName: favourite ? "heart.fill" : "heart")
            .foregroundStyle(favourite ? Palette.accent : .white)
            .frame(width: 40, height: 40).background(.white.opacity(0.15), in: Circle())
        }.accessibilityLabel(favourite ? "Remove from favourite artists" : "Save favourite artist")
      }.font(.subheadline.weight(.semibold)).padding(.top, 8)
    }
    .padding(20).frame(maxWidth: .infinity, minHeight: 196, alignment: .leading)
    .foregroundStyle(.white)
    .background {
      GeometryReader { geo in
        let width = min(geo.size.width * 0.74, geo.size.height * 1.65)
        let key = result.portrait ?? result.releases.first?.first.imageKey
        ZStack(alignment: .trailing) {
          backdrop
          if let data = store.imageData(for: key, pixels: ArtworkCache.heroPixels), let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
              .frame(width: width, height: geo.size.height).clipped()
              .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .leading, endPoint: .trailing))
              .offset(x: geo.size.width < 500 ? width * 0.09 : 0)
          }
          LinearGradient(colors: [backdrop.opacity(0.95), backdrop.opacity(0.52), .clear],
            startPoint: .leading, endPoint: .trailing)
        }
      }
    }.clipShape(RoundedRectangle(cornerRadius: 18))
  }
}

struct CatalogueAlbumView: View {
  let release: CatalogueRelease
  @Environment(MockStore.self) private var store
  @State private var edition = 0
  @State private var loaded: CatalogueResult.LoadedAlbum?
  @State private var error: String?
  @State private var retry = 0
  private var item: CatalogueEdition { release.editions[edition] }

  var body: some View {
    let album = loaded?.path == item.id ? loaded : nil
    let playbackPath = album?.playbackPath ?? item.id
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if release.editions.count > 1 {
          Picker("Edition", selection: $edition) {
            ForEach(release.editions.indices, id: \.self) { i in Text("Edition \(i + 1)").tag(i) }
          }.pickerStyle(.segmented)
        }
        HStack(spacing: 16) {
          // Keep the header size independent of the downloaded artwork's aspect ratio.
          Color.clear
            .aspectRatio(1, contentMode: .fit)
            .containerRelativeFrame(.horizontal) { length, _ in min(240, length * 0.34) }
            .overlay {
              CoverArt(title: item.title, image: store.imageData(for: item.imageKey, pixels: ArtworkCache.heroPixels))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          VStack(alignment: .leading, spacing: 6) {
            Text(release.single ? "SINGLE / EP" : "ALBUM").font(.caption2.bold()).tracking(1.5).foregroundStyle(Palette.accent)
            Text(item.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            Text(item.credit).font(.subheadline).foregroundStyle(Palette.accent)
            Text([release.year.map(String.init), album.map { $0.tracks.count == 1 ? "1 track" : "\($0.tracks.count) tracks" }]
              .compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Palette.secondary)
          }
        }
        HStack {
          Button { store.playHistory(path: playbackPath, action: "Play Now") } label: {
            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
          }.buttonStyle(.borderedProminent).foregroundStyle(Palette.onAccent)
          Button { store.playHistory(path: playbackPath, action: "Queue") } label: {
            Label("Queue", systemImage: "text.badge.plus").frame(maxWidth: .infinity)
          }.buttonStyle(.bordered)
        }.font(.headline).controlSize(.large).buttonBorderShape(.capsule)
          .disabled(store.browsePlayback.isRunning)
        if let tracks = album?.tracks {
          HStack {
            Text("Tracks").font(.title3.bold())
            Spacer()
            SearchQueueButton()
          }
          LazyVStack(spacing: 0) {
            ForEach(tracks.indices, id: \.self) { index in
              SearchAlbumTrackRow(tracks: tracks, index: index, album: playbackPath)
              Divider()
            }
          }
          CreateCinemaFromMusicButton(path: playbackPath, title: item.title).frame(maxWidth: .infinity)
        } else if let error {
          Text(error).foregroundStyle(Palette.secondary)
          Button("Try again") { retry += 1 }
        } else {
          ProgressView("Loading tracks…").frame(maxWidth: .infinity).padding()
        }
      }.padding()
    }
    .task(id: [edition, retry]) { await load(item.id) }
  }

  private func load(_ path: CinemaMusicPath) async {
    loaded = nil
    error = nil
    do {
      let response = try await store.loadSearchAlbum(path)
      guard !Task.isCancelled, path == item.id else { return }
      loaded = response
    } catch {
      if !Task.isCancelled && path == item.id { self.error = error.localizedDescription }
    }
  }
}

/// Tapping the title only opens the menu. The separate plus is a one-tap queue shortcut.
struct SearchAlbumTrackRow: View {
  let tracks: [CapsuleTrack]
  let index: Int
  let album: CinemaMusicPath?
  @Environment(MockStore.self) private var store

  var body: some View {
    let title = RoonDisplayText.format(tracks[index].track)
    HStack(spacing: 10) {
      Menu {
        action(.fromHere, "Play From Here", "play.square.stack")
        action(.play, "Play This Track", "play.fill")
        Divider()
        action(.next, "Play Next", "text.insert")
        action(.queue, "Add to Queue", "text.badge.plus")
      } label: {
        HStack(spacing: 10) {
          Text("\(index + 1)").foregroundStyle(Palette.secondary).font(.footnote).frame(minWidth: 22)
          Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }.frame(minHeight: 50).contentShape(Rectangle())
      }
      .menuOrder(.fixed)
      .buttonStyle(.plain)
      .accessibilityLabel("\(index + 1). \(title)")
      .accessibilityHint("Shows playback and queue options")
      Button { run(.queue) } label: {
        Image(systemName: "plus").frame(width: 44, height: 44)
      }.buttonStyle(.borderless).accessibilityLabel("Queue \(title)")
    }.disabled(store.browsePlayback.isRunning || store.aiPlaying || tracks[index].roonPath == nil)
  }

  private func action(_ choice: SearchTrackAction, _ title: String, _ symbol: String) -> some View {
    Button(title, systemImage: symbol) { run(choice) }
  }

  private func run(_ action: SearchTrackAction) {
    store.performSearchTrackAction(action, tracks: tracks, index: index, album: album)
  }
}

struct SearchQueueButton: View {
  @Environment(MockStore.self) private var store
  @Environment(\.horizontalSizeClass) private var size
  @State private var showSheet = false
  var body: some View {
    Button {
      if size == .regular { store.showQueue = true } else { showSheet = true }
    } label: { Label("View queue", systemImage: "list.bullet").font(.footnote) }
      .sheet(isPresented: $showSheet) { QueueSheet() }
  }
}
