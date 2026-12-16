import SwiftUI

extension ImageResource {
  static func browseDestination(_ title: String) -> ImageResource {
    switch title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "recently played": .browseHistory
    case "library": .browseLibrary
    case "playlists": .browsePlaylists
    case "my live radio", "live radio", "radios": .browseRadio
    case "genres": .browseGenres
    case "tidal": .browseTidal
    case "qobuz": .browseQobuz
    case "settings": .browseSettings
    case "artists": .browseArtists
    case "albums": .browseAlbums
    case "tracks": .browseTracks
    case "composers": .browseComposers
    case "tags": .browseTags
    default: .browseHeadphones
    }
  }
}

struct BrowseArtwork: View {
  @Environment(MockStore.self) private var store
  let item: BrowseNode
  let presentation: BrowsePage.Presentation
  var thumbnail = false

  var body: some View {
    let pixels = thumbnail ? ArtworkCache.thumbnailPixels : ArtworkCache.gridPixels
    let data = store.imageData(for: item.imageKey, pixels: pixels)
    let corner: CGFloat = thumbnail ? 6 : 12
    Group {
      switch presentation {
      case .media:
        CoverArt(title: item.title, image: data, corner: corner)
      case .explore, .library:
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let image = data.flatMap { UIImage(data: $0) }
        Color.clear.overlay {
          (image.map { Image(uiImage: $0) } ?? Image(.browseDestination(item.listedTitle)))
            .resizable()
            .scaledToFill()
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Palette.hairline) }
      case .people:
        if let data, let portrait = UIImage(data: data) {
          Color.clear
            .overlay { Image(uiImage: portrait).resizable().scaledToFill() }
            .clipShape(Circle())
        } else {
          BrowseMonogram(name: item.listedTitle)
        }
      }
    }
    .accessibilityHidden(true)
  }
}

private struct BrowseMonogram: View {
  let name: String

  private static let colors: [UInt32] = [
    0x994744, 0x38678F, 0x956431, 0x367369, 0x775493, 0x995475, 0x426555, 0x4F5791, 0x986044,
  ]

  var body: some View {
    // Keep each person's colour stable across launches and changes in sort order.
    let hash = name.utf8.reduce(0) { ($0 &* 31) &+ UInt($1) }
    let color = Color(hex: Self.colors[Int(hash % UInt(Self.colors.count))])
    Circle()
      .fill(LinearGradient(colors: [color, color.mix(with: .black, by: 0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing))
      .overlay {
        Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.75).padding(4)
        Text(initials)
          .font(.system(size: 21, weight: .medium, design: .serif))
          .foregroundStyle(.white)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .padding(7)
      }
  }

  private var initials: String {
    let words = name.split(whereSeparator: \.isWhitespace)
    guard let first = words.first else { return "?" }
    let last = words.count > 1 ? words.last?.prefix(1) ?? "" : ""
    return (first.prefix(1) + last).uppercased()
  }
}
