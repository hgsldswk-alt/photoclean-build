import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var albums: [CleanupAlbum]?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if let albums {
                    if albums.isEmpty { EmptyState(title: L.t("没有可访问的自建相簿。")) }
                    ForEach(albums) { album in
                        Button { model.path.append(.album(album.id, album.title)) } label: {
                            Label(album.title, systemImage: "rectangle.stack").font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading).panel()
                        }.buttonStyle(.plain)
                    }
                } else { ProgressView() }
            }.padding(20)
        }.background(Palette.background).navigationTitle(L.t("按相簿整理")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .task { albums = await model.library.albums() }
    }
}

struct AlbumSwipeView: View {
    @EnvironmentObject private var model: AppModel
    let id: String
    let title: String
    @State private var identifiers: [String]?

    var body: some View {
        Group {
            if let identifiers {
                SwipeView(month: CalendarKey.month(Date()), albumTitle: title, albumPhotos: model.albumAssets(identifiers))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.background).navigationTitle(title)
            }
        }.toolbar(.visible, for: .navigationBar)
            .task(id: model.fetching) { identifiers = await model.library.albumPhotoIDs(id) }
    }
}
