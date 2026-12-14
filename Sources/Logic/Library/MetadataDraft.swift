import Foundation
import iPodKit
import LibraryKit
import MetadataKit
import PluginKit

/// The songs open in the metadata editor, as they will be saved. A change is made to every one of them
/// right away, so what the editor shows is simply what they have in common: nil when they differ.
/// Copying the draft is enough to undo. `Image` is the interface's own picture type; it is only kept here.
public struct MetadataDraft<Image> {
    public struct Picture {
        /// The picture as a file holds it; nil while only its small version is known.
        public var data: Data?
        public var image: Image

        public init(data: Data?, image: Image) {
            self.data = data
            self.image = image
        }
    }

    public private(set) var songs: [LibraryTrack]
    /// The cover first, then the files' other pictures.
    public private(set) var pictures: [Picture]
    public var selectedPicture = 0
    /// The user chose the pictures, instead of them being read from the files.
    public private(set) var picturesChanged = false
    /// Found online, when the songs don't all get the same cover.
    private var coverBySong: [UUID: Data] = [:]
    /// Kept while the time is switched off.
    private var start = 0
    private var stop: Int?

    public init(_ songs: [LibraryTrack] = [], pictures: [Picture] = []) {
        self.songs = songs
        self.pictures = pictures
        start = (shared(\.startTimeMs) ?? nil) ?? 0
        stop = shared(\.stopTimeMs) ?? nil
        if songs.count == 1 { self.songs[0].customLyrics = isOn(.customLyrics) }
    }

    public var isSeveral: Bool { songs.count > 1 }

    /// What every song has, or nil when they differ.
    public func shared<Value: Equatable>(_ value: (LibraryTrack) -> Value) -> Value? {
        guard let first = songs.first.map(value) else { return nil }
        return songs.dropFirst().allSatisfy { value($0) == first } ? first : nil
    }

    private mutating func change(_ edit: (inout LibraryTrack) -> Void) {
        for index in songs.indices { edit(&songs[index]) }
    }

    // MARK: Text

    public enum Text: CaseIterable, Sendable {
        case title, artist, album, albumArtist, composer, grouping, genre, comment, lyrics
        case year, trackNumber, trackCount, discNumber, discCount, bpm
        case sortTitle, sortArtist, sortAlbum, sortAlbumArtist, sortComposer

        fileprivate enum Place {
            case required(WritableKeyPath<LibraryTrack, String>)
            case optional(WritableKeyPath<LibraryTrack, String?>)
            case number(WritableKeyPath<LibraryTrack, Int>)
        }

        fileprivate var place: Place {
            switch self {
            case .title: return .required(\.title)
            case .artist: return .optional(\.artist)
            case .album: return .optional(\.album)
            case .albumArtist: return .optional(\.albumArtist)
            case .composer: return .optional(\.composer)
            case .grouping: return .optional(\.grouping)
            case .genre: return .optional(\.genre)
            case .comment: return .optional(\.comment)
            case .lyrics: return .optional(\.lyrics)
            case .year: return .number(\.year)
            case .trackNumber: return .number(\.trackNumber)
            case .trackCount: return .number(\.trackCount)
            case .discNumber: return .number(\.discNumber)
            case .discCount: return .number(\.discCount)
            case .bpm: return .number(\.bpm)
            case .sortTitle: return .optional(\.sortTitle)
            case .sortArtist: return .optional(\.sortArtist)
            case .sortAlbum: return .optional(\.sortAlbum)
            case .sortAlbumArtist: return .optional(\.sortAlbumArtist)
            case .sortComposer: return .optional(\.sortComposer)
            }
        }
    }

    public func text(_ text: Text) -> String? {
        shared { song in
            switch text.place {
            case .required(let path): return song[keyPath: path]
            case .optional(let path): return song[keyPath: path] ?? ""
            case .number(let path): return song[keyPath: path] > 0 ? "\(song[keyPath: path])" : ""
            }
        }
    }

    /// Text that only says what is already shown changes nothing: leaving a "Mixed" field empty keeps
    /// each song's own value.
    public mutating func set(_ text: Text, to value: String) {
        guard value != self.text(text) ?? "" else { return }
        change { song in
            switch text.place {
            case .required(let path): song[keyPath: path] = value
            case .optional(let path): song[keyPath: path] = value.isEmpty ? nil : value
            case .number(let path): song[keyPath: path] = Int(value) ?? 0
            }
            if text == .lyrics, song.customLyrics == nil { song.customLyrics = true }
        }
    }

