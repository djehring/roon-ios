import AppIntents
import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SearchTabView: View {
  @Environment(MockStore.self) private var store

  var body: some View {
    @Bindable var store = store
    NavigationStack {
      VStack(spacing: 0) {
        if store.searchSegment == .camera || !store.aiResults.isEmpty {
          SearchSegmentPicker(selection: $store.searchSegment)
        }
        Group {
          switch store.searchSegment {
          case .ai: AISearchView()
          case .camera: CameraSearchView()
          }
        }
      }
      .background(Palette.background)
      .navigationTitle(store.searchSegment == .camera ? "Cover Camera" : "Search")
      .navigationBarTitleDisplayMode(.inline)
    }
  }
}

/// Switches Search between AI and the cover camera (photo search). Both
/// layouts show it, so photo search stays one tap from AI Search on the iPhone
/// and on the unfolded iPhone Duo or iPad, where the sidebar is often hidden.
struct SearchSegmentPicker: View {
  @Binding var selection: SearchSegment

  var body: some View {
    Picker("Search", selection: $selection) {
      Text("Search").tag(SearchSegment.ai)
      Text("Camera").tag(SearchSegment.camera)
    }
    .pickerStyle(.segmented)
    .padding(16)
    .accessibilityIdentifier("search-segment")
  }
}

struct LegacyAISearchView: View {
  var regularWidth = false

  @Environment(MockStore.self) private var store
  @State private var recorder = VoiceRecorder()
  @State private var selectedResultID: SuggestedTrack.ID?
  @AppStorage("showsPlayInRoomSiriTip") private var showsSiriTip = true
  @FocusState private var queryFocused: Bool

