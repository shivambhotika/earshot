import Foundation
import AppKit
import Observation

public enum ActiveMediaApp: String, Equatable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Music"
    case chrome = "Chrome"
    case arc = "Arc"
    case brave = "Brave"
    case safari = "Safari"
    case none = "None"

    public var isBrowser: Bool {
        switch self {
        case .chrome, .arc, .brave, .safari: return true
        default: return false
        }
    }
}

public struct NowPlayingState: Equatable, Sendable {
    public var app: ActiveMediaApp = .none
    public var title: String = ""
    public var artist: String = ""
    public var artworkURL: URL?
    public var isPlaying: Bool = false
    public var appVolume: Int = 80 // 0...100 app-specific or tab-specific volume

    public var hasMedia: Bool { app != .none && !title.isEmpty }
}

/// Native macOS Media Controller for Spotify, Apple Music, AND Browser Media (Chrome, Arc, Brave, Safari — including YouTube!).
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
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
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

        // 1. Check Spotify (prefer if actively playing)
        var fallback: NowPlayingState?
        if running.contains("com.spotify.client"), let sp = querySpotify() {
            if sp.isPlaying { state = sp; return }
            fallback = sp
        }

        // 2. Check Apple Music
        if running.contains("com.apple.Music"), let am = queryAppleMusic() {
            if am.isPlaying { state = am; return }
            if fallback == nil { fallback = am }
        }

        // 3. Check Chromium Browsers (Chrome, Arc, Brave) & Safari for YouTube / active media tabs
        let browserChecks: [(bundle: String, appName: String, enumVal: ActiveMediaApp)] = [
            ("com.google.Chrome", "Google Chrome", .chrome),
            ("company.thebrowser.Browser", "Arc", .arc),
            ("com.brave.Browser", "Brave Browser", .brave)
        ]
        for b in browserChecks where running.contains(b.bundle) {
            if let tab = queryChromiumBrowser(appName: b.appName, appEnum: b.enumVal) {
                state = tab
                return
            }
        }

        if running.contains("com.apple.Safari"), let safariTab = querySafari() {
            state = safariTab
            return
        }

        state = fallback ?? NowPlayingState()
    }

    public func playPause() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to playpause")
        case .appleMusic: runAppleScript("tell application \"Music\" to playpause")
        case .chrome: runBrowserJS(appName: "Google Chrome", js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}")
        case .arc: runBrowserJS(appName: "Arc", js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}")
        case .brave: runBrowserJS(appName: "Brave Browser", js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}")
        case .safari: runSafariJS("var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}")
        case .none: break
        }
        state.isPlaying.toggle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
    }

    public func nextTrack() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to next track")
        case .appleMusic: runAppleScript("tell application \"Music\" to next track")
        case .chrome: runBrowserJS(appName: "Google Chrome", js: "var b=document.querySelector('.ytp-next-button');if(b)b.click();")
        case .arc: runBrowserJS(appName: "Arc", js: "var b=document.querySelector('.ytp-next-button');if(b)b.click();")
        case .brave: runBrowserJS(appName: "Brave Browser", js: "var b=document.querySelector('.ytp-next-button');if(b)b.click();")
        case .safari: runSafariJS("var b=document.querySelector('.ytp-next-button');if(b)b.click();")
        case .none: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.refresh() }
    }

    public func previousTrack() {
        switch state.app {
        case .spotify: runAppleScript("tell application \"Spotify\" to previous track")
        case .appleMusic: runAppleScript("tell application \"Music\" to previous track")
        case .chrome: runBrowserJS(appName: "Google Chrome", js: "var v=document.querySelector('video,audio');if(v)v.currentTime=0;")
        case .arc: runBrowserJS(appName: "Arc", js: "var v=document.querySelector('video,audio');if(v)v.currentTime=0;")
        case .brave: runBrowserJS(appName: "Brave Browser", js: "var v=document.querySelector('video,audio');if(v)v.currentTime=0;")
        case .safari: runSafariJS("var v=document.querySelector('video,audio');if(v)v.currentTime=0;")
        case .none: break
        }
    }

    /// Adjusts ONLY the active media app or browser video's volume (0..100), leaving system/TTS volume untouched.
    public func setAppVolume(_ value: Int) {
        let clamped = min(max(value, 0), 100)
        state.appVolume = clamped
        let volFloat = String(format: "%.2f", Double(clamped) / 100.0)
        switch state.app {
        case .spotify:
            runAppleScript("tell application \"Spotify\" to set sound volume to \(clamped)")
        case .appleMusic:
            runAppleScript("tell application \"Music\" to set sound volume to \(clamped)")
        case .chrome:
            runBrowserJS(appName: "Google Chrome", js: "document.querySelectorAll('video,audio').forEach(v=>{v.muted=(\(clamped)==0);v.volume=\(volFloat);});")
        case .arc:
            runBrowserJS(appName: "Arc", js: "document.querySelectorAll('video,audio').forEach(v=>{v.muted=(\(clamped)==0);v.volume=\(volFloat);});")
        case .brave:
            runBrowserJS(appName: "Brave Browser", js: "document.querySelectorAll('video,audio').forEach(v=>{v.muted=(\(clamped)==0);v.volume=\(volFloat);});")
        case .safari:
            runSafariJS("document.querySelectorAll('video,audio').forEach(v=>{v.muted=(\(clamped)==0);v.volume=\(volFloat);});")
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

    // MARK: - Queries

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

    private func queryChromiumBrowser(appName: String, appEnum: ActiveMediaApp) -> NowPlayingState? {
        // Scans ALL tabs across ALL windows (so background YouTube tabs still appear in the Notch!)
        let script = """
        tell application "\(appName)"
            if (count of windows) is 0 then return ""
            repeat with w in windows
                repeat with t in tabs of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" or u contains "soundcloud.com" then
                        return (title of t) & "|||" & u
                    end if
                end repeat
            end repeat
            return ""
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        let cleanTitle = parts[0]
            .replacingOccurrences(of: " - YouTube", with: "")
            .replacingOccurrences(of: " - YouTube Music", with: "")
        let urlStr = parts[1]
        let thumb = youtubeThumbnail(from: urlStr)
        return NowPlayingState(
            app: appEnum,
            title: cleanTitle,
            artist: urlStr.contains("youtube") ? "YouTube" : appEnum.rawValue,
            artworkURL: thumb,
            isPlaying: true,
            appVolume: state.app == appEnum ? state.appVolume : 80
        )
    }

    private func querySafari() -> NowPlayingState? {
        let script = """
        tell application "Safari"
            if (count of windows) is 0 then return ""
            repeat with w in windows
                repeat with t in tabs of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" then
                        return (name of t) & "|||" & u
                    end if
                end repeat
            end repeat
            return ""
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        let cleanTitle = parts[0].replacingOccurrences(of: " - YouTube", with: "")
        return NowPlayingState(
            app: .safari,
            title: cleanTitle,
            artist: parts[1].contains("youtube") ? "YouTube" : "Safari",
            artworkURL: youtubeThumbnail(from: parts[1]),
            isPlaying: true,
            appVolume: state.app == .safari ? state.appVolume : 80
        )
    }

    private func youtubeThumbnail(from urlString: String) -> URL? {
        guard let comps = URLComponents(string: urlString),
              let vid = comps.queryItems?.first(where: { $0.name == "v" })?.value,
              !vid.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(vid)/mqdefault.jpg")
    }

    private func runBrowserJS(appName: String, js: String) {
        let escaped = js.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "\(appName)"
            repeat with w in windows
                repeat with t in tabs of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" or u contains "soundcloud.com" then
                        execute t javascript "\(escaped)"
                        return
                    end if
                end repeat
            end repeat
        end tell
        """
        runAppleScript(script)
    }

    private func runSafariJS(_ js: String) {
        let escaped = js.replacingOccurrences(of: "\"", with: "\\\"")
        runAppleScript("tell application \"Safari\" to do JavaScript \"\(escaped)\" in current tab of front window")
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