    // MARK: Switches

    public enum Switch: CaseIterable, Sendable {
        case showComposer, compilation, customLyrics, startTime, stopTime, rememberPosition, skipShuffling
    }

    public func isOn(_ option: Switch) -> Bool? {
        shared { song in
            switch option {
            case .showComposer: return song.showComposerInAllViews ?? false
            case .compilation: return song.compilation
            case .customLyrics: return song.customLyrics ?? !(song.lyrics ?? "").isEmpty
            case .startTime: return song.startTimeMs != nil
            case .stopTime: return song.stopTimeMs != nil
            case .rememberPosition: return song.rememberPlaybackPosition ?? false
            case .skipShuffling: return song.skipWhenShuffling ?? false
            }
        }
    }

    public mutating func turn(_ option: Switch, on: Bool) {
        guard isOn(option) != on else { return }
        let (start, stop) = (start, stop)
        change { song in
            switch option {
            case .showComposer: song.showComposerInAllViews = on
            case .compilation: song.compilation = on
            case .startTime: song.setStart(on ? start : nil)
            case .stopTime: song.setStop(on ? stop ?? song.durationMs : nil)
            case .rememberPosition: song.rememberPlaybackPosition = on
            case .skipShuffling: song.skipWhenShuffling = on
            case .customLyrics:
                song.customLyrics = on
                if !on { song.lyrics = nil; song.hasLyrics = false }
            }
        }
    }