  var body: some View {
    Group {
      if regularWidth {
        GeometryReader { geometry in
          let mode = AISearchLayout.mode(
            containerWidth: geometry.size.width,
            hasResults: !store.aiResults.isEmpty
          )
          HStack(spacing: 0) {
            searchContent(mode: mode)
              .frame(
                width: AISearchLayout.queryWidth(
                  containerWidth: geometry.size.width,
                  mode: mode
                )
              )
            if mode == .split {
              Divider()
                .background(Palette.hairline)
              resultDetail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
          .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: mode == .split ? .topLeading : .top
          )
          .animation(Motion.sheet, value: mode)
        }
      } else {
        searchContent(mode: .single)
      }
    }
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { queryFocused = false }
      }
    }
    .onChange(of: store.aiResults.map(\.id)) { _, ids in
      selectedResultID = SearchSelection.resolved(
        current: selectedResultID,
        available: ids
      )
    }
  }

  private func searchContent(mode: AISearchLayout) -> some View {
    @Bindable var store = store
    // A row only selects something when a detail pane is there to show it.
    let selects = mode == .split
    return VStack(spacing: 12) {
      SiriTipView(intent: PlayInRoomIntent(), isVisible: $showsSiriTip)
        .padding(.horizontal, 16)
      HStack {
        TextField("What would you like to listen to?", text: $store.aiQuery)
          .textFieldStyle(.plain)
          .padding(12)
          .background(Palette.surface)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .focused($queryFocused)
          .submitLabel(.search)
          .onSubmit { search() }
        Button {
          queryFocused = false
          Task { await toggleVoice() }
        } label: {
          Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
            .frame(width: 44, height: 44)
            .background(Palette.surface)
            .clipShape(Circle())
            .foregroundStyle(recorder.isRecording ? Color.red : Palette.primary)
        }
        .disabled(recorder.isChanging)
        .accessibilityLabel(recorder.isRecording ? "Stop voice search recording" : "Record voice search")
        Button("Go") {
          search()
        }
        .foregroundStyle(Palette.accent)
        .padding(.trailing, 4)
        .disabled(!store.canSubmitAISearch)
      }
      .padding(.horizontal, 16)

      if let error = store.aiError {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.red.opacity(0.85))
          .padding(.horizontal, 16)
      }

      if !store.aiLoading, !store.aiResults.isEmpty {
        Button("Play selected tracks") {
          queryFocused = false
          store.playAIResults()
        }
        .buttonStyle(GoldFillButton())
        .padding(.horizontal, 16)
        .disabled(store.aiResults.allSatisfy { $0.error != nil })
        CreateTimeCapsuleButton()
          .padding(.horizontal, 16)
      }

      if store.aiLoading {
        Spacer()
        ProgressView().tint(Palette.accent)
        Spacer()
      } else if store.aiResults.isEmpty {
        emptyPrompt
      } else {
        List {
          ForEach($store.aiResults) { $track in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: "line.3.horizontal")
                .foregroundStyle(Palette.tertiary)
              VStack(alignment: .leading, spacing: 4) {
                Text(track.listedTitle)
                Text("\(track.listedArtist)  ·  \(track.listedAlbum)")
                  .font(.footnote)
                  .foregroundStyle(Palette.secondary)
                if track.corrected {
                  Label("Album was corrected", systemImage: "sparkle")
                    .font(.caption)
                    .foregroundStyle(Palette.accent)
                }
                if let error = track.error {
                  Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red.opacity(0.8))
                }
              }
              Spacer(minLength: 0)
              if selects, track.id == resolvedResultID {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(Palette.accent)
              }
            }
            .contentShape(Rectangle())
            .onTapGesture {
              if selects {
                selectedResultID = track.id
              }
            }
            .listRowBackground(
              selects && track.id == resolvedResultID
                ? Palette.accent.opacity(0.12)
                : Palette.surface
            )
          }
          .onDelete { store.aiResults.remove(atOffsets: $0) }
          .onMove { store.aiResults.move(fromOffsets: $0, toOffset: $1) }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
      }
    }
  }

  private var emptyPrompt: some View {
    ContentUnavailableView(
      "Ask for some music",
      systemImage: "sparkles",
      description: Text("Describe a mood, artist, era, or anything else you want to hear.")
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder
  private var resultDetail: some View {
    if let track = store.aiResults.first(where: { $0.id == resolvedResultID }) {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          CoverArt(title: track.album, corner: 18)
            .frame(maxWidth: 320)
            .aspectRatio(1, contentMode: .fit)
            .shadow(color: .black.opacity(0.28), radius: 24, y: 12)

          VStack(alignment: .leading, spacing: 8) {
            Text(track.listedTitle)
              .font(.largeTitle.bold())
            Text(track.listedArtist)
              .font(.title2)
              .foregroundStyle(Palette.secondary)
            Text(track.listedAlbum)
              .font(.title3)
              .foregroundStyle(Palette.tertiary)
          }

          if track.corrected {
            Label("Album was corrected", systemImage: "sparkles")
              .foregroundStyle(Palette.accent)
          }
          if let error = track.error {
            Label(error, systemImage: "exclamationmark.circle")
              .foregroundStyle(.red.opacity(0.85))
          } else {
            Label("Included in the play selection", systemImage: "checkmark.circle")
              .foregroundStyle(Palette.secondary)
          }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(36)
      }
    } else {
      emptyPrompt
    }
  }

  private var resolvedResultID: SuggestedTrack.ID? {
    SearchSelection.resolved(
      current: selectedResultID,
      available: store.aiResults.map(\.id)
    )
  }

  private func search() {
    queryFocused = false
    store.runAISearch()
  }

  private func toggleVoice() async {
    do {
      if let data = try await recorder.toggle() {
        store.transcribeAI(audio: data)
      }
    } catch {
      store.aiError = error.localizedDescription
    }
  }
}

@MainActor
@Observable
final class VoiceRecorder {
  var isRecording = false
  var isChanging = false
  private var fileURL: URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("roon-ai.m4a")
  }

  func toggle() async throws -> Data? {
    guard !isChanging else { return nil }
    isChanging = true
    defer { isChanging = false }
    if isRecording {
      defer {
        isRecording = false
        HardwareVolumeBridge.shared.setActive(true)
        NowPlayingBridge.shared.publish()
      }
      return try await AudioSessionController.shared.stopRecording()
    }
    let granted = await AVAudioApplication.requestRecordPermission()
    guard granted else {
      throw RoonAPIError.httpStatus(403, "Microphone permission is off.")
    }
    try Task.checkCancellation()
    HardwareVolumeBridge.shared.setActive(false)
    do {
      try await AudioSessionController.shared.startRecording(to: fileURL)
      if Task.isCancelled {
        _ = try? await AudioSessionController.shared.stopRecording()
        throw CancellationError()
      }
      isRecording = true
      return nil
    } catch {
      HardwareVolumeBridge.shared.setActive(true)
      NowPlayingBridge.shared.publish()
      throw error
    }
  }
}

