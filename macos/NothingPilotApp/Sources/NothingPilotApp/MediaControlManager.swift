import Foundation
import AppKit
import Observation
import AudioEngine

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

    public var appleScriptAppName: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Music"
        case .chrome: return "Google Chrome"
        case .arc: return "Arc"
        case .brave: return "Brave Browser"
        case .safari: return "Safari"
        case .none: return ""
        }
    }
}

public struct BrowserTabTarget: Equatable, Sendable {
    public let windowIndex: Int
    public let tabIndex: Int
}

public struct NowPlayingState: Equatable, Sendable {
    public var app: ActiveMediaApp = .none
    public var title: String = ""
    public var artist: String = ""
    public var artworkURL: URL?
    public var isPlaying: Bool = false
    public var appVolume: Int = 80 // 0...100 app-specific or tab-specific volume
    public var browserTab: BrowserTabTarget? = nil
    public var jsBlockedBrowser: String? = nil

    public var hasMedia: Bool { app != .none && !title.isEmpty }
}

private struct AppleScriptResult {
    let output: String?
    let errorMessage: String?
    let errorNumber: Int?
}

/// Native macOS Media Controller for Spotify, Apple Music, AND Browser Media (Chrome, Arc, Brave, Safari — including YouTube!).
/// All NSAppleScript execution runs off @MainActor on a dedicated serial background queue.
@MainActor
@Observable
public final class MediaControlManager {
    public var state = NowPlayingState()
    public var cachedArtwork: NSImage? = nil
    public var isNotchExpanded: Bool = false {
        didSet {
            if isNotchExpanded && !oldValue && isRunning {
                refresh()
            }
        }
    }

    private let scriptQueue = DispatchQueue(label: "com.nothingpilot.media.applescript", qos: .utility)
    private let artworkCache = NSCache<NSURL, NSImage>()
    private var lastArtworkURL: URL? = nil

    private var isRunning = false
    private var isRefreshing = false
    private var pollWorkItem: DispatchWorkItem?
    private var volumeDebounceWorkItem: DispatchWorkItem?
    private var savedVolumeBeforeMute: Int = 80

    // Accessed only on scriptQueue
    @ObservationIgnored nonisolated(unsafe) private var browserBackoffUntil: [String: Date] = [:]

    public init() {}

    public func start() {
        isRunning = true
        refresh()
    }

    public func stop() {
        isRunning = false
        pollWorkItem?.cancel()
        pollWorkItem = nil
        volumeDebounceWorkItem?.cancel()
        volumeDebounceWorkItem = nil
    }

    private func scheduleNextPoll() {
        guard isRunning else { return }
        pollWorkItem?.cancel()
        let interval: TimeInterval = (isNotchExpanded || state.isPlaying) ? 2.5 : 10.0
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        pollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
    }

    public func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let currentApp = state.app
        let currentVolume = state.appVolume

