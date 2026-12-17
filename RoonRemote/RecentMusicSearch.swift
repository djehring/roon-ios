import Foundation

/// Only the small history index goes in preferences. A single classical search
/// can contain hundreds of tracks, each with its own route through Roon.
struct RecentMusicSearch: Codable, Identifiable {
  let id: UUID
  let query: String
  let mode: MusicSearchMode
  let discoveryOnly: Bool
  let savedAt: Date

  init(id: UUID = UUID(), query: String, mode: MusicSearchMode = .auto, discoveryOnly: Bool = false, savedAt: Date) {
    self.id = id
    self.query = query
    self.mode = mode
    self.discoveryOnly = discoveryOnly
    self.savedAt = savedAt
  }

  func isFresh(at now: Date) -> Bool {
    let age = now.timeIntervalSince(savedAt)
    return age >= 0 && age < 14 * 24 * 60 * 60
  }

  enum Results: Codable {
    case catalogue(CatalogueResult)
    case discovery(MusicDiscoveryResponse, CapsuleSearchContext)

    var hasPlayableMusic: Bool {
      switch self {
      case .catalogue(let result): !result.releases.isEmpty && result.releases.allSatisfy { !$0.editions.isEmpty }
      case .discovery(let response, _): response.results.contains(where: \.canPlay)
      }
    }
  }
}

/// Serialize writes, reads and eviction so a quick reopen or Clear cannot race
/// a pending write. A missing or incompatible file is simply a cache miss.
@MainActor
final class RecentSearchFiles {
  private static let io = DispatchQueue(label: "com.djehring.roonremote.recent-searches", qos: .userInitiated)
  private let directory: URL?
  private var demo: [UUID: RecentMusicSearch.Results] = [:]

  init(directory: URL?) { self.directory = directory }

  func save(_ results: RecentMusicSearch.Results, for id: UUID) {
    guard let directory else { demo[id] = results; return }
    Self.io.async {
      guard let data = try? JSONEncoder().encode(results) else { return }
      try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try? data.write(to: directory.appending(path: id.uuidString), options: .atomic)
    }
  }

  func load(_ id: UUID) async -> RecentMusicSearch.Results? {
    guard let directory else { return demo[id] }
    return await withCheckedContinuation { continuation in
      Self.io.async {
        let data = try? Data(contentsOf: directory.appending(path: id.uuidString))
        continuation.resume(returning: data.flatMap { try? JSONDecoder().decode(RecentMusicSearch.Results.self, from: $0) })
      }
    }
  }

  func remove(_ id: UUID) {
    guard let directory else { demo[id] = nil; return }
    Self.io.async { try? FileManager.default.removeItem(at: directory.appending(path: id.uuidString)) }
  }
}
