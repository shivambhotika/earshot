import Foundation
import AppKit
import Observation

public enum ActiveMediaApp: String, Equatable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Music"
    case none = "None"
}

public struct NowPlayingState: Equatable, Sendable {
    public var app: ActiveMediaApp = .none
    public var title: String = ""
    public var artist: String = ""
    public var artworkURL: URL?
    public var isPlaying: Bool = false
    public var appVolume: Int = 80 // 0...100 app-specific media volume

    public var hasMedia: Bool { app != .none && !title.isEmpty }
}

/// Native macOS Media Controller for Spotify & Apple Music:
/// Reads live track, artist, album art URL, play state, and controls app-specific media volume.
@MainActor
@Observable
public final class MediaControlManager {
    public var state = NowPlayingState()
    private var timer: Timer?
    private var savedVolumeBeforeMute: Int = 80

    public init() {}

    public func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func refresh() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if running.contains("com.spotify.client") {
            if let spotify = querySpotify() {
                state = spotify
                return
            }
        }
        if running.contains("com.apple.Music") {
            if let music = queryAppleMusic() {
                state = music
                return
            }
        }
        state = NowPlayingState()
    }

    public func playPause() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to playpause")
        case .appleMusic: runAppleScript("tell application \"Music\" to playpause")
        case .none: break
        }
        state.isPlaying.toggle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.refresh() }
    }

    public func nextTrack() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to next track")
        case .appleMusic: runAppleScript("tell application \"Music\" to next track")
        case .none: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
    }

    public func previousTrack() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to previous track")
        case .appleMusic: runAppleScript("tell application \"Music\" to previous track")
        case .none: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
    }

    /// Adjusts ONLY the active media app's volume (Spotify / Apple Music), leaving system & earbud TTS volume untouched.
    public func setAppVolume(_ value: Int) {
        let clamped = min(max(value, 0), 100)
        state.appVolume = clamped
        switch state.app {
        case .spotify:
            runAppleScript("tell application \"Spotify\" to set sound volume to \(clamped)")
        case .appleMusic:
            runAppleScript("tell application \"Music\" to set sound volume to \(clamped)")
        case .none:
            break
        }
    }

    public func toggleMuteMedia() {
        if state.appVolume > 0 {
            savedVolumeBeforeMute = state.appVolume
            setAppVolume(0)
        } else {
            setAppVolume(max(30, savedVolumeBeforeMute))
        }
    }

    // MARK: - AppleScript Queries

    private func querySpotify() -> NowPlayingState? {
        let script = """
        tell application "Spotify"
            if player state is stopped then return ""
            set st to player state as string
            set t to name of current track
            set a to artist of current track
            set art to artwork url of current track
            set v to sound volume
            return st & "|||" & t & "|||" & a & "|||" & art & "|||" & (v as string)
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 5 else { return nil }
        return NowPlayingState(
            app: .spotify,
            title: parts[1],
            artist: parts[2],
            artworkURL: URL(string: parts[3]),
            isPlaying: parts[0].lowercased() == "playing",
            appVolume: Int(parts[4]) ?? 80
        )
    }

    private func queryAppleMusic() -> NowPlayingState? {
        let script = """
        tell application "Music"
            if player state is stopped then return ""
            set st to player state as string
            set t to name of current track
            set a to artist of current track
            set v to sound volume
            return st & "|||" & t & "|||" & a & "|||" & (v as string)
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 4 else { return nil }
        return NowPlayingState(
            app: .appleMusic,
            title: parts[1],
            artist: parts[2],
            artworkURL: nil,
            isPlaying: parts[0].lowercased() == "playing",
            appVolume: Int(parts[3]) ?? 80
        )
    }

    @discardableResult
    private func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        if error != nil { return nil }
        return result.stringValue
    }
}