        scriptQueue.async { [weak self] in
            guard let self else { return }
            let nextState = self.pollAllSourcesSync(
                running: running,
                previousApp: currentApp,
                previousVolume: currentVolume
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRefreshing = false
                self.state = nextState
                self.updateCachedArtwork(for: nextState.artworkURL)
                self.scheduleNextPoll()
            }
        }
    }

    private func updateCachedArtwork(for url: URL?) {
        guard url != lastArtworkURL else { return }
        lastArtworkURL = url
        guard let url else {
            cachedArtwork = nil
            return
        }
        if let hit = artworkCache.object(forKey: url as NSURL) {
            cachedArtwork = hit
            return
        }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let image = NSImage(data: data) {
                    self.artworkCache.setObject(image, forKey: url as NSURL)
                    if self.lastArtworkURL == url {
                        self.cachedArtwork = image
                    }
                }
            } catch {
                // Keep previous placeholder silently
            }
        }
    }

    public func playPause() {
        let current = state
        guard current.app != .none else { return }
        if current.jsBlockedBrowser == nil {
            state.isPlaying.toggle()
        }
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to playpause")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to playpause")
            case .chrome, .arc, .brave:
                _ = self.runBrowserJSSync(
                    appName: current.app.appleScriptAppName,
                    target: current.browserTab,
                    js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}"
                )
            case .safari:
                _ = self.runSafariJSSync(
                    target: current.browserTab,
                    js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}"
                )
            case .none:
                break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.refresh()
            }
        }
    }

    public func nextTrack() {
        let current = state
        guard current.app != .none else { return }
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to next track")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to next track")
            case .chrome, .arc, .brave:
                _ = self.runBrowserJSSync(
                    appName: current.app.appleScriptAppName,
                    target: current.browserTab,
                    js: "var b=document.querySelector('.ytp-next-button');if(b)b.click();"
                )
            case .safari:
                _ = self.runSafariJSSync(
                    target: current.browserTab,
                    js: "var b=document.querySelector('.ytp-next-button');if(b)b.click();"
                )
            case .none:
                break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.refresh()
            }
        }
    }

    public func previousTrack() {
        let current = state
        guard current.app != .none else { return }
        let prevJS = "var v=document.querySelector('video,audio');if(v&&v.currentTime>3){v.currentTime=0;}else{var b=document.querySelector('.ytp-prev-button');if(b)b.click();else if(v)v.currentTime=0;}"
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to previous track")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to previous track")
            case .chrome, .arc, .brave:
                _ = self.runBrowserJSSync(
                    appName: current.app.appleScriptAppName,
                    target: current.browserTab,
                    js: prevJS
                )
            case .safari:
                _ = self.runSafariJSSync(target: current.browserTab, js: prevJS)
            case .none:
                break
            }
        }
    }

    /// Adjusts ONLY the active media app or browser video's volume (0..100), debounced by 150ms.
    public func setAppVolume(_ value: Int) {
        let clamped = min(max(value, 0), 100)
        state.appVolume = clamped
        let current = state
        volumeDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let volFloat = String(format: "%.2f", Double(clamped) / 100.0)
            let js = "document.querySelectorAll('video,audio').forEach(v=>{v.muted=(\(clamped)==0);v.volume=\(volFloat);});"
            self.scriptQueue.async { [weak self] in
                guard let self else { return }
                switch current.app {
                case .spotify:
                    _ = Self.runAppleScriptSync("tell application \"Spotify\" to set sound volume to \(clamped)")
                case .appleMusic:
                    _ = Self.runAppleScriptSync("tell application \"Music\" to set sound volume to \(clamped)")
                case .chrome, .arc, .brave:
                    _ = self.runBrowserJSSync(
                        appName: current.app.appleScriptAppName,
                        target: current.browserTab,
                        js: js
                    )
                case .safari:
                    _ = self.runSafariJSSync(target: current.browserTab, js: js)
                case .none:
                    break
                }
            }
        }
        volumeDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    public func toggleMuteMedia() {
        if state.appVolume > 0 {
            savedVolumeBeforeMute = state.appVolume
            setAppVolume(0)
        } else {
            setAppVolume(max(30, savedVolumeBeforeMute))
        }
    }

    // MARK: - Background Queue Queries

    nonisolated private func pollAllSourcesSync(
        running: Set<String>,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState {
        let spotify: NowPlayingState? = running.contains("com.spotify.client") ? querySpotifySync() : nil
        let music: NowPlayingState? = running.contains("com.apple.Music") ? queryAppleMusicSync() : nil

        var browsers: [NowPlayingState] = []
        let browserChecks: [(bundle: String, appName: String, enumVal: ActiveMediaApp)] = [
            ("com.google.Chrome", "Google Chrome", .chrome),
            ("company.thebrowser.Browser", "Arc", .arc),
            ("com.brave.Browser", "Brave Browser", .brave)
        ]
        let now = Date()
        for b in browserChecks where running.contains(b.bundle) {
            if let until = browserBackoffUntil[b.bundle], now < until { continue }
            if let tab = queryChromiumBrowserSync(
                bundleID: b.bundle,
                appName: b.appName,
                appEnum: b.enumVal,
                previousApp: previousApp,
                previousVolume: previousVolume
            ) {
                browsers.append(tab)
            }
        }

        if running.contains("com.apple.Safari") {
            let safariBundle = "com.apple.Safari"
            if browserBackoffUntil[safariBundle].map({ now >= $0 }) ?? true {
                if let safariTab = querySafariSync(
                    bundleID: safariBundle,
                    previousApp: previousApp,
                    previousVolume: previousVolume
                ) {
                    browsers.append(safariTab)
                }
            }
        }

        return pickNowPlaying(
            spotify: spotify,
            music: music,
            browsers: browsers,
            isPlaying: \.isPlaying
        ) ?? NowPlayingState()
    }

    nonisolated private func querySpotifySync() -> NowPlayingState? {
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
        let res = Self.runAppleScriptSync(script)
        guard let raw = res.output, !raw.isEmpty else { return nil }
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

    nonisolated private func queryAppleMusicSync() -> NowPlayingState? {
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
        let res = Self.runAppleScriptSync(script)
        guard let raw = res.output, !raw.isEmpty else { return nil }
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

    nonisolated private func queryChromiumBrowserSync(
        bundleID: String,
        appName: String,
        appEnum: ActiveMediaApp,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState? {
        let script = """
        tell application "\(appName)"
            if (count of windows) is 0 then return ""
            repeat with wi from 1 to count of windows
                set w to window wi
                repeat with ti from 1 to count of tabs of w
                    set t to tab ti of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" or u contains "soundcloud.com" then
                        return (title of t) & "|||" & u & "|||" & (wi as string) & "|||" & (ti as string)
                    end if
                end repeat
            end repeat
            return ""
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        if res.errorMessage != nil {
            browserBackoffUntil[bundleID] = Date().addingTimeInterval(60)
            return nil
        }
        guard let raw = res.output, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 4 else { return nil }
        let cleanTitle = parts[0]
            .replacingOccurrences(of: " - YouTube", with: "")
            .replacingOccurrences(of: " - YouTube Music", with: "")
        let urlStr = parts[1]
        let target = BrowserTabTarget(
            windowIndex: Int(parts[2]) ?? 1,
            tabIndex: Int(parts[3]) ?? 1
        )
        let jsState = queryBrowserPlaybackStateSync(appName: appName, isSafari: false, target: target)
        return NowPlayingState(
            app: appEnum,
            title: cleanTitle,
            artist: urlStr.contains("youtube") ? "YouTube" : appEnum.rawValue,
            artworkURL: Self.youtubeThumbnail(from: urlStr),
            isPlaying: jsState.isPlaying,
            appVolume: previousApp == appEnum ? previousVolume : 80,
            browserTab: target,
            jsBlockedBrowser: jsState.jsBlocked ? appEnum.rawValue : nil
        )
    }

    nonisolated private func querySafariSync(
        bundleID: String,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState? {
        let script = """
        tell application "Safari"
            if (count of windows) is 0 then return ""
            repeat with wi from 1 to count of windows
                set w to window wi
                repeat with ti from 1 to count of tabs of w
                    set t to tab ti of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" then
                        return (name of t) & "|||" & u & "|||" & (wi as string) & "|||" & (ti as string)
                    end if
                end repeat
            end repeat
            return ""
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        if res.errorMessage != nil {
            browserBackoffUntil[bundleID] = Date().addingTimeInterval(60)
            return nil
        }
        guard let raw = res.output, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 4 else { return nil }
        let cleanTitle = parts[0].replacingOccurrences(of: " - YouTube", with: "")
        let urlStr = parts[1]
        let target = BrowserTabTarget(
            windowIndex: Int(parts[2]) ?? 1,
            tabIndex: Int(parts[3]) ?? 1
        )
        let jsState = queryBrowserPlaybackStateSync(appName: "Safari", isSafari: true, target: target)
        return NowPlayingState(
            app: .safari,
            title: cleanTitle,
            artist: urlStr.contains("youtube") ? "YouTube" : "Safari",
            artworkURL: Self.youtubeThumbnail(from: urlStr),
            isPlaying: jsState.isPlaying,
            appVolume: previousApp == .safari ? previousVolume : 80,
            browserTab: target,
            jsBlockedBrowser: jsState.jsBlocked ? "Safari" : nil
        )
    }

    nonisolated private func queryBrowserPlaybackStateSync(
        appName: String,
        isSafari: Bool,
        target: BrowserTabTarget
    ) -> (isPlaying: Bool, jsBlocked: Bool) {
        let js = "(function(){var v=document.querySelector('video,audio');return v?(v.paused?'paused':'playing'):'none';})()"
        let res = isSafari
            ? runSafariJSSync(target: target, js: js)
            : runBrowserJSSync(appName: appName, target: target, js: js)

        if let err = res.errorMessage {
            let lower = err.lowercased()
            if lower.contains("javascript") || lower.contains("apple events") || res.errorNumber == 12 || res.errorNumber == -10004 {
                return (false, true)
            }
            return (false, false)
        }
        return (res.output?.trimmingCharacters(in: .whitespacesAndNewlines) == "playing", false)
    }

    nonisolated private static func youtubeThumbnail(from urlString: String) -> URL? {
        guard let comps = URLComponents(string: urlString),
              let vid = comps.queryItems?.first(where: { $0.name == "v" })?.value,
              !vid.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(vid)/mqdefault.jpg")
    }

    @discardableResult
    nonisolated private func runBrowserJSSync(
        appName: String,
        target: BrowserTabTarget?,
        js: String
    ) -> AppleScriptResult {
        let escaped = js.replacingOccurrences(of: "\"", with: "\\\"")
        if let target {
            let targeted = """
            tell application "\(appName)"
                if (count of windows) >= \(target.windowIndex) then
                    set w to window \(target.windowIndex)
                    if (count of tabs of w) >= \(target.tabIndex) then
                        return execute tab \(target.tabIndex) of w javascript "\(escaped)"
                    end if
                end if
            end tell
            """
            let res = Self.runAppleScriptSync(targeted)
            if res.errorMessage == nil { return res }
            let lower = (res.errorMessage ?? "").lowercased()
            if lower.contains("javascript") || lower.contains("apple events") {
                return res
            }
        }
        let fallback = """
        tell application "\(appName)"
            repeat with w in windows
                repeat with t in tabs of w
                    set u to URL of t
                    if u contains "youtube.com/watch" or u contains "music.youtube.com" or u contains "twitch.tv" or u contains "soundcloud.com" then
                        return execute t javascript "\(escaped)"
                    end if
                end repeat
            end repeat
        end tell
        """
        return Self.runAppleScriptSync(fallback)
    }

    @discardableResult
    nonisolated private func runSafariJSSync(
        target: BrowserTabTarget?,
        js: String
    ) -> AppleScriptResult {
        let escaped = js.replacingOccurrences(of: "\"", with: "\\\"")
        if let target {
            let targeted = """
            tell application "Safari"
                if (count of windows) >= \(target.windowIndex) then
                    set w to window \(target.windowIndex)
                    if (count of tabs of w) >= \(target.tabIndex) then
                        return do JavaScript "\(escaped)" in tab \(target.tabIndex) of w
                    end if
                end if
            end tell
            """
            return Self.runAppleScriptSync(targeted)
        }
        return Self.runAppleScriptSync("tell application \"Safari\" to do JavaScript \"\(escaped)\" in current tab of front window")
    }

    nonisolated private static func runAppleScriptSync(_ source: String) -> AppleScriptResult {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return AppleScriptResult(output: nil, errorMessage: "Invalid script", errorNumber: nil)
        }
        let result = script.executeAndReturnError(&error)
        if let error {
            let msg = (error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
            let num = error[NSAppleScript.errorNumber] as? Int
            return AppleScriptResult(output: nil, errorMessage: msg, errorNumber: num)
        }
        return AppleScriptResult(output: result.stringValue, errorMessage: nil, errorNumber: nil)
    }
}
