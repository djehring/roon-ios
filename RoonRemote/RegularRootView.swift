import SwiftUI

/// Regular-width shell: a sidebar of destinations with a mini player pinned
/// beneath it, and a navigation stack for whatever the sidebar selects.
///
/// Only ever installed at regular width. `RootView` falls back to `MainTabs` in
/// compact, which covers the iPhone as well as an iPad in Slide Over or a narrow
/// Stage Manager window.
struct RegularRootView: View {
  @Environment(MockStore.self) private var store
  // Optional because that is the shape a sidebar `List(selection:)` binds to.
  @State private var selection: SidebarItem? = .library("browse")
  @State private var path = NavigationPath()
  @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

  var body: some View {
    GeometryReader { geometry in
      NavigationSplitView(columnVisibility: $columnVisibility) {
        sidebar
          .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 320)
      } detail: {
        NavigationStack(path: $path) {
          detail
            .navigationDestination(for: BrowseNode.self) { child in
              RegularBrowseView(
                hierarchy: child.hierarchy ?? "browse",
                itemKey: child.itemKey,
                title: child.title,
                path: $path
              )
            }
            .navigationDestination(for: BrowseSearch.self) { query in
              RegularBrowseView(
                hierarchy: query.hierarchy,
                itemKey: query.itemKey,
                title: query.title,
                input: query.input,
                path: $path
              )
            }
            .navigationDestination(for: ArtistDiscography.self) { artist in
              RegularBrowseView(
                hierarchy: "search",
                title: artist.name,
                artist: artist,
                path: $path
              )
            }
            .stripControls()
            .toolbar {
              // iPadOS 27 supplies its own reveal button when the sidebar is
              // hidden. Keep the older-OS workaround from duplicating it.
              if #unavailable(iOS 27.0) {
                sidebarReveal
              }
            }
            // Opaque so scrolling content clips behind the bar instead of
            // riding up through the title and the status bar. Now Playing is
            // the exception: it draws full-bleed under the bar on purpose, and
            // a background there prints a band across the top of the artwork.
            .toolbarBackground(
              selection == .nowPlaying ? .automatic : .visible,
              for: .navigationBar
            )
            .toolbarBackground(Palette.background, for: .navigationBar)
        }
        // Applied to the detail column so the queue reflows it rather than
        // covering it. Presented from Now Playing's header button it would sit
        // inside the content and hide that button, leaving no way to close it.
        .inspector(isPresented: queueInspectorPresented) {
          QueueList(embedded: true) {
            store.showQueue = false
          }
          .inspectorColumnWidth(min: 300, ideal: 360, max: 440)
        }
      }
      // Balanced, not prominentDetail: prominentDetail always floats the sidebar
      // over the detail, which covered the artwork in landscape. Balanced sits
      // the columns side by side where there is room and falls back to an
      // overlay in portrait, which is what each orientation wants.
      .navigationSplitViewStyle(.balanced)
      .playbackSheets()
      .onAppear {
        adaptColumns(to: geometry.size.width)
        syncSelection(to: store.selectedTab)
        consumeLaunchHierarchy()
        consumeLaunchArtist()
      }
      .onChange(of: geometry.size.width) { _, width in
        adaptColumns(to: width)
      }
      .onChange(of: selection) { _, item in
        // Each destination is its own root, so a drill-down does not survive a
        // jump to a different category.
        path = NavigationPath()
        guard let item else { return }
        consumeLaunchArtist()
        store.selectedTab = item.tab
        if case let .search(segment) = item {
          store.searchSegment = segment
        }
      }
      .onChange(of: store.searchSegment) { _, segment in
        if store.selectedTab == .search { selection = .search(segment) }
      }
      .onChange(of: store.selectedTab) { _, tab in
        syncSelection(to: tab)
      }
      .onChange(of: store.libraryLaunchHierarchy) { _, _ in
        consumeLaunchHierarchy()
      }
      .onChange(of: store.libraryLaunchArtist) { _, _ in
        consumeLaunchArtist()
      }
    }
  }

  /// Older iPadOS releases can lose the split view's reveal control when a
  /// category root fills the detail column. Only add the fallback at the root
  /// so it cannot replace a drilled-in page's Back button.
  @ToolbarContentBuilder
  private var sidebarReveal: some ToolbarContent {
    if columnVisibility == .detailOnly, path.isEmpty {
      ToolbarItem(placement: .topBarLeading) {
        Button {
          withAnimation(Motion.sheet) {
            columnVisibility = .all
          }
        } label: {
          Image(systemName: "sidebar.left")
        }
        .tint(Palette.primary)
        .accessibilityLabel("Show Sidebar")
      }
    }
  }

  private var queueInspectorPresented: Binding<Bool> {
    Binding(
      get: { store.showQueue },
      set: { store.showQueue = $0 }
    )
  }

  private func adaptColumns(to width: CGFloat) {
    columnVisibility = RegularShellLayout.prefersPersistentSidebar(containerWidth: width)
      ? .all
      : .detailOnly
  }

  private var sidebar: some View {
    List(selection: $selection) {
      ForEach(SidebarSection.all(library: store.library)) { section in
        if let title = section.title {
          Section(title) { rows(section) }
        } else {
          Section { rows(section) }
        }
      }
    }
    .listStyle(.sidebar)
    .scrollContentBackground(.hidden)
    .background(Palette.background)
    .navigationTitle("House Remote")
    .safeAreaInset(edge: .bottom, spacing: 0) {
      miniPlayer
    }
  }

  private func rows(_ section: SidebarSection) -> some View {
    ForEach(section.rows) { row in
      Label(row.title, systemImage: row.symbol)
        .foregroundStyle(Palette.primary)
        .tag(row.item)
    }
  }

  @ViewBuilder
  private var detail: some View {
    switch selection {
    case .nowPlaying:
      RegularNowPlayingView()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("now-playing-screen")
    case .rooms:
      RegularRoomsView()
    case .history:
      HistoryView()
    case .library:
      if let entry = libraryEntry {
        RegularBrowseView(
          hierarchy: entry.hierarchy,
          title: entry.title,
          openChild: entry.openChild,
          path: $path
        )
        .id(entry.id)
      }
    case let .search(segment):
      VStack(spacing: 0) {
        if segment == .camera || !store.aiResults.isEmpty {
          SearchSegmentPicker(selection: Binding(
            get: { segment },
            set: { selection = .search($0) }
          ))
        }
        switch segment {
        case .ai: AISearchView(regularWidth: true)
        case .camera: CameraSearchView(regularWidth: true)
        }
      }
      .background(Palette.background)
      .navigationTitle(segment == .ai ? "Search" : "Cover Camera")
    case .settings:
      SettingsList()
    case .none:
      ContentUnavailableView("House Remote", systemImage: "hifispeaker.2")
        .background(Palette.background)
    }
  }

  /// A recorded custom action can name a hierarchy that has no sidebar row, so
  /// an unknown id still resolves to something openable.
  private var libraryEntry: LibraryEntry? {
    guard case let .library(id)? = selection else { return nil }
    return store.library.first { $0.id == id }
      ?? LibraryEntry(id: id, title: id, symbol: "music.note", hierarchy: id)
  }

  private func syncSelection(to tab: AppTab) {
    guard store.libraryLaunchArtist == nil else { return }
    guard let next = SidebarItem.selection(
      for: tab,
      current: selection,
      library: store.library,
      searchSegment: store.searchSegment,
      pendingLibraryHierarchy: store.libraryLaunchHierarchy
    ) else { return }
    selection = next
  }

  private func consumeLaunchHierarchy() {
    guard let hierarchy = store.libraryLaunchHierarchy else { return }
    selection = .library(LibraryEntry.forLaunchHierarchy(hierarchy, in: store.library).id)
    store.libraryLaunchHierarchy = nil
  }

  private func consumeLaunchArtist() {
    guard let artist = store.libraryLaunchArtist else { return }
    let artists = SidebarItem.libraryRow(forHierarchy: "artists", in: store.library)
    // Changing selection clears the old stack. Let that change finish before
    // pushing the artist, including when the split view has just appeared.
    guard selection == artists else {
      selection = artists
      return
    }
    path = NavigationPath([artist])
    store.libraryLaunchArtist = nil
  }

  private var miniPlayer: some View {
    VStack(spacing: 0) {
      Divider()
        .background(Palette.hairline)
      HStack(spacing: 10) {
        Button {
          selection = .nowPlaying
        } label: {
          HStack(spacing: 10) {
            CoverArt(
              title: store.currentTrack?.album ?? "empty",
              image: store.imageData(for: store.currentTrack?.imageKey),
              corner: 6
            )
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
              Text(store.currentTrack?.title ?? "Nothing playing")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.primary)
                .lineLimit(1)
              Text(store.selectedZone.name)
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(.plain)

        Button {
          store.togglePlay()
        } label: {
          Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
            .font(.footnote)
            .frame(width: 30, height: 30)
            .background(Palette.accent)
            .foregroundStyle(Palette.onAccent)
            .clipShape(Circle())
        }
        .buttonStyle(.plain)

        Button {
          store.showVolume = true
        } label: {
          Image(systemName: "speaker.wave.2.fill")
            .font(.footnote)
            .foregroundStyle(Palette.primary)
            .frame(width: 30, height: 30)
            .background(Palette.surface)
            .clipShape(Circle())
            .overlay { Circle().stroke(Palette.hairline, lineWidth: 1) }
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
    }
    .background(Palette.surface)
  }
}
