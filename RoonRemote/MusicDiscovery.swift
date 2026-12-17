import Foundation

enum MusicDiscoveryRequest {
  /// Search is read-only, so a dropped connection can be retried once. Playback
  /// may already have changed the room's queue when its response is lost.
  static func send(
    pathSuffix: String,
    operation: () async throws -> Data
  ) async throws -> Data {
    try Task.checkCancellation()
    do {
      return try await operation()
    } catch let error as URLError where pathSuffix.isEmpty && error.code == .networkConnectionLost {
      try await Task.sleep(for: .milliseconds(300))
      try Task.checkCancellation()
      return try await operation()
    }
  }
}

enum MusicSearchMode: String, Codable, CaseIterable, Identifiable {
  case auto, tracks, albums
  var id: String { rawValue }
  var title: String { rawValue.capitalized }
}

struct MusicReleaseEvidence: Codable, Hashable {
  var title: String
  var artist: String
  var releaseDate: String
  var recordingDate: String
  var reissue: Bool
  var source: String

  var sourceURL: URL? {
    guard let url = URL(string: source), ["https", "http"].contains(url.scheme) else { return nil }
    return url
  }
}

struct MusicDiscoveryResult: Codable, Identifiable, Equatable {
  var id: String
  var kind: String
  var title: String
  var artist: String
  var album: String
  var imageKey: String?
  var available: Bool
  var reason: String?
  var tracks: [CapsuleTrack]
  var workTracks: [CapsuleTrack]
  var workTitle: String?
  var release: MusicReleaseEvidence?
  var path: CinemaMusicPath?

  var isAlbum: Bool { kind == "album" }
  var canPlay: Bool { available && !tracks.isEmpty && tracks.allSatisfy { $0.roonPath != nil } }
  var canPlayWork: Bool { canPlay && workTracks.count > 1 && workTracks.allSatisfy { $0.roonPath != nil } }
  /// "Released Aug 2019", whatever precision the date has, or nil when no date
  /// is known. A date known only to the year shows the year alone.
  var dateLabel: String? {
    guard let release else { return nil }
    let parts = release.releaseDate.split(separator: "-").map { Int($0) }
    guard let year = parts.first ?? nil else { return nil }
    let months = Calendar.current.shortMonthSymbols
    let month = parts.count > 1 ? parts[1].flatMap { (1...months.count).contains($0) ? months[$0 - 1] : nil } : nil
    return [release.reissue ? "Reissue" : "Released", month, String(year)].compactMap { $0 }.joined(separator: " ")
  }
}

struct MusicDiscoveryResponse: Codable {
  var mode: String
  var query: String
  var message: String
  var results: [MusicDiscoveryResult]
}

struct MusicDiscoveryPlayback: Decodable {
  var tracks: [CapsuleTrack]

  /// The bridge forgets discovery IDs after 30 minutes or a restart. Its
  /// import and playback routes can still resolve the descriptive Roon paths.
  @MainActor
  static func play(
    _ results: [MusicDiscoveryResult], workOnly: Bool, restored: Bool,
    live: () async throws -> Self,
    resolve: (CinemaMusicPath) async throws -> [CapsuleTrack],
    playAlbum: (CinemaMusicPath) async throws -> Void,
    playTracks: ([CapsuleTrack]) async throws -> [SuggestedTrackPayload]
  ) async throws -> Self {
    if !restored {
      do { return try await live() }
      catch RoonAPIError.httpStatus(409, "These results have expired. Please search again.") {
        // This specific rejection precedes any queue change. Never retry a
        // timeout, a lost response, or another playback failure.
      }
    }

    let changed = RoonAPIError.browseAction("This recording has changed in Roon. Please search again.")
    guard !results.isEmpty, results.allSatisfy({ workOnly ? $0.canPlayWork : $0.canPlay }) else {
      throw changed
    }
    // As in live discovery, check all recordings and their order before
    // touching the room. Entry IDs are regenerated on every import.
    for result in results {
      guard let path = result.path ?? result.tracks.first?.roonPath else { throw changed }
      let current = try await resolve(path)
      guard current.count == result.tracks.count, zip(current, result.tracks).allSatisfy({ actual, saved in
        RoonDisplayText.format(actual.track) == saved.track &&
          RoonDisplayText.format(actual.artist) == saved.artist &&
          RoonDisplayText.format(actual.album) == saved.album
      }) else { throw changed }
    }
    try Task.checkCancellation()
    let tracks = results.flatMap { workOnly ? $0.workTracks : $0.tracks }
    if !workOnly, results.count == 1, results[0].isAlbum, let path = results[0].path {
      try await playAlbum(path)
    } else {
      let missing = try await playTracks(tracks)
      guard missing.isEmpty else {
        throw RoonAPIError.browseAction("Roon couldn’t play \(missing.count) of \(tracks.count) tracks. Please search again.")
      }
    }
    return Self(tracks: tracks)
  }
}

extension CapsuleTrack {
  var suggestedTrack: SuggestedTrack {
    SuggestedTrack(id: entryId ?? "\(artist)|\(album)|\(track)",
      title: RoonDisplayText.format(track), artist: RoonDisplayText.format(artist),
      album: RoonDisplayText.format(album), corrected: false)
  }
}
