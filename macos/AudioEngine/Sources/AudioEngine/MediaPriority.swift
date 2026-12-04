import Foundation

public struct MediaSourceSnapshot: Equatable, Sendable {
    public let source: String
    public let title: String
    public let isPlaying: Bool

    public init(source: String, title: String, isPlaying: Bool) {
        self.source = source
        self.title = title
        self.isPlaying = isPlaying
    }
}

/// Deterministic priority picker for Now Playing across native apps and browser tabs.
/// Priority:
/// 1. Anything actively playing (Spotify > Apple Music > first playing browser tab)
/// 2. Paused native player (Spotify > Apple Music)
/// 3. Paused browser tab (first available)
public func pickNowPlaying<T>(
    spotify: T?,
    music: T?,
    browsers: [T],
    isPlaying: (T) -> Bool
) -> T? {
    if let sp = spotify, isPlaying(sp) { return sp }
    if let am = music, isPlaying(am) { return am }
    if let playingBrowser = browsers.first(where: isPlaying) { return playingBrowser }
    if let sp = spotify { return sp }
    if let am = music { return am }
    return browsers.first
}
