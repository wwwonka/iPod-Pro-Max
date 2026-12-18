import AppLogic
import Foundation
import SwiftCrossUI
import LibraryKit

/// Game folders and their covers; the controller handles loading and action results.
struct GamesView: View {
    var store: PortableLibraryStore?
    var query: String
    var artworkSizes: [String: Double]
    var onArtworkSizesChange: ([String: Double]) -> Void
    var onAddFolder: (URL) async -> Bool
    var onRemoveFolder: (UUID) async -> Bool
    var browserOptions: AlbumBrowserOptions
    var onBrowserOptionsChange: (AlbumBrowserOptions) -> Void
    var scope: SectionScope
    /// The section filter's text.
    var filter: String
    var filterRevision: UInt64 = 0
    var onFilter: (String) -> Void
    @Environment(\.chooseFile) private var chooseFile
    @State private var watched = Watched(GameBrowser(
        load: { await GameCatalog.shared.load($0, refresh: $1) },
        instructions: { await GameCatalog.instructions($0) }
    ), \.didChange)
    private var browser: GameBrowser { watched.value }
    private var catalog: GameCatalog.Snapshot { browser.catalog }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(browser.summary).foregroundColor(.gray)
                if !browser.message.isEmpty { Text(browser.message).font(.system(size: 11)).foregroundColor(MacColor.red) }
                Spacer()
                ForEach(catalog.folders, id: \.id) { folder in
                    Button(GameBrowser.removeFolder(folder.path)) {
                        Task { await browser.remove(folder.id, store: store, using: onRemoveFolder) }
                    }
                }
                Button(GameBrowser.addFolder) { Task { await addFolder() } }
            }
            .padding(8)
            Divider()
            if catalog.games.isEmpty {
                EmptyState(icon: "gamecontroller", title: browser.emptyTitle, message: GameBrowser.emptyMessage)
            } else {
                grid
            }
        }
        .task {
            TrackDrag.onGamesDropped = { browser.refuseDrop(count: $0.count, device: $1) }
            await browser.refresh(store)
        }
    }

    private var grid: GridPage {
        let grid = browser.grid(arranged: browserOptions, filter: filter, search: query)
        return GridPage(section: .games, items: grid.items, artworkFolder: catalog.artworkFolder, query: "",
                        artworkSizes: artworkSizes, store: store, action: .open { id in openInstructions(id) },
                        browserOptions: browserOptions, onBrowserOptionsChange: onBrowserOptionsChange,
                        sectionControls: SectionControls(scope: scope, counter: grid.counter, text: filter, resetRevision: filterRevision, onText: onFilter),
                        emptyCover: grid.cover, onArtworkSizesChange: onArtworkSizesChange)
    }

    private func openInstructions(_ id: String) {
        Task {
            guard let page = await browser.open(id) else { return }
            QuickPreview.shared.show(page, title: catalog.games.first { $0.id == id }?.title)
        }
    }

    private func addFolder() async {
        guard store != nil, let url = await chooseFile(title: GameBrowser.folderPrompt, defaultButtonLabel: GameBrowser.folderButton,
            allowSelectingFiles: false, allowSelectingDirectories: true) else { return }
        await browser.add(url, store: store, using: onAddFolder)
    }
}
