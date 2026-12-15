//
//  ITunesDBIndex.swift
//  iPod Pro Max
//
//  Collation rules and library index / jump table construction (mhod 52 / 53) for iTunesDB.
//

import Foundation

/// Builds sorted library index (`mhod` 52) and jump table (`mhod` 53) chunks for the master playlist.
enum ITunesDBIndex {
    struct JumpEntry {
        var letter: UInt16
        var start: UInt32
        var count: UInt32
    }

    private struct SortEntry {
        let index: UInt32
        let title: String
        let album: String
        let artist: String
        let genre: String
        let composer: String
        let disc: UInt32
        let trackNr: UInt32
        let letter: UInt16
        /// The album's most common year (0 when none), so one mistagged track can't split it.
        var year: UInt32 = 0
    }

    static func writeMHODs(
        _ w: inout ByteWriter,
        sort: ITunesDBWriter.LibraryIndexSort,
        tracks: [(index: UInt32, track: IPodTrack)],
        albumsByYear: Bool = true
    ) {
        var keys = tracks.map { makeEntry(index: $0.index, track: $0.track, sort: sort) }

        if sort == .artist, albumsByYear {
            var counts: [String: [UInt32: Int]] = [:]
            for (k, entry) in zip(keys, tracks) where entry.track.year > 0 {
                counts[k.artist + "\u{1}" + k.album, default: [:]][entry.track.year, default: 0] += 1
            }
            let years = counts.mapValues { byYear in
                byYear.max { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }!.key
            }
            for i in keys.indices { keys[i].year = years[keys[i].artist + "\u{1}" + keys[i].album] ?? 0 }
        }

        let sorted = keys.sorted { compareEntries($0, $1, sort: sort) }

        // mhod 52: sorted track indices
        w.beginMHOD(type: MHODType.libraryPlaylistIndex, totalLength: UInt32(4 * sorted.count + 72))
        w.u32(sort.rawValue)
        w.u32(UInt32(sorted.count))
        w.zero32(10)

        var jump: [JumpEntry] = []
        for (i, k) in sorted.enumerated() {
            w.u32(k.index)
            if let last = jump.last, last.letter == k.letter {
                jump[jump.count - 1].count += 1
            } else {
                jump.append(JumpEntry(letter: k.letter, start: UInt32(i), count: 1))
            }
        }

        // mhod 53: jump-letter offsets into mhod 52
        w.beginMHOD(type: MHODType.libraryPlaylistJumpTable, totalLength: UInt32(12 * jump.count + 40))
        w.u32(sort.rawValue)
        w.u32(UInt32(jump.count))
        w.zero32(2)
        for j in jump {
            w.u16(j.letter)
            w.u16(0)
            w.u32(j.start)
            w.u32(j.count)
        }
    }

    private static func makeEntry(index: UInt32, track t: IPodTrack, sort: ITunesDBWriter.LibraryIndexSort) -> SortEntry {
        let primary: String?
        switch sort {
        case .title: primary = t.sortTitle ?? t.title
        case .artist: primary = t.sortArtist ?? SortKey.articleAware(t.artist)
        case .album: primary = t.sortAlbum ?? t.album
        case .genre: primary = t.genre
        case .composer: primary = t.sortComposer ?? t.composer
        }
        return SortEntry(
            index: index,
            title: SortKey.collate(t.sortTitle ?? t.title),
            album: SortKey.collate(t.sortAlbum ?? t.album),
            artist: SortKey.collate(t.sortArtist ?? SortKey.articleAware(t.artist)),
            genre: SortKey.collate(t.genre),
            composer: SortKey.collate(t.sortComposer ?? t.composer),
            disc: t.discNumber,
            trackNr: t.trackNumber,
            letter: SortKey.jumpLetter(primary)
        )
    }

