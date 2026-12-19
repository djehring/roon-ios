import SwiftUI

struct RegularBrowseView: View {
  @Environment(MockStore.self) private var store
  let hierarchy: String
  var itemKey: String?
  var title: String
  var input: String?
  var openChild: String?
  var artist: ArtistDiscography?
  @Binding var path: NavigationPath

  @State private var page = BrowsePage(title: "", items: [])
  @State private var loading = true
  @State private var prompt = ""
  @State private var jump: Character?
  @State private var actionPicker: BrowseActionPicker?

  private static let indexedTitles = [
    "Albums", "Artists", "Composers", "My Live Radio", "Playlists", "Tags", "Radios",
  ]

  private var presentation: BrowsePage.Presentation {
    page.presentation(hierarchy: hierarchy, itemKey: itemKey, openChild: openChild)
  }

  private var columns: [GridItem] {
    switch presentation {
    case .people:
      [GridItem(.adaptive(minimum: 300), spacing: 28)]
    case .library:
      [GridItem(.adaptive(minimum: 206, maximum: 280), spacing: 22)]
    case .explore, .genres, .media:
      [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 22, alignment: .topLeading)]
    }
  }

  var body: some View {
    ZStack(alignment: .trailing) {
      Group {
        if loading {
          ProgressView()
            .tint(Palette.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = page.errorMessage {
          ContentUnavailableView {
            Label("Couldn't load", systemImage: "exclamationmark.circle")
          } description: {
            Text(message)
          } actions: {
            Button("Try Again") { Task { await reload() } }
          }
        } else if page.items.isEmpty {
          ContentUnavailableView(
            "Nothing here",
            systemImage: "music.note",
            description: Text("Try another category.")
          )
        } else {
          ScrollViewReader { proxy in
            let catalog = page.items.filter { !$0.isPrompt }
            ScrollView {
              VStack(spacing: 24) {
                ForEach(page.items.filter(\.isPrompt)) { child in
                  searchField(child)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: presentation == .people ? 0 : 28) {
                  ForEach(catalog) { child in
                    cell(child)
                      .id(child.id)
                      .popover(item: Binding(
                        get: { actionPicker?.id == child.id ? actionPicker : nil },
                        set: { actionPicker = $0 }
                      )) { selection in
                        BrowseActionsPopover(selection: selection) {
                          playFromTrack(selection.child)
                        } run: { action in
                          run(action, title: action.title)
                        }
                        .presentationCompactAdaptation(.popover)
                      }
                  }
                }
              }
              .padding(28)
              .padding(.trailing, showsIndex ? 18 : 0)
            }
            .onChange(of: jump) { _, letter in
              guard let letter else { return }
              if let target = LibraryIndex.jumpTarget(for: letter, in: catalog) {
                withAnimation(Motion.sheet) {
                  proxy.scrollTo(target, anchor: .top)
                }
              }
              jump = nil
            }
          }
        }
      }

      if showsIndex, !page.items.isEmpty {
        indexBar
      }
    }
    .background(Palette.background)
    .navigationTitle(page.title.isEmpty ? title : page.title)
    .task(id: "\(hierarchy)|\(itemKey ?? "")|\(input ?? "")|\(openChild ?? "")|\(artist?.token.uuidString ?? "")") {
      await reload()
    }
    .safeAreaInset(edge: .top) {
      if let source = page.musicSource {
        // Full width, and kept out of the nav bar: a default `.background` extends up through
        // the safe area and paints over the large title.
        CreateCinemaFromMusicButton(path: source, title: page.title)
          .padding(12)
          .frame(maxWidth: .infinity)
          .background(Palette.background, ignoresSafeAreaEdges: [])
      }
    }
    .safeAreaInset(edge: .bottom) {
      if store.isRecordingAction {
        recordingBar
      }
    }
  }

  private var showsIndex: Bool {
    Self.indexedTitles.contains(page.title.isEmpty ? title : page.title)
  }

  @ViewBuilder
  private func cell(_ child: BrowseNode) -> some View {
    if child.hint == "action" {
      Button {
        run(child, title: child.title)
      } label: {
        coverLabel(child, playIndicator: true)
      }
      .buttonStyle(.plain)
    } else if child.hint == "action_list" {
      Button { openActionList(child) } label: {
        coverLabel(child)
      }
      .buttonStyle(.plain)
      .contextMenu {
        if !tracksFrom(child).isEmpty {
          Button("Play From Here") { playFromTrack(child) }
        }
        Button("Actions…") { openActionList(child) }
      }
    } else if child.itemKey != nil, isPlaylistContents {
      Button {
        playFromTrack(child)
      } label: {
        coverLabel(child, playIndicator: true)
      }
      .buttonStyle(.plain)
      .contextMenu {
        Button("Play From Here") { playFromTrack(child) }
        Button("Play This Track") { run(child, title: "Play Now") }
        Button("Play Next") { run(child, title: "Play Next") }
        Button("Add to End") { run(child, title: "Queue") }
        NavigationLink(value: child) {
          Text("Open")
        }
      }
    } else if child.itemKey != nil, child.hint != "action_list" {
      NavigationLink(value: child) {
        coverLabel(child)
      }
      .buttonStyle(.plain)
      .contextMenu {
        ForEach(child.actions, id: \.self) { action in
          Button(action) { run(child, title: action) }
        }
      }
    } else {
      Button {
        if let action = child.actions.first {
          run(child, title: action)
        }
      } label: {
        coverLabel(child, playIndicator: !child.actions.isEmpty)
      }
      .buttonStyle(.plain)
      .disabled(child.actions.isEmpty)
      .contextMenu {
        ForEach(child.actions, id: \.self) { action in
          Button(action) { run(child, title: action) }
        }
      }
    }
  }

  @ViewBuilder
  private func coverLabel(_ child: BrowseNode, playIndicator: Bool = false) -> some View {
    let content = Group {
      if presentation == .people {
        personRow(child)
      } else {
        coverCard(child, playIndicator: playIndicator)
      }
    }
    .contentShape(Rectangle())
    .hoverEffect(.lift)

    if let itemKey = child.itemKey {
      content.draggable(
        LibraryDragItem(
          hierarchy: child.hierarchy ?? hierarchy,
          itemKey: itemKey,
          title: child.title,
          hint: child.hint
        )
      )
    } else {
      content
    }
  }

  private func personRow(_ child: BrowseNode) -> some View {
    HStack(spacing: 16) {
      BrowseArtwork(item: child, presentation: .people, thumbnail: true)
        .frame(width: 60, height: 60)
      details(child)
      Spacer(minLength: 0)
      Image(systemName: "chevron.forward")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Palette.tertiary)
        .accessibilityHidden(true)
    }
    .padding(.vertical, 14)
    .overlay(alignment: .bottom) {
      Palette.hairline.frame(height: 1).padding(.leading, 76)
    }
  }

  private func coverCard(_ child: BrowseNode, playIndicator: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      BrowseArtwork(
        item: child,
        presentation: presentation,
        fallbackImageKey: page.fallbackImageKey(hierarchy: hierarchy, itemKey: itemKey)
      )
        .aspectRatio(presentation == .library ? 4 / 3 : 1, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) {
          if playIndicator && !(presentation == .genres && child.isPlayGenre) {
            Image(systemName: "play.fill")
              .font(.caption.weight(.bold))
              .frame(width: 34, height: 34)
              .background(Palette.accent)
              .foregroundStyle(Palette.onAccent)
              .clipShape(Circle())
              .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
              .padding(10)
          }
        }

      details(child)
    }
  }

  private func details(_ child: BrowseNode) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(child.listedTitle)
        .font(.headline)
        .foregroundStyle(Palette.primary)
        .lineLimit(2)
      if !child.listedSubtitle.isEmpty {
        Text(child.listedSubtitle)
          .font(.subheadline)
          .foregroundStyle(Palette.secondary)
          .lineLimit(2)
      }
    }
    .multilineTextAlignment(.leading)
  }

  private func searchField(_ child: BrowseNode) -> some View {
    let isEmpty = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return HStack(spacing: 12) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(Palette.secondary)
        .accessibilityHidden(true)
      TextField(child.title, text: $prompt)
        .textFieldStyle(.plain)
        .textInputAutocapitalization(.never)
        .submitLabel(.search)
        .onSubmit { submitSearch(child) }
      Button(child.actions.first ?? "Search") { submitSearch(child) }
        .buttonStyle(.borderedProminent)
        .tint(Palette.accent)
        .foregroundStyle(isEmpty ? Palette.secondary : Palette.onAccent)
        .disabled(isEmpty)
    }
    .padding(.leading, 16)
    .padding(8)
    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    .overlay {
      RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.hairline)
    }
  }

  private var isPlaylistContents: Bool {
    hierarchy == "playlists" && itemKey != nil
  }

  private func submitSearch(_ child: BrowseNode) {
    guard let query = BrowseSearch.submitted(
      hierarchy: hierarchy,
      child: child,
      prompt: prompt
    ) else { return }
    path.append(query)
  }

  private func playFromTrack(_ child: BrowseNode) {
    let tracks = tracksFrom(child)
    guard !tracks.isEmpty else { return }
    if store.isRecordingAction {
      store.recordBrowseStep(hierarchy: hierarchy, title: child.title)
      store.finishRecording(actionTitle: "Play From Here", actionIndex: 0)
      return
    }
    store.playLibraryTracks(tracks, hierarchy: hierarchy)
  }

  private func tracksFrom(_ child: BrowseNode) -> [BrowseNode] {
    page.tracksFrom(child, hierarchy: hierarchy, parentKey: itemKey)
  }

  private func openActionList(_ child: BrowseNode) {
    guard let key = child.itemKey else { return }
    Task {
      let actions = await store.loadItemActions(hierarchy: hierarchy, itemKey: key)
      actionPicker = BrowseActionPicker(child: child, actions: actions, tracks: tracksFrom(child))
    }
  }

  private func run(_ child: BrowseNode, title: String) {
    guard let key = child.itemKey else { return }
    if store.isRecordingAction {
      store.recordBrowseStep(hierarchy: hierarchy, title: child.title)
      let index = child.actions.firstIndex(of: title) ?? 0
      store.finishRecording(actionTitle: title, actionIndex: index)
      return
    }
    store.runBrowseAction(
      hierarchy: hierarchy,
      itemKey: key,
      title: title,
      hint: child.hint
    )
  }

  private var indexBar: some View {
    VStack(spacing: 1) {
      ForEach(LibraryIndex.letters, id: \.self) { letter in
        Button {
          jump = letter
        } label: {
          Text(String(letter))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .frame(width: 22, height: 17)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.vertical, 6)
    .background(Palette.surface.opacity(0.86))
    .clipShape(Capsule())
    .padding(.trailing, 6)
  }

  private var recordingBar: some View {
    HStack {
      Button("Cancel") { store.cancelRecording() }
      Spacer()
      Label("Recording", systemImage: "record.circle")
        .font(.caption.weight(.semibold))
        .foregroundStyle(Palette.accent)
      Text(store.recordingPath.joined(separator: " › "))
        .font(.caption)
        .foregroundStyle(Palette.secondary)
        .lineLimit(1)
    }
    .padding()
    .background(Palette.surface)
  }

  private func reload() async {
    loading = true
    defer { loading = false }
    if let artist {
      page = await store.loadArtistDiscography(artist)
      return
    }
    if store.isRecordingAction {
      store.recordBrowseStep(hierarchy: hierarchy, title: title)
    }
    page = await store.loadLibrary(
      hierarchy: hierarchy,
      itemKey: itemKey,
      input: input,
      childTitled: openChild
    )
  }
}
