import MusicKit
import SwiftUI

enum LibraryShelf: String, CaseIterable, Identifiable {
  case playlists = "Listas"
  case albums = "Álbumes"
  case artists = "Artistas"
  case songs = "Canciones"
  case recent = "Recientes"

  var id: Self { self }
  var icon: String {
    switch self {
    case .playlists: "music.note.list"
    case .albums: "square.stack"
    case .artists: "person.2"
    case .songs: "music.note"
    case .recent: "clock"
    }
  }
}

struct LibraryEntry: Identifiable {
  let id: String
  let title: String
  let subtitle: String?
  let artwork: URL?
  let action: Action

  enum Action {
    case play(@MainActor (AppleMusicNowPlaying) -> Void)
    case artist(Artist)
  }

  init(id: String, title: String, subtitle: String?, artwork: URL?, action: Action) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.artwork = artwork
    self.action = action
  }

  init<Item: PlayableMusicItem>(_ item: Item, title: String, subtitle: String? = nil, artwork: Artwork?) {
    self.id = "\(Item.self)-\(item.id.rawValue)"
    self.title = title
    self.subtitle = subtitle
    self.artwork = artwork?.url(width: 144, height: 144)
    self.action = .play { $0.play(item) }
  }

  init(_ artist: Artist) {
    id = "artist-" + artist.id.rawValue
    title = artist.name
    subtitle = nil
    artwork = artist.artwork?.url(width: 144, height: 144)
    action = .artist(artist)
  }
}

struct MusicLibraryScreen: View {
  @ObservedObject var music: AppleMusicNowPlaying
  var artist: Artist?
  var loadPage: (@MainActor (LibraryShelf, String, Int) async throws -> (entries: [LibraryEntry], more: Bool))?
  @State private var shelf: LibraryShelf = .playlists
  @State private var query = ""
  @State private var entries: [LibraryEntry] = []
  @State private var loading = true
  @State private var canLoadMore = false
  @State private var nextOffset = 0
  @State private var canPlayCatalog: Bool?
  @State private var failure: String?
  @State private var revision = UUID()
  @State private var reloadID = UUID()
  private let pageSize = 35