struct CameraSearchView: View {
  var regularWidth = false

  @Environment(MockStore.self) private var store
  @State private var pickerItem: PhotosPickerItem?
  @State private var showSourcePicker = false
  @State private var showCamera = false
  @State private var showLibrary = false
  @State private var pickedImage: Data?
  @FocusState private var hintFocused: Bool

  var body: some View {
    Group {
      if regularWidth {
        HStack(spacing: 0) {
          ScrollView {
            capturePanel
              .frame(maxWidth: 520)
              .padding(32)
          }
          .frame(maxWidth: .infinity)

          Divider()
            .background(Palette.hairline)

          ScrollView {
            resultsPanel
              .frame(maxWidth: 520)
              .padding(32)
          }
          .frame(maxWidth: .infinity)
        }
      } else {
        ScrollView {
          VStack(spacing: 20) {
            capturePanel
            if !store.recognizedAlbums.isEmpty {
              resultsPanel
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 24)
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .confirmationDialog("Cover image", isPresented: $showSourcePicker, titleVisibility: .visible) {
      Button("Take photo") { showCamera = true }
      Button("Choose from library") { showLibrary = true }
      Button("Cancel", role: .cancel) {}
    }
    .photosPicker(isPresented: $showLibrary, selection: $pickerItem, matching: .images)
    .onChange(of: pickerItem) { _, item in
      guard let item else { return }
      hintFocused = false
      Task { await loadPickedImage(item) }
    }
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { hintFocused = false }
      }
    }
    .fullScreenCover(isPresented: $showCamera) {
      Group {
        if CoverCameraViewController.camera != nil {
          CoverCameraCapture { data in applyPickedImage(data) }
        } else {
          // No camera, as in the Simulator: fall back to the photo library.
          CameraPicker { data in applyPickedImage(data) }
        }
      }
      .ignoresSafeArea()
    }
  }

  private var capturePanel: some View {
    @Bindable var store = store
    return VStack(spacing: 18) {
      Button {
        hintFocused = false
        showSourcePicker = true
      } label: {
        ZStack {
          RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Palette.surface)
          if let pickedImage, let photo = UIImage(data: pickedImage) {
            // Fit, not fill: a camera photo is rarely square, and filling
            // spills it past the panel. Fitting also shows the whole frame
            // the recognizer will read.
            Image(uiImage: photo)
              .resizable()
              .scaledToFit()
              .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .stroke(Palette.hairline, lineWidth: 1)
              }
              .padding(28)
          } else {
            VStack(spacing: 12) {
              Image(systemName: "camera.fill")
                .font(.system(size: regularWidth ? 46 : 34))
                .foregroundStyle(Palette.accent)
              Text("Take or choose a cover")
                .font(regularWidth ? .title3 : .body)
                .foregroundStyle(Palette.secondary)
            }
          }
        }
        .aspectRatio(regularWidth ? 1 : nil, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .frame(height: regularWidth ? nil : 220)
      }
      .buttonStyle(.plain)

      TextField("Album description (optional)", text: $store.cameraHint)
        .padding(14)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .focused($hintFocused)
        .submitLabel(.done)
        .onSubmit { hintFocused = false }

      if let error = store.aiError, store.searchSegment == .camera {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.red.opacity(0.85))
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if store.recognizedAlbums.isEmpty {
        Button {
          hintFocused = false
          store.recognizeAlbum(
            image: pickedImage,
            mimeType: pickedImage == nil ? nil : "image/jpeg"
          )
        } label: {
          if store.recognizeLoading {
            HStack(spacing: 10) {
              ProgressView()
                .progressViewStyle(.circular)
                .tint(Palette.onAccent)
              Text("Recognising…")
            }
          } else {
            Text("Recognize album")
          }
        }
        .buttonStyle(GoldFillButton())
        .disabled(
          store.recognizeLoading || (pickedImage == nil && store.cameraHint.isEmpty)
        )

        if store.recognizeLoading {
          Text("Reading the cover and searching your library. This can take a moment.")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
      } else {
        Button("Search again") {
          resetSearch()
        }
        .foregroundStyle(Palette.accent)
      }
    }
  }

  @ViewBuilder
  private var resultsPanel: some View {
    if store.recognizeLoading {
      VStack(spacing: 14) {
        ProgressView()
          .tint(Palette.accent)
        Text("Recognising the cover…")
          .foregroundStyle(Palette.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 420)
    } else if store.recognizedAlbums.isEmpty {
      ContentUnavailableView(
        "Recognized albums",
        systemImage: "opticaldisc",
        description: Text("Matches from your library will appear here.")
      )
      .frame(minHeight: 420)
    } else {
      LazyVStack(alignment: .leading, spacing: 14) {
        Text("Recognized albums")
          .font(.title2.bold())
          .frame(maxWidth: .infinity, alignment: .leading)

        ForEach(store.recognizedAlbums) { album in
          Button {
            hintFocused = false
            store.playRecognized(album)
          } label: {
            if regularWidth {
              VStack(alignment: .leading, spacing: 12) {
                CoverArt(
                  title: album.title,
                  image: store.imageData(
                    for: album.imageKey,
                    pixels: ArtworkCache.gridPixels
                  ),
                  corner: 10
                )
                .aspectRatio(1, contentMode: .fit)

                HStack(alignment: .top) {
                  albumText(album)
                  Spacer(minLength: 8)
                  Image(systemName: "play.circle.fill")
                    .foregroundStyle(Palette.accent)
                    .font(.title2)
                }
              }
            } else {
              HStack(spacing: 14) {
                CoverArt(
                  title: album.title,
                  image: store.imageData(for: album.imageKey),
                  corner: 8
                )
                .frame(width: 52, height: 52)
                albumText(album)
                Spacer()
                Image(systemName: "play.circle.fill")
                  .foregroundStyle(Palette.accent)
                  .font(.title2)
              }
            }
          }
          .padding(12)
          .background(Palette.surface)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func albumText(_ album: BrowseNode) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(album.listedTitle)
        .font(.headline)
        .foregroundStyle(Palette.primary)
      Text(album.listedSubtitle)
        .font(.subheadline)
        .foregroundStyle(Palette.secondary)
    }
  }

  private func resetSearch() {
    hintFocused = false
    store.hasPhoto = false
    store.recognizedAlbums = []
    pickedImage = nil
    pickerItem = nil
  }

  private func loadPickedImage(_ item: PhotosPickerItem) async {
    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil {
      applyPickedImage(jpegData(from: data))
      return
    }
    if let transfer = try? await item.loadTransferable(type: PickedImageData.self) {
      applyPickedImage(transfer.data)
      return
    }
    store.aiError = "Couldn’t read that photo. Try another image."
  }

  private func applyPickedImage(_ data: Data) {
    hintFocused = false
    pickedImage = data
    store.hasPhoto = true
    store.aiError = nil
    store.recognizeAlbum(image: data, mimeType: "image/jpeg")
  }

  private func jpegData(from data: Data) -> Data {
    guard let image = UIImage(data: data) else { return data }
    return image.jpegData(compressionQuality: 0.85) ?? data
  }
}

private struct PickedImageData: Transferable {
  let data: Data

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(importedContentType: .image) { data in
      let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
      return PickedImageData(data: jpeg)
    }
  }
}

struct TrackStoryView: View {
  @Environment(MockStore.self) private var store

  var body: some View {
    if let track = store.currentTrack {
      TrackStoryContent(track: track)
        .id(track.id)
    } else {
      ContentUnavailableView(
        "Nothing playing",
        systemImage: "text.book.closed",
        description: Text("Start a track to read its story.")
      )
    }
  }
}

private struct TrackStoryContent: View {
  let track: Track
  @Environment(MockStore.self) private var store
  @Environment(\.horizontalSizeClass) private var hSize
  @State private var result: Result<TrackStoryPayload, Error>?

  var body: some View {
    ScrollView {
      switch result {
      case nil:
        StoryLoadingView(title: track.title, artist: track.artist)
      case .failure(let error):
        ContentUnavailableView(
          "Story unavailable",
          systemImage: "text.book.closed",
          description: Text(error.localizedDescription)
        )
      case .success(let story) where !story.content.isEmpty:
        VStack(alignment: .leading, spacing: 18) {
          if hSize == .regular {
            CoverArt(
              title: track.album,
              image: store.imageData(for: track.imageKey, pixels: ArtworkCache.gridPixels),
              corner: 12
            )
            .frame(width: 132, height: 132)
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
          }
          Text("\(track.artist) — \(track.title)")
            .font(.system(size: Layout.storyTitleSize(hSize), weight: .semibold))
          Text(story.title)
            .font(hSize == .regular ? .title3 : .headline)
            .foregroundStyle(Palette.accent)
          StoryMarkdown(source: story.content)
        }
        .padding(.horizontal, hSize == .regular ? 40 : 20)
        .padding(.top, hSize == .regular ? 28 : 20)
        .padding(.bottom, 40)
        // Prose is held to a readable measure and centred, so a full-screen
        // story on a landscape iPad does not run line-for-line across 1300pt.
        .frame(maxWidth: Layout.readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
      case .success:
        ContentUnavailableView(
          "No story yet",
          systemImage: "text.book.closed",
          description: Text("Add your OpenAI API key in the web Settings.")
        )
      }
    }
    .defaultScrollAnchor(result == nil ? .center : .top, for: .alignment)
    .scrollBounceBehavior(.basedOnSize)
    .task {
      do {
        let story = try await store.loadTrackStory(for: track)
        if !Task.isCancelled { result = .success(story) }
      } catch {
        if !Task.isCancelled { result = .failure(error) }
      }
    }
  }
}

private struct StoryLoadingView: View {
  let title: String
  let artist: String

  var body: some View {
    VStack(spacing: 18) {
      VinylActivityIndicator()
      VStack(spacing: 6) {
        Text(title).font(.title2.weight(.semibold))
        if !artist.isEmpty {
          Text(artist).font(.subheadline).foregroundStyle(Palette.secondary)
        }
      }
      Text("Preparing the story…")
        .font(.footnote).foregroundStyle(Palette.secondary)
        .accessibilityIdentifier("story-loading")
    }
    .multilineTextAlignment(.center)
    .padding(24)
    .frame(maxWidth: Layout.readingWidth)
    .frame(maxWidth: .infinity)
  }
}

#Preview("Preparing a story") {
  StoryLoadingView(title: "So What", artist: "Miles Davis")
    .frame(maxHeight: .infinity)
    .background(Palette.background)
}

private struct StoryMarkdown: View {
  let source: String

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ForEach(Array(Self.blocks(from: source).enumerated()), id: \.offset) { _, block in
        switch block {
        case let .heading(text):
          Text(Self.inline(text))
            .font(.headline)
            .foregroundStyle(Palette.primary)
            .padding(.top, 4)
        case let .paragraph(text):
          Text(Self.inline(text))
            .foregroundStyle(Palette.secondary)
            .tint(Palette.accent)
            .lineSpacing(5)
        case let .bullet(text):
          HStack(alignment: .top, spacing: 10) {
            Text("•")
              .foregroundStyle(Palette.accent)
            Text(Self.inline(text))
              .foregroundStyle(Palette.secondary)
              .tint(Palette.accent)
              .lineSpacing(4)
          }
        }
      }
    }
  }

  private enum Block {
    case heading(String)
    case paragraph(String)
    case bullet(String)
  }

  private static func inline(_ raw: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace
    )
    return (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
  }

  private static func blocks(from source: String) -> [Block] {
    var blocks: [Block] = []
    var paragraph: [String] = []
    var bullet: String?

    func flushParagraph() {
      let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      paragraph = []
      guard !text.isEmpty else { return }
      if isHeading(text) {
        blocks.append(.heading(stripHeadingMarks(text)))
      } else {
        blocks.append(.paragraph(text))
      }
    }

    func flushBullet() {
      if let bullet {
        blocks.append(.bullet(bullet.trimmingCharacters(in: .whitespacesAndNewlines)))
      }
      bullet = nil
    }

    for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty {
        flushBullet()
        flushParagraph()
        continue
      }
      if trimmed.hasPrefix("#") {
        flushBullet()
        flushParagraph()
        blocks.append(.heading(stripHeadingMarks(trimmed)))
        continue
      }
      if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
        flushBullet()
        flushParagraph()
        bullet = String(trimmed.dropFirst(2))
        continue
      }
      if bullet != nil {
        bullet = "\(bullet ?? "")\n\(trimmed)"
        continue
      }
      paragraph.append(trimmed)
    }
    flushBullet()
    flushParagraph()
    return blocks
  }

