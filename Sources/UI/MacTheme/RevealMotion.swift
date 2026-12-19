/// How something appears: a short rise and a fade, its text a touch behind its card and landing with it.
/// The same numbers on every platform, each played by its own animation engine.
public struct RevealMotion: Equatable, Sendable {
    public struct Track: Equatable, Sendable {
        public let delay: Double
        public let duration: Double
        public var end: Double { delay + duration }
    }

    /// The fade of the whole item; the rise lasts as long.
    public let card: Track
    /// The text's own fade, over the card's.
    public let text: Track
    /// How far below its place the item starts (points). 0: it only fades.
    public let rise: Double
    /// The opacity the fades start from.
    public let startOpacity: Double

    public init(rise: Double = ViewTransitionTiming.rowRise, duration: Double = ViewTransitionTiming.rowFade,
                textLead: Double = ViewTransitionTiming.rowTextLead) {
        self.init(rise: rise, card: Track(delay: 0, duration: duration),
                  text: Track(delay: textLead, duration: max(0.1, duration - textLead)), startOpacity: 0)
    }

    private init(rise: Double, card: Track, text: Track, startOpacity: Double) {
        self.rise = rise
        self.card = card
        self.text = text
        self.startOpacity = startOpacity
    }

    /// The same entrance in less time: quicker, and fainter so that the text can be read throughout.
    public func lasting(_ duration: Double) -> RevealMotion {
        guard duration < card.duration else { return self }
        let part = max(0, duration / card.duration)
        func shorter(_ track: Track) -> Track { Track(delay: track.delay * part, duration: track.duration * part) }
        return RevealMotion(rise: rise * part, card: shorter(card), text: shorter(text),
                            startOpacity: startOpacity + (1 - startOpacity) * (1 - part) * Self.legibility)
    }

    /// An item the user just added: a pin, a column.
    public static let row = RevealMotion()
    /// A song scrolled to: it rises further, since the list is already moving.
    public static let scroll = RevealMotion(rise: ViewTransitionTiming.scrollRise)
    /// Reduce Motion: the fade alone.
    public static let reduced = RevealMotion(rise: 0, duration: ViewTransitionTiming.reducedFade, textLead: 0)

    public func respecting(reduceMotion: Bool) -> RevealMotion { reduceMotion ? .reduced : self }

    /// Ease-out (cubic Bézier control points).
    public static let curve = (0.0, 0.0, 0.58, 1.0)
    /// The part of an item that must show before it enters.
    public static let threshold = 0.15
    /// How close to opaque the shortest entrances start.
    static let legibility = 0.6
    /// Shorter than this (seconds), an entrance is only a flicker.
    public static let shortest = 0.06
}