    /// Asked before custom lyrics are turned off, when some would be lost.
    public var lyricsRemoval: Question? {
        guard songs.contains(where: { $0.hasLyrics || !($0.lyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return Question(title: "Turning off custom lyrics will remove the custom lyrics from \(isSeveral ? "these songs" : "this song").",
                        detail: "Are you sure you want to remove the custom lyrics?", action: "Remove Custom Lyrics")
    }

    // MARK: Where playback starts and stops

    /// Empty when the songs differ.
    public var startText: String {
        guard isSeveral else { return SongTime.text(start) }
        return (shared(\.startTimeMs) ?? nil).map { SongTime.text($0) } ?? ""
    }

    public var stopText: String {
        let shown = isSeveral ? shared(\.stopTimeMs) ?? nil : stop ?? max(0, songs.first?.durationMs ?? 0)
        return shown.map { SongTime.text($0, thousandths: true) } ?? ""
    }

    public mutating func setStart(_ text: String) {
        guard text != startText, let time = SongTime.milliseconds(text) else { return }
        start = isSeveral ? time : min(time, max(0, songs[0].durationMs))
        change { if $0.startTimeMs != nil { $0.setStart(time) } }
    }

    public mutating func setStop(_ text: String) {
        guard text != stopText, let time = SongTime.milliseconds(text) else { return }
        stop = isSeveral ? time : max(start, min(time, max(0, songs[0].durationMs)))
        change { if $0.stopTimeMs != nil { $0.setStop(time) } }
    }

    // MARK: Choices

    public var section: MusicSection? {
        get { shared(\.resolvedSection) }
        set { if let newValue { change { $0.section = newValue } } }
    }

    /// Only video files can be videos.
    public var kinds: [MediaKind] {
        let areVideos = songs.allSatisfy { $0.mediaKind == .video || IPodVideo.isVideoFile(URL(fileURLWithPath: $0.path)) }
        return [.song, .podcast, .audiobook] + (areVideos ? [.video] : [])
    }

    public var kind: MediaKind? {
        get { shared(\.mediaKind) }
        set { if let newValue, newValue != kind { change { $0.kind = newValue } } }
    }

    public static var equalizers: [String] {
        ["None", "Acoustic", "Bass Booster", "Bass Reducer", "Classical", "Dance", "Deep", "Electronic", "Flat", "Hip-Hop",
         "Jazz", "Latin", "Loudness", "Lounge", "Piano", "Pop", "R&B", "Rock", "Small Speakers", "Spoken Word",
         "Treble Booster", "Treble Reducer", "Vocal Booster"]
    }

    public var equalizer: String? {
        get { shared { $0.eqPreset.flatMap { Self.equalizers.contains($0) ? $0 : nil } ?? "None" } }
        set { if let newValue, newValue != equalizer { change { $0.eqPreset = newValue == "None" ? nil : newValue } } }
    }

    /// From -100 to 100 %.
    public var volume: Int? {
        get { shared { $0.volumeAdjustment ?? 0 } }
        set { if let newValue { change { $0.volumeAdjustment = newValue == 0 ? nil : newValue } } }
    }

    public var volumeText: String { volume.map { $0 == 0 ? "None" : SongFileDetails.percent($0) } ?? "Mixed" }

    /// 0 when the songs differ.
    public var rating: Int {
        get { shared(\.rating) ?? 0 }
        set { change { $0.rating = newValue } }
    }

    /// Off when the songs differ.
    public var isFavorite: Bool {
        get { shared { $0.isFavorite ?? false } ?? false }
        set { change { $0.isFavorite = newValue } }
    }

    // MARK: Plays

    public var playsText: String {
        if isSeveral { return "\(songs.reduce(0) { $0 + $1.playCount }) (total)" }
        guard let song = songs.first else { return "" }
        return "\(song.playCount)" + (song.lastPlayed.map { "  (Last played: \(SongFileDetails.text($0)))" } ?? "")
    }

    public mutating func resetPlays() {
        change { $0.playCount = 0; $0.lastPlayed = nil }
    }

    // MARK: Header

    public var header: (title: String, artist: String, album: String) {
        if isSeveral { return ("Multiple Items", "\(songs.count) songs", "") }
        guard let song = songs.first else { return ("", "", "") }
        return (song.title.isEmpty ? "Untitled" : song.title, song.artist ?? "", song.album ?? "")
    }

    // MARK: Pictures

    public var cover: Picture? { pictures.first }

    /// Pictures read from the files, unless the user chose others meanwhile.
    public mutating func show(_ read: [Picture]) {
        guard !picturesChanged else { return }
        pictures = read
        selectedPicture = 0
    }

    public mutating func replaceCover(_ picture: Picture) {
        pictures = [picture] + pictures.dropFirst()
        selectedPicture = 0
        picturesChanged = true
    }

    /// The old cover becomes one of the other pictures; `stored` reads it from the library when its file didn't.
    public mutating func insertCover(_ picture: Picture, stored: (String) -> Data?) {
        if isSeveral || pictures.isEmpty { return replaceCover(picture) }
        if pictures[0].data == nil { pictures[0].data = storedCover(stored) }
        pictures.insert(picture, at: 0)
        selectedPicture = 0
        picturesChanged = true
    }

    /// Adds one of the other pictures; several songs only share a cover.
    public mutating func add(_ picture: Picture) {
        if isSeveral || pictures.isEmpty { return replaceCover(picture) }
        pictures.append(picture)
        selectedPicture = pictures.count - 1
        picturesChanged = true
    }

    public mutating func removeSelectedPicture() { removePicture(at: min(max(0, selectedPicture), pictures.count - 1)) }

    public mutating func removeCover() { removePicture(at: 0) }

    private mutating func removePicture(at index: Int) {
        guard pictures.indices.contains(index) else { return }
        pictures.remove(at: index)
        if index < selectedPicture || selectedPicture >= pictures.count { selectedPicture = max(0, selectedPicture - 1) }
        if pictures.isEmpty { change { $0.artworkKey = nil } }
        picturesChanged = true
    }

    /// Both would show the same cover, so going from one to the other needs no animation.
    public func hasSameCover(as other: Self) -> Bool {
        guard let mine = cover, let theirs = other.cover else { return cover == nil && other.cover == nil }
        if let a = mine.data, let b = theirs.data { return a == b }
        guard !picturesChanged, !other.picturesChanged, let key = songs.first?.artworkKey, !key.isEmpty else { return false }
        return key == other.songs.first?.artworkKey
    }

    private func storedCover(_ stored: (String) -> Data?) -> Data? {
        songs.first?.artworkKey.flatMap { $0.isEmpty ? nil : stored($0) }
    }

    // MARK: What was found online

    public mutating func fill(from match: MetadataMatch) {
        change { $0.fill(from: match) }
    }

    /// Each song gets its own information and cover. Returns what to tell the user.
    public mutating func fill(from found: [UUID: MetadataLookup.Found], decode: (Data) -> Image?) -> String {
        guard !found.isEmpty else { return MetadataLookup.nothingFound }
        change { song in
            guard let found = found[song.id] else { return }
            song.fill(from: found.match)
        }
        for (id, found) in found { if let cover = found.cover { coverBySong[id] = cover } }
        let covers = songs.compactMap { coverBySong[$0.id] }
        if let first = covers.first, let image = decode(first) {
            if covers.count == songs.count, covers.allSatisfy({ $0 == first }) {
                pictures = [Picture(data: first, image: image)]
                selectedPicture = 0
                picturesChanged = false
            } else if pictures.isEmpty {
                pictures = [Picture(data: first, image: image)]
                selectedPicture = 0
            }
        }
        return "Auto-filled \(songs.filter { found[$0.id] != nil }.count) of \(songs.count) tracks."
    }

    /// An instrumental song loses its lyrics. Returns what to tell the user, if anything.
    public mutating func fill(from lyrics: [UUID: LyricsResolver.Resolution]) -> String? {
        var found = 0, instrumental = 0
        change { song in
            guard case .matched(let match)? = lyrics[song.id] else { return }
            switch match {
            case .lyrics(let text, _, _): song.lyrics = text; song.customLyrics = true; found += 1
            case .instrumental: song.lyrics = nil; song.customLyrics = false; instrumental += 1
            }
            song.hasLyrics = LyricsText.isReal(song.lyrics)
        }
        if isSeveral, found > 0 { return "Fetched lyrics for \(found) of \(songs.count) tracks." }
        if !isSeveral, instrumental > 0 { return "Instrumental track — no lyrics tag will be written." }
        return found > 0 ? nil : "No valid lyrics found."
    }

    // MARK: Saving

    public func songsToSave(now: Date = Date()) -> [LibraryTrack] {
        songs.map { song in
            var song = song
            // Typed lyrics decide; otherwise the file keeps the lyrics it has (or doesn't).
            if song.customLyrics == true { song.hasLyrics = LyricsText.isReal(song.lyrics) }
            song.dateModified = now
            return song
        }
    }

    /// `stored` reads a cover of the library, for a file that doesn't hold it.
    public func artworkToSave(stored: (String) -> Data?) -> MetadataArtwork {
        guard picturesChanged else {
            return isSeveral ? MetadataArtwork(byTrack: coverBySong.isEmpty ? nil : coverBySong) : MetadataArtwork(cover: cover?.data)
        }
        let first = pictures.isEmpty ? nil : cover?.data ?? storedCover(stored)
        return MetadataArtwork(cover: first ?? Data(), additional: isSeveral ? nil : pictures.dropFirst().compactMap(\.data))
    }
}

/// The same once saved; which picture is selected, and what they look like on screen, don't count.
extension MetadataDraft: Equatable {
    public static func == (a: Self, b: Self) -> Bool {
        a.songs == b.songs && a.start == b.start && a.stop == b.stop && a.coverBySong == b.coverBySong
            && a.picturesChanged == b.picturesChanged && a.pictures.map(\.data) == b.pictures.map(\.data)
    }
}

extension MediaKind {
    public var title: String {
        switch self {
        case .song: return "Music"
        case .podcast: return "Podcast"
        case .audiobook: return "Audiobook"
        case .video: return "Video"
        }
    }
}

private extension LibraryTrack {
    /// Both stay inside the song, and it never stops before it starts.
    mutating func setStart(_ time: Int?) {
        startTimeMs = time.map { max(0, min($0, max(0, durationMs))) }
        if let stop = stopTimeMs { setStop(stop) }
    }

    mutating func setStop(_ time: Int?) {
        let first = startTimeMs ?? 0
        stopTimeMs = time.map { max(first, min($0, max(first, durationMs))) }
    }

    /// Takes everything the match knows.
    mutating func fill(from match: MetadataMatch) {
        func known(_ text: String?) -> String? { text.flatMap { $0.isEmpty ? nil : $0 } }
        func known(_ number: Int?) -> Int? { number.flatMap { $0 > 0 ? $0 : nil } }
        title = known(match.title) ?? title
        artist = known(match.artist) ?? artist
        album = known(match.album) ?? album
        albumArtist = known(match.albumArtist) ?? albumArtist
        genre = known(match.genre) ?? genre
        year = known(match.year) ?? year
        trackNumber = known(match.trackNumber) ?? trackNumber
        trackCount = known(match.trackCount) ?? trackCount
        discNumber = known(match.discNumber) ?? discNumber
        discCount = known(match.discCount) ?? discCount
    }
}