  private static func isHeading(_ text: String) -> Bool {
    let lines = text.split(whereSeparator: \.isNewline)
    guard lines.count == 1 else { return false }
    let line = String(lines[0])
    if line.hasPrefix("#") { return true }
    guard line.hasPrefix("**"), line.count > 4 else { return false }
    return line.hasSuffix("**") || line.hasSuffix(":**")
  }

  private static func stripHeadingMarks(_ text: String) -> String {
    var line = text.trimmingCharacters(in: .whitespaces)
    while line.hasPrefix("#") { line.removeFirst() }
    line = line.trimmingCharacters(in: .whitespaces)
    if line.hasSuffix(":") { line.removeLast() }
    line = line.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("**"), line.hasSuffix("**"), line.count > 4 {
      line = String(line.dropFirst(2).dropLast(2))
    }
    return line
  }
}

/// Takes a cover photo with AVFoundation rather than `UIImagePickerController`.
///
/// The system picker tags each photo from the device's portrait orientation.
/// On the unfolded iPhone Duo that is not the camera's orientation, so covers
/// came back sideways or upside down. `RotationCoordinator` reports, for this
/// camera, the rotation that keeps the horizon level however the device is
/// held or folded, and the preview and the photo both follow it.
private struct CoverCameraCapture: UIViewControllerRepresentable {
  var onImage: (Data) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeUIViewController(context: Context) -> CoverCameraViewController {
    CoverCameraViewController(onImage: onImage, onClose: { dismiss() })
  }

