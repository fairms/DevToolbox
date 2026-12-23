import SwiftUI

/// The sidebar is entirely system-provided: a `List(selection:)` with native
/// sections, native selection capsules and a native search field. Nothing here
/// draws its own border, header or hover state.
struct Sidebar: View {
    @Binding var selection: String?
    @Binding var query: String
    @ObservedObject var favorites: FavoritesStore

    private var groups: [(String, [ToolDescriptor])] {
        ToolRegistry.visibleGroups(query: query)
    }

    private var favoriteItems: [ToolDescriptor] {
        ToolRegistry.all.filter { favorites.isFavorite($0.id) && $0.metadata.matches(query) }
    }

    var body: some View {
        List(selection: $selection) {
            if !favoriteItems.isEmpty {
                Section("收藏") {
                    rows(favoriteItems)
                }
            }

            ForEach(groups, id: \.0) { title, items in
                Section(title) {
                    rows(items)
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: "搜索工具")
    }

    @ViewBuilder
    private func rows(_ items: [ToolDescriptor]) -> some View {
        ForEach(items) { descriptor in
            Label {
                HStack(spacing: 5) {
                    Text(descriptor.metadata.name)
                        .lineLimit(1)
                    if favorites.isFavorite(descriptor.id) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: descriptor.metadata.symbol)
            }
            .tag(descriptor.id)
            .help(descriptor.metadata.summary)
            .contextMenu {
                Button(favorites.isFavorite(descriptor.id) ? "取消收藏" : "加入收藏") {
                    favorites.toggle(descriptor.id)
                }
            }
        }
    }
}