    private static func compareEntries(_ a: SortEntry, _ b: SortEntry, sort: ITunesDBWriter.LibraryIndexSort) -> Bool {
        func cmp<T: Comparable>(_ x: T, _ y: T) -> Int { x < y ? -1 : (x > y ? 1 : 0) }

        var r = 0
        switch sort {
        case .title:
            r = cmp(a.title, b.title)
        case .album:
            r = cmp(a.album, b.album)
            if r == 0 { r = cmp(a.disc, b.disc) }
            if r == 0 { r = cmp(a.trackNr, b.trackNr) }
            if r == 0 { r = cmp(a.title, b.title) }
        case .artist:
            // Newest album first under each artist; albums without a year come last.
            r = cmp(a.artist, b.artist)
            if r == 0, a.year != b.year {
                if a.year == 0 { r = 1 } else if b.year == 0 { r = -1 } else { r = a.year > b.year ? -1 : 1 }
            }
            if r == 0 { r = cmp(a.album, b.album) }
            if r == 0 { r = cmp(a.disc, b.disc) }
            if r == 0 { r = cmp(a.trackNr, b.trackNr) }
            if r == 0 { r = cmp(a.title, b.title) }
        case .genre:
            r = cmp(a.genre, b.genre)
            if r == 0 { r = cmp(a.artist, b.artist) }
            if r == 0 { r = cmp(a.album, b.album) }
            if r == 0 { r = cmp(a.disc, b.disc) }
            if r == 0 { r = cmp(a.trackNr, b.trackNr) }
            if r == 0 { r = cmp(a.title, b.title) }
        case .composer:
            r = cmp(a.composer, b.composer)
            if r == 0 { r = cmp(a.album, b.album) }
            if r == 0 { r = cmp(a.disc, b.disc) }
            if r == 0 { r = cmp(a.trackNr, b.trackNr) }
            if r == 0 { r = cmp(a.title, b.title) }
        }
        return r == 0 ? a.index < b.index : r < 0
    }
}

/// Sorting helpers approximating iTunes' collation for the on-device library index.
public enum SortKey: Sendable {
    /// Leading articles (English, French, German, Spanish, Italian) ignored for alphabetical position,
    /// so e.g. "The Who", "Les Rita Mitsouko" and "Die Ärzte" don't all pile up under one letter.
    /// Dutch ("de", "het", "een") and Portuguese ("o", "a", "os", "as") are deliberately left out: at
    /// one or two letters plus a space, they're common word starts in other languages (an artist named
    /// "De La Soul" or "A Tribe Called Quest" would get mis-sorted), unlike the longer words here.
    public static let articles = [
        "the ", "a ", "an ", // English
        "le ", "la ", "les ", "un ", "une ", "des ", // French
        "der ", "die ", "das ", // German
        "el ", "los ", "las ", "una ", "unos ", "unas ", // Spanish (shares "un "/"una " with French/Italian)
        "il ", "lo ", "gli ", "uno ", // Italian
    ]

    public static func collate(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        // No locale: the same library must give the same database on every computer.
        var key = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("l'"), key.count > 2 {
            key.removeFirst(2)
        } else {
            for article in articles where key.hasPrefix(article) && key.count > article.count {
                key.removeFirst(article.count)
                break
            }
        }
        return key
    }

    /// Returns "Artist, The" / "Mitsouko, Les" style sort names, like iTunes does for a leading article.
    public static func articleAware(_ s: String?) -> String? {
        guard let s else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("l'"), s.count > 2 {
            return String(s.dropFirst(2)) + ", L'"
        }
        for article in articles where lower.hasPrefix(article) && s.count > article.count {
            let word = String(article.dropLast())
            return String(s.dropFirst(article.count)) + ", " + word.prefix(1).uppercased() + word.dropFirst()
        }
        return s
    }

    /// First alphanumeric character uppercased (UTF-16 unit), or '0' when none / digit.
    public static func jumpLetter(_ s: String?) -> UInt16 {
        guard let s else { return 0x30 }
        for scalar in s.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                if CharacterSet.letters.contains(scalar) {
                    let upper = String(scalar).uppercased()
                    return upper.utf16.first ?? 0x30
                }
                return 0x30
            }
        }
        return 0x30
    }
}