  func updateUIViewController(_ uiViewController: CoverCameraViewController, context: Context) {}
}

final class CoverCameraViewController: UIViewController {
  static var camera: AVCaptureDevice? {
    AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
  }

  private let onImage: (Data) -> Void
  private let onClose: () -> Void
  private let session = AVCaptureSession()
  private let photoOutput = AVCapturePhotoOutput()
  private let sessionQueue = DispatchQueue(label: "cover-camera.session")
  private lazy var previewLayer = AVCaptureVideoPreviewLayer(session: session)
  private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
  private var previewRotationObservation: NSKeyValueObservation?
  private var inFlightCapture: CoverPhotoCaptureDelegate?
  private let shutter = UIButton(type: .custom)
  private let message = UILabel()

  init(onImage: @escaping (Data) -> Void, onClose: @escaping () -> Void) {
    self.onImage = onImage
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    previewLayer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(previewLayer)
    buildControls()

    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      configureSession()
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async {
          granted ? self.configureSession() : self.showMessage(Self.deniedMessage)
        }
      }
    default:
      showMessage(Self.deniedMessage)
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer.frame = view.bounds
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    let session = session
    sessionQueue.async { session.stopRunning() }
  }

  private static let deniedMessage =
    "Camera access is off. Allow House Remote to use the camera in Settings, or choose a photo from your library."

  private func buildControls() {
    shutter.backgroundColor = .white
    shutter.layer.cornerRadius = 36
    shutter.layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
    shutter.layer.borderWidth = 6
    shutter.isEnabled = false
    shutter.accessibilityLabel = "Take photo"
    shutter.addAction(UIAction { [weak self] _ in self?.capture() }, for: .primaryActionTriggered)

    var cancelConfiguration = UIButton.Configuration.plain()
    cancelConfiguration.title = "Cancel"
    cancelConfiguration.baseForegroundColor = .white
    let cancel = UIButton(configuration: cancelConfiguration)
    cancel.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .primaryActionTriggered)

    message.textColor = .white
    message.textAlignment = .center
    message.numberOfLines = 0
    message.font = .preferredFont(forTextStyle: .body)
    message.adjustsFontForContentSizeCategory = true
    message.isHidden = true

    for control in [shutter, cancel, message] as [UIView] {
      control.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(control)
    }
    let guide = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      shutter.widthAnchor.constraint(equalToConstant: 72),
      shutter.heightAnchor.constraint(equalToConstant: 72),
      shutter.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
      shutter.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -24),
      cancel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
      cancel.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
      message.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
      message.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 32),
      message.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -32),
    ])
  }

  private func showMessage(_ text: String) {
    message.text = text
    message.isHidden = false
    shutter.isEnabled = false
  }

  private func configureSession() {
    guard let camera = Self.camera, let input = try? AVCaptureDeviceInput(device: camera) else {
      showMessage("The camera isn’t available. Choose a photo from your library instead.")
      return
    }
    let session = session
    let photoOutput = photoOutput
    sessionQueue.async {
      session.beginConfiguration()
      session.sessionPreset = .photo
      if session.canAddInput(input) { session.addInput(input) }
      if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
      session.commitConfiguration()
      DispatchQueue.main.async {
        self.followHorizon(of: camera)
        self.shutter.isEnabled = true
      }
      session.startRunning()
    }
  }

  /// Keeps the preview level as the device turns or unfolds. The capture angle
  /// is read when the shutter is pressed.
  private func followHorizon(of camera: AVCaptureDevice) {
    let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: previewLayer)
    rotationCoordinator = coordinator
    previewLayer.connection?.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview
    previewRotationObservation = coordinator.observe(
      \.videoRotationAngleForHorizonLevelPreview, options: [.new]
    ) { [weak self] coordinator, _ in
      let angle = coordinator.videoRotationAngleForHorizonLevelPreview
      DispatchQueue.main.async {
        self?.previewLayer.connection?.videoRotationAngle = angle
      }
    }
  }

  private func capture() {
    guard let coordinator = rotationCoordinator, inFlightCapture == nil else { return }
    shutter.isEnabled = false
    let angle = coordinator.videoRotationAngleForHorizonLevelCapture
    let delegate = CoverPhotoCaptureDelegate { [weak self] data in
      DispatchQueue.main.async { self?.finishCapture(data) }
    }
    inFlightCapture = delegate
    let photoOutput = photoOutput
    sessionQueue.async {
      if let connection = photoOutput.connection(with: .video),
         connection.isVideoRotationAngleSupported(angle) {
        connection.videoRotationAngle = angle
      }
      let settings = photoOutput.availablePhotoCodecTypes.contains(.jpeg)
        ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        : AVCapturePhotoSettings()
      photoOutput.capturePhoto(with: settings, delegate: delegate)
    }
  }

  private func finishCapture(_ data: Data?) {
    inFlightCapture = nil
    guard let data, let image = UIImage(data: data), let upright = Self.uprightJPEG(image) else {
      showMessage("The photo couldn’t be saved. Try again.")
      shutter.isEnabled = true
      return
    }
    onImage(upright)
    onClose()
  }

  /// Draws the photo upright so its pixels, not only its orientation tag, face
  /// the right way for the bridge.
  static func uprightJPEG(_ image: UIImage) -> Data? {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: image.size))
    }
    return upright.jpegData(compressionQuality: 0.8)
  }
}

private final class CoverPhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
  private let completion: (Data?) -> Void

  init(completion: @escaping (Data?) -> Void) {
    self.completion = completion
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput,
    didFinishProcessingPhoto photo: AVCapturePhoto,
    error: Error?
  ) {
    completion(error == nil ? photo.fileDataRepresentation() : nil)
  }
}

private struct CameraPicker: UIViewControllerRepresentable {
  var onImage: (Data) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeCoordinator() -> Coordinator {
    Coordinator(onImage: onImage, dismiss: dismiss)
  }

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onImage: (Data) -> Void
    let dismiss: DismissAction

    init(onImage: @escaping (Data) -> Void, dismiss: DismissAction) {
      self.onImage = onImage
      self.dismiss = dismiss
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      dismiss()
    }

    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.8) {
        onImage(data)
      }
      dismiss()
    }
  }
}
