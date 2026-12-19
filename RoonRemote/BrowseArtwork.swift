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

  static func genreCover(_ title: String) -> ImageResource? {
    let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch key {
    case "artists", "albums", "tracks", "composers", "playlists": return .browseDestination(key)
    case "play genre": return .browsePlay
    case "classical", "chamber music", "concerto": return .browseClassical
    case "pop/rock", "pop", "rock", "rock & roll": return .browseRock
    case "jazz", "bebop", "hard bop": return .browseJazz
    case "international", "world", "world music", "african": return .browseWorld
    case "vocal", "vocal pop": return .browseVocal
    case "folk", "singer/songwriter", "traditional folk": return .browseFolk
    case "stage & screen", "soundtrack", "soundtracks", "film music": return .browseFilm
    case "country", "americana", "bluegrass": return .browseCountry
    case "jazz instrument", "saxophone jazz": return .browseGenres
    case "swing", "big band", "drum jazz": return .browseSwing
    case "vocal jazz", "jazz vocal", "standards": return .browseVocal
    case "contemporary jazz", "smooth jazz": return .browseKeys
    case "cool", "cool jazz", "west coast jazz": return .browseCool
    case "blues", "electric blues": return .browseBlues
    case "electronic", "electronica", "techno", "house": return .browseElectronic
    case "rap", "hip-hop", "hip hop": return .browseHipHop
    case "r&b", "soul", "funk": return .browseSoul
    case "latin", "latin jazz", "salsa", "bossa nova": return .browseLatin
    case "reggae", "dub", "ska": return .browseReggae
    case "easy listening", "piano", "piano jazz", "keyboard": return .browsePiano
    case "religious", "gospel", "organ", "choral": return .browseOrgan
    case "children's", "children’s", "children's music": return .browseChildren
    case "new age", "ambient": return .browseAmbient
    case "comedy/spoken", "spoken word", "comedy": return .browseSpoken
    case "holiday", "christmas": return .browseHoliday
    case "metal", "heavy metal", "hard rock": return .browseMetal
    case "dance", "disco": return .browseDance
    case "fusion", "jazz fusion", "bass jazz": return .browseBass
    case "orchestral", "symphony", "brass": return .browseOrchestra
    default: return nil
    }
  }
}

struct BrowseArtwork: View {
  @Environment(MockStore.self) private var store
  let item: BrowseNode
  let presentation: BrowsePage.Presentation
  var thumbnail = false
  /// The album or playlist cover, for tracks that have no image of their own.
  var fallbackImageKey: String? = nil

  var body: some View {
    let pixels = thumbnail ? ArtworkCache.thumbnailPixels : ArtworkCache.gridPixels
    let data = store.imageData(for: item.imageKey ?? fallbackImageKey, pixels: pixels)
    let corner: CGFloat = thumbnail ? 6 : 12
    let image = data.flatMap { UIImage(data: $0) }
    Group {
      if presentation == .people {
        if let image {
          Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(Circle())
        } else {
          BrowseMonogram(name: item.listedTitle)
        }
      } else {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Color.clear.overlay {
          if let image {
            Image(uiImage: image).resizable().scaledToFill()
          } else if let cover {
            Image(cover).resizable().scaledToFill()
          } else {
            BrowsePrint(title: item.listedTitle)
          }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Palette.hairline) }
      }
    }
    .accessibilityHidden(true)
  }

  private var cover: ImageResource? {
    switch presentation {
    case .explore, .library: .browseDestination(item.listedTitle)
    case .genres: .genreCover(item.listedTitle)
    case .people, .media: nil
    }
  }
}

// Unlike Swift's hashValue, this keeps the same colours after relaunching.
private func artworkSeed(_ value: String) -> UInt {
  value.utf8.reduce(0) { ($0 &* 31) &+ UInt($1) }
}

/// Abstract sleeves for unrecognised styles and other entries without cover art.
private struct BrowsePrint: View {
  let title: String

  private static let prints: [ImageResource] = [
    .browseRings, .browseCollage, .browseRhythm, .browseWave,
  ]

  var body: some View {
    let seed = artworkSeed(title)
    Image(Self.prints[Int(seed % UInt(Self.prints.count))])
      .resizable()
      .scaledToFill()
      .rotationEffect(.degrees(Double((seed >> 4) % 4) * 90))
      .hueRotation(.degrees(Double((seed >> 8) % 12) * 30))
  }
}

private struct BrowseMonogram: View {
  let name: String

  private static let colors: [UInt32] = [
    0x994744, 0x38678F, 0x956431, 0x367369, 0x775493, 0x995475, 0x426555, 0x4F5791, 0x986044,
  ]

  var body: some View {
    let hash = artworkSeed(name)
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