  var body: some View {
    List {
      if artist == nil && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Picker("Colección", selection: $shelf) {
          ForEach(LibraryShelf.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
        }
        .pickerStyle(.menu)
      }
      if canPlayCatalog == false {
        Text("Puedes explorar tu biblioteca. El catálogo y parte del historial requieren una suscripción a Apple Music.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      if let message = music.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
      if entries.isEmpty && !loading {
        ContentUnavailableView(failure == nil ? "Sin contenido" : "Biblioteca no disponible",
                               systemImage: failure == nil ? shelf.icon : "exclamationmark.circle",
                               description: Text(failure ?? "Agrega música en la app Música o prueba otra búsqueda."))
        if failure != nil { Button("Volver a intentar") { reloadID = UUID() } }
      }
      ForEach(entries) { entry in
        switch entry.action {
        case .play(let play):
          Button { play(music) } label: { row(entry, playable: true) }
            .buttonStyle(.plain)
            .accessibilityHint("Reproduce este contenido en Música")
        case .artist(let artist):
          NavigationLink { MusicLibraryScreen(music: music, artist: artist) } label: {
            row(entry, playable: false)
          }
        }
      }
      if loading { ProgressView("Cargando biblioteca…") }
      if !loading && !entries.isEmpty {
        if let failure {
          Text(failure).font(.footnote).foregroundStyle(.secondary)
        }
        if canLoadMore {
          Button("Mostrar más") { Task { await load(reset: false) } }
        }
      }
    }
    .navigationTitle(artist?.name ?? "Biblioteca")
    .navigationBarTitleDisplayMode(.inline)
    .searchable(text: $query, prompt: artist == nil ? "Buscar en tu biblioteca" : "Buscar canciones")
    .tint(EcoDesign.music)
    .task(id: LoadKey(shelf: shelf, query: query, access: music.access, reloadID: reloadID)) {
      await load(reset: true)
    }
    .task {
      if music.access == .authorized { canPlayCatalog = try? await MusicSubscription.current.canPlayCatalogContent }
    }
  }

  private struct LoadKey: Equatable {
    let shelf: LibraryShelf
    let query: String
    let access: MusicAccess
    let reloadID: UUID
  }

  private func row(_ entry: LibraryEntry, playable: Bool) -> some View {
    HStack(spacing: 12) {
      AlbumArtwork(state: .init(artworkURL: entry.artwork), corner: 8)
        .equatable().frame(width: 44, height: 44)
      VStack(alignment: .leading, spacing: 3) {
        Text(entry.title).foregroundStyle(.primary)
        if let subtitle = entry.subtitle {
          Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 8)
      if playable {
        Image(systemName: "play.circle").foregroundStyle(EcoDesign.music).accessibilityHidden(true)
      }
    }
    .frame(minHeight: EcoDesign.target)
    .contentShape(.rect)
  }

  private func load(reset: Bool) async {
    if !reset && loading { return }
    let token = UUID()
    revision = token
    if reset { entries = []; canLoadMore = false; nextOffset = 0 }
    loading = true
    failure = nil
    defer { if revision == token { loading = false } }
    guard music.access == .authorized else {
      failure = "Autoriza Apple Music para consultar tu biblioteca."
      return
    }
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let offset = nextOffset
    do {
      if reset && !term.isEmpty { try await Task.sleep(for: .milliseconds(300)) }
      let page: (entries: [LibraryEntry], more: Bool)
      if let loadPage { page = try await loadPage(shelf, term, offset) }
      else { page = try await fetch(shelf, term: term, offset: offset) }
      guard revision == token, !Task.isCancelled else { return }
      var existing = Set(entries.map(\.id))
      entries.append(contentsOf: page.entries.filter { existing.insert($0.id).inserted })
      nextOffset += page.entries.count
      canLoadMore = page.more && !page.entries.isEmpty
    } catch is CancellationError {
      return
    } catch {
      guard revision == token, !Task.isCancelled else { return }
      failure = shelf == .recent
        ? "Apple Music no devolvió tu historial. Revisa la suscripción, la conexión y el historial de escucha."
        : "Música no pudo consultar esta colección. Revisa el permiso y la conexión."
    }
  }

  private func fetch(_ shelf: LibraryShelf, term: String, offset: Int) async throws -> (entries: [LibraryEntry], more: Bool) {
    if let artist {
      var request = MusicLibraryRequest<Song>()
      request.filter(matching: \.artists, contains: artist)
      if !term.isEmpty { request.filter(matching: \.title, contains: term) }
      request.limit = pageSize
      request.offset = offset
      let items = try await request.response().items
      return (items.map(song), items.hasNextBatch)
    }
    if !term.isEmpty {
      var request = MusicLibrarySearchRequest(term: term, types: [Song.self, Album.self, Playlist.self, Artist.self])
      request.limit = pageSize
      let match = try await request.response()
      return (match.songs.map(song) + match.albums.map(album) + match.playlists.map(playlist) +
              match.artists.map(LibraryEntry.init), false)
    }
    switch shelf {
    case .playlists:
      let items: MusicItemCollection<Playlist> = try await library(offset)
      return (items.map(playlist), items.hasNextBatch)
    case .albums:
      let items: MusicItemCollection<Album> = try await library(offset)
      return (items.map(album), items.hasNextBatch)
    case .artists:
      let items: MusicItemCollection<Artist> = try await library(offset)
      return (items.map(LibraryEntry.init), items.hasNextBatch)
    case .songs:
      let items: MusicItemCollection<Song> = try await library(offset)
      return (items.map(song), items.hasNextBatch)
    case .recent:
      var request = MusicRecentlyPlayedRequest<Track>()
      request.limit = pageSize
      request.offset = offset
      let items = try await request.response().items
      return (items.map { .init($0, title: $0.title, subtitle: $0.artistName, artwork: $0.artwork) }, items.hasNextBatch)
    }
  }

  private func library<Item: MusicLibraryRequestable>(_ offset: Int) async throws -> MusicItemCollection<Item> {
    var request = MusicLibraryRequest<Item>()
    request.limit = pageSize
    request.offset = offset
    return try await request.response().items
  }

  private func song(_ value: Song) -> LibraryEntry {
    .init(value, title: value.title, subtitle: value.artistName, artwork: value.artwork)
  }

  private func album(_ value: Album) -> LibraryEntry {
    .init(value, title: value.title, subtitle: value.artistName, artwork: value.artwork)
  }

  private func playlist(_ value: Playlist) -> LibraryEntry {
    .init(value, title: value.name, subtitle: value.curatorName, artwork: value.artwork)
  }
}
