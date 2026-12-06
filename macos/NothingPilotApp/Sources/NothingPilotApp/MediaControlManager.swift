import Foundation
import AppKit
import Observation
import AudioEngine
import AgentBridge

public enum ActiveMediaApp: String, Equatable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Music"
    case vlc = "VLC"
    case iina = "IINA"
    case quickTime = "QuickTime"
    case chrome = "Chrome"
    case arc = "Arc"
    case brave = "Brave"
    case edge = "Edge"
    case safari = "Safari"
    case phone = "Phone"
    case none = "None"

    public var isBrowser: Bool {
        switch self {
        case .chrome, .arc, .brave, .edge, .safari: return true
        default: return false
        }
    }

    public var appleScriptAppName: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Music"
        case .vlc: return "VLC"
        case .iina: return "IINA"
        case .quickTime: return "QuickTime Player"
        case .chrome: return "Google Chrome"
        case .arc: return "Arc"
        case .brave: return "Brave Browser"
        case .edge: return "Microsoft Edge"
        case .safari: return "Safari"
        case .phone, .none: return ""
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
    public var appVolume: Int = 80 // 0...100 app-specific, tab-specific, or system volume
    public var browserTab: BrowserTabTarget? = nil
    public var jsBlockedBrowser: String? = nil

    public var hasMedia: Bool { app != .none && !title.isEmpty }
}

private struct AppleScriptResult {
    let output: String?
    let errorMessage: String?
    let errorNumber: Int?
}

/// Universal macOS Media Controller for:
/// - Native players: Spotify, Apple Music, VLC, IINA, QuickTime Player
/// - Multi-browser media tabs (Chrome, Arc, Brave, Edge, Safari) across YouTube/Shorts/Music,
///   Spotify Web, Apple Music Web, Netflix, Prime Video, Hotstar/Disney+, Twitch, SoundCloud, Tidal, Bandcamp, etc.
/// - Automatic HID system media-key fallback so controls work even WITHOUT "Allow JavaScript from Apple Events"
/// - Dual-Device Phone Media awareness when buds are playing audio from the paired Android phone.
@MainActor
@Observable
public final class MediaControlManager {
    public var state = NowPlayingState()
    public var cachedArtwork: NSImage? = nil
    /// Fired just before posting a synthetic HID media key so PinchApprovalController can ignore it.
    public var onBeforeSystemMediaKey: (() -> Void)? = nil
    /// Fired when user clicks Play/Pause/Next/Prev while Phone Dual-Link media is active.
    public var onPhoneMediaCommand: ((String) -> Void)? = nil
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
    @ObservationIgnored nonisolated(unsafe) private var latestPhoneMedia: (payload: PhoneMediaPayload, updatedAt: Date)? = nil

    nonisolated private static let mediaURLPatterns: [String] = [
        "youtube.com/watch", "youtube.com/shorts", "youtube.com/live", "music.youtube.com",
        "open.spotify.com", "music.apple.com", "netflix.com/watch", "primevideo.com",
        "hotstar.com", "disneyplus.com", "twitch.tv", "soundcloud.com",
        "tidal.com", "bandcamp.com", "deezer.com", "vimeo.com", "podcasts.apple.com", "loom.com"
    ]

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

    /// Called by PilotStore when the paired Android phone reports audio playback state over Dual Connection.
    /// If Mac media is actively playing when the phone starts playing, auto-pauses Mac so streams never clash.
    public func updatePhoneMedia(_ payload: PhoneMediaPayload) {
        if payload.isPlaying && state.isPlaying && state.app != .phone && state.app != .none {
            playPause()
        }
        scriptQueue.async { [weak self] in
            self?.latestPhoneMedia = (payload, Date())
        }
        if isRunning {
            refresh()
        }
    }

    private func scheduleNextPoll(intervalOverride: TimeInterval? = nil) {
        guard isRunning else { return }
        pollWorkItem?.cancel()
        let interval: TimeInterval = intervalOverride ?? ((isNotchExpanded || state.isPlaying) ? 2.5 : 8.0)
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
        // Battery optimization: skip AppleScript browser/player polling while Mac screen is locked
        if PresenceDetector.isScreenLocked() {
            scheduleNextPoll(intervalOverride: 15.0)
            return
        }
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
        state.isPlaying.toggle()
        if current.jsBlockedBrowser != nil || current.app == .iina || current.app == .phone {
            onBeforeSystemMediaKey?()
        }
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to playpause")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to playpause")
            case .vlc:
                _ = Self.runAppleScriptSync("tell application \"VLC\" to play")
            case .quickTime:
                _ = Self.runAppleScriptSync("tell application \"QuickTime Player\" to if (count of documents) > 0 then (if playing of document 1 then pause document 1 else play document 1)")
            case .iina:
                Self.sendSystemMediaKey(16) // NX_KEYTYPE_PLAY
            case .phone:
                Task { @MainActor [weak self] in self?.onPhoneMediaCommand?("playPause") }
            case .chrome, .arc, .brave, .edge:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(16)
                } else {
                    let r = self.runBrowserJSSync(
                        appName: current.app.appleScriptAppName,
                        target: current.browserTab,
                        js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}"
                    )
                    if r.errorMessage != nil { Self.sendSystemMediaKey(16) }
                }
            case .safari:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(16)
                } else {
                    let r = self.runSafariJSSync(
                        target: current.browserTab,
                        js: "var v=document.querySelector('video,audio');if(v){v.paused?v.play():v.pause();}"
                    )
                    if r.errorMessage != nil { Self.sendSystemMediaKey(16) }
                }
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
        if current.jsBlockedBrowser != nil || current.app == .iina || current.app == .quickTime || current.app == .phone {
            onBeforeSystemMediaKey?()
        }
        let nextJS = "var b=document.querySelector('.ytp-next-button,.next-button,[data-testid=\"control-button-skip-forward\"],[aria-label*=\"Next\"]');if(b)b.click();"
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to next track")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to next track")
            case .vlc:
                _ = Self.runAppleScriptSync("tell application \"VLC\" to next")
            case .iina, .quickTime:
                Self.sendSystemMediaKey(17) // NX_KEYTYPE_NEXT
            case .phone:
                Task { @MainActor [weak self] in self?.onPhoneMediaCommand?("next") }
            case .chrome, .arc, .brave, .edge:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(17)
                } else {
                    let r = self.runBrowserJSSync(appName: current.app.appleScriptAppName, target: current.browserTab, js: nextJS)
                    if r.errorMessage != nil { Self.sendSystemMediaKey(17) }
                }
            case .safari:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(17)
                } else {
                    let r = self.runSafariJSSync(target: current.browserTab, js: nextJS)
                    if r.errorMessage != nil { Self.sendSystemMediaKey(17) }
                }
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
        if current.jsBlockedBrowser != nil || current.app == .iina || current.app == .quickTime || current.app == .phone {
            onBeforeSystemMediaKey?()
        }
        let prevJS = "var v=document.querySelector('video,audio');if(v&&v.currentTime>3){v.currentTime=0;}else{var b=document.querySelector('.ytp-prev-button,.previous-button,[data-testid=\"control-button-skip-back\"],[aria-label*=\"Previous\"]');if(b)b.click();else if(v)v.currentTime=0;}"
        scriptQueue.async { [weak self] in
            guard let self else { return }
            switch current.app {
            case .spotify:
                _ = Self.runAppleScriptSync("tell application \"Spotify\" to previous track")
            case .appleMusic:
                _ = Self.runAppleScriptSync("tell application \"Music\" to previous track")
            case .vlc:
                _ = Self.runAppleScriptSync("tell application \"VLC\" to previous")
            case .iina, .quickTime:
                Self.sendSystemMediaKey(18) // NX_KEYTYPE_PREVIOUS
            case .phone:
                Task { @MainActor [weak self] in self?.onPhoneMediaCommand?("previous") }
            case .chrome, .arc, .brave, .edge:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(18)
                } else {
                    let r = self.runBrowserJSSync(appName: current.app.appleScriptAppName, target: current.browserTab, js: prevJS)
                    if r.errorMessage != nil { Self.sendSystemMediaKey(18) }
                }
            case .safari:
                if current.jsBlockedBrowser != nil {
                    Self.sendSystemMediaKey(18)
                } else {
                    let r = self.runSafariJSSync(target: current.browserTab, js: prevJS)
                    if r.errorMessage != nil { Self.sendSystemMediaKey(18) }
                }
            case .none:
                break
            }
        }
    }

    /// Adjusts ONLY the active media app or browser video's volume (0..100), falling back cleanly to system volume.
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
                case .vlc:
                    let vlcVol = Int(Double(clamped) * 2.56)
                    _ = Self.runAppleScriptSync("tell application \"VLC\" to set audio volume to \(vlcVol)")
                case .chrome, .arc, .brave, .edge:
                    if current.jsBlockedBrowser != nil {
                        _ = Self.runAppleScriptSync("set volume output volume \(clamped)")
                    } else {
                        let r = self.runBrowserJSSync(appName: current.app.appleScriptAppName, target: current.browserTab, js: js)
                        if r.errorMessage != nil {
                            _ = Self.runAppleScriptSync("set volume output volume \(clamped)")
                        }
                    }
                case .safari:
                    if current.jsBlockedBrowser != nil {
                        _ = Self.runAppleScriptSync("set volume output volume \(clamped)")
                    } else {
                        let r = self.runSafariJSSync(target: current.browserTab, js: js)
                        if r.errorMessage != nil {
                            _ = Self.runAppleScriptSync("set volume output volume \(clamped)")
                        }
                    }
                case .iina, .quickTime, .phone:
                    _ = Self.runAppleScriptSync("set volume output volume \(clamped)")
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

    /// Posts a hardware-equivalent macOS media key event (16 = Play/Pause, 17 = Next, 18 = Prev).
    nonisolated private static func sendSystemMediaKey(_ keyType: Int32) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((keyType << 16) | (down ? 0xa00 : 0xb00))
            if let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent {
                ev.post(tap: .cghidEventTap)
            }
        }
        post(down: true)
        post(down: false)
    }

    // MARK: - Background Queue Queries

    nonisolated private func pollAllSourcesSync(
        running: Set<String>,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState {
        let spotify: NowPlayingState? = running.contains("com.spotify.client") ? querySpotifySync() : nil
        let music: NowPlayingState? = running.contains("com.apple.Music") ? queryAppleMusicSync() : nil

        var others: [NowPlayingState] = []
        if running.contains("org.videolan.vlc"), let vlc = queryVLCSync() {
            others.append(vlc)
        }
        if running.contains("com.apple.QuickTimePlayerX"), let qt = queryQuickTimeSync() {
            others.append(qt)
        }

        let browserChecks: [(bundle: String, appName: String, enumVal: ActiveMediaApp)] = [
            ("com.google.Chrome", "Google Chrome", .chrome),
            ("company.thebrowser.Browser", "Arc", .arc),
            ("com.brave.Browser", "Brave Browser", .brave),
            ("com.microsoft.edgemac", "Microsoft Edge", .edge),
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
                others.append(tab)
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
                    others.append(safariTab)
                }
            }
        }

        // Part 4 Zero-AppleScript MediaRemote Now Playing (catches ANY browser movie/stream tab, Firefox, Podcasts, Tidal — even when Spotify/Music/YouTube are open & paused!)
        let hasActiveNativePlayback = (spotify?.isPlaying == true) || (music?.isPlaying == true) || others.contains(where: \.isPlaying)
        if !hasActiveNativePlayback,
           let mr = NowPlayingMediaRemoteBridge.queryNowPlaying() {
            let mrState = NowPlayingState(
                app: .iina, // generic HID-routed system media source
                title: mr.title,
                artist: mr.artist.isEmpty ? "Now Playing" : mr.artist,
                artworkURL: nil,
                isPlaying: mr.isPlaying,
                appVolume: previousVolume
            )
            if mr.isPlaying {
                // Active system Now Playing (e.g. movie in another browser tab) beats paused YouTube/Spotify tabs
                others.insert(mrState, at: 0)
            } else if spotify == nil && music == nil && others.isEmpty {
                others.append(mrState)
            }
        }

        // Dual-Device Phone Media: if Android reported playing within the last 60s, include as an active candidate
        if let pm = latestPhoneMedia, pm.payload.isPlaying, now.timeIntervalSince(pm.updatedAt) < 60 {
            let artistLine = [pm.payload.artist, pm.payload.app].filter { !$0.isEmpty }.joined(separator: " · ")
            others.append(NowPlayingState(
                app: .phone,
                title: pm.payload.title.isEmpty ? "Playing on Phone" : pm.payload.title,
                artist: artistLine.isEmpty ? "Dual Link" : artistLine,
                artworkURL: nil,
                isPlaying: true,
                appVolume: previousApp == .phone ? previousVolume : 80
            ))
        }

        return pickNowPlaying(
            spotify: spotify,
            music: music,
            browsers: others,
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

    nonisolated private func queryVLCSync() -> NowPlayingState? {
        let script = """
        tell application "VLC"
            if name of current item is missing value then return ""
            set st to playing as string
            set t to name of current item
            set v to audio volume
            return st & "|||" & t & "|||" & (v as string)
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        guard let raw = res.output, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 3 else { return nil }
        let rawVol = Int(parts[2]) ?? 200
        return NowPlayingState(
            app: .vlc,
            title: parts[1],
            artist: "VLC",
            artworkURL: nil,
            isPlaying: parts[0].lowercased() == "true",
            appVolume: min(100, max(0, Int(Double(rawVol) / 2.56)))
        )
    }

    nonisolated private func queryQuickTimeSync() -> NowPlayingState? {
        let script = """
        tell application "QuickTime Player"
            if (count of documents) is 0 then return ""
            set d to document 1
            set st to playing of d as string
            set t to name of d
            return st & "|||" & t
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        guard let raw = res.output, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        return NowPlayingState(
            app: .quickTime,
            title: parts[1],
            artist: "QuickTime",
            artworkURL: nil,
            isPlaying: parts[0].lowercased() == "true",
            appVolume: 80
        )
    }

    nonisolated private func queryChromiumBrowserSync(
        bundleID: String,
        appName: String,
        appEnum: ActiveMediaApp,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState? {
        // Collect ALL matching media tabs across ALL windows so we can prefer whichever tab is ACTUALLY playing.
        let cond = Self.mediaURLPatterns.map { "u contains \"\($0)\"" }.joined(separator: " or ")
        let script = """
        tell application "\(appName)"
            if (count of windows) is 0 then return ""
            set out to ""
            repeat with wi from 1 to count of windows
                set w to window wi
                repeat with ti from 1 to count of tabs of w
                    set t to tab ti of w
                    set u to URL of t
                    if \(cond) then
                        set out to out & (title of t) & "|||" & u & "|||" & (wi as string) & "|||" & (ti as string) & "\\n"
                    end if
                end repeat
            end repeat
            return out
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        if res.errorMessage != nil {
            browserBackoffUntil[bundleID] = Date().addingTimeInterval(60)
            return nil
        }
        guard let raw = res.output, !raw.isEmpty else { return nil }
        return pickBestBrowserTab(
            lines: raw.components(separatedBy: .newlines).filter { !$0.isEmpty },
            appName: appName,
            appEnum: appEnum,
            isSafari: false,
            previousApp: previousApp,
            previousVolume: previousVolume
        )
    }

    nonisolated private func querySafariSync(
        bundleID: String,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState? {
        let cond = Self.mediaURLPatterns.map { "u contains \"\($0)\"" }.joined(separator: " or ")
        let script = """
        tell application "Safari"
            if (count of windows) is 0 then return ""
            set out to ""
            repeat with wi from 1 to count of windows
                set w to window wi
                repeat with ti from 1 to count of tabs of w
                    set t to tab ti of w
                    set u to URL of t
                    if \(cond) then
                        set out to out & (name of t) & "|||" & u & "|||" & (wi as string) & "|||" & (ti as string) & "\\n"
                    end if
                end repeat
            end repeat
            return out
        end tell
        """
        let res = Self.runAppleScriptSync(script)
        if res.errorMessage != nil {
            browserBackoffUntil[bundleID] = Date().addingTimeInterval(60)
            return nil
        }
        guard let raw = res.output, !raw.isEmpty else { return nil }
        return pickBestBrowserTab(
            lines: raw.components(separatedBy: .newlines).filter { !$0.isEmpty },
            appName: "Safari",
            appEnum: .safari,
            isSafari: true,
            previousApp: previousApp,
            previousVolume: previousVolume
        )
    }

    nonisolated private func pickBestBrowserTab(
        lines: [String],
        appName: String,
        appEnum: ActiveMediaApp,
        isSafari: Bool,
        previousApp: ActiveMediaApp,
        previousVolume: Int
    ) -> NowPlayingState? {
        var firstPaused: NowPlayingState? = nil
        // Cap JS probes at 6 tabs per poll to stay lightweight
        for line in lines.prefix(6) {
            let parts = line.components(separatedBy: "|||")
            guard parts.count >= 4 else { continue }
            let cleanTitle = Self.cleanMediaTitle(parts[0])
            let urlStr = parts[1]
            let target = BrowserTabTarget(
                windowIndex: Int(parts[2]) ?? 1,
                tabIndex: Int(parts[3]) ?? 1
            )
            let jsState = queryBrowserPlaybackStateSync(appName: appName, isSafari: isSafari, target: target)
            let candidate = NowPlayingState(
                app: appEnum,
                title: cleanTitle,
                artist: Self.siteLabel(from: urlStr, fallback: appEnum.rawValue),
                artworkURL: Self.youtubeThumbnail(from: urlStr),
                isPlaying: jsState.isPlaying,
                appVolume: previousApp == appEnum ? previousVolume : 80,
                browserTab: target,
                jsBlockedBrowser: jsState.jsBlocked ? appEnum.rawValue : nil
            )
            if jsState.isPlaying {
                return candidate
            }
            if firstPaused == nil {
                firstPaused = candidate
            }
            if jsState.jsBlocked {
                // No need to probe more tabs if Apple Events JS is disabled for this browser
                break
            }
        }
        return firstPaused
    }

    nonisolated private static func cleanMediaTitle(_ raw: String) -> String {
        var s = raw
        for suffix in [" - YouTube Music", " - YouTube", " | Spotify", " - Netflix", " - Twitch", " | SoundCloud"] {
            s = s.replacingOccurrences(of: suffix, with: "")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func siteLabel(from urlStr: String, fallback: String) -> String {
        let lower = urlStr.lowercased()
        if lower.contains("music.youtube.com") { return "YouTube Music" }
        if lower.contains("youtube.com") { return "YouTube" }
        if lower.contains("open.spotify.com") { return "Spotify Web" }
        if lower.contains("music.apple.com") { return "Apple Music Web" }
        if lower.contains("netflix.com") { return "Netflix" }
        if lower.contains("primevideo.com") { return "Prime Video" }
        if lower.contains("hotstar.com") || lower.contains("disneyplus.com") { return "Disney+" }
        if lower.contains("twitch.tv") { return "Twitch" }
        if lower.contains("soundcloud.com") { return "SoundCloud" }
        if lower.contains("tidal.com") { return "TIDAL" }
        if lower.contains("bandcamp.com") { return "Bandcamp" }
        return fallback
    }

    nonisolated private func queryBrowserPlaybackStateSync(
        appName: String,
        isSafari: Bool,
        target: BrowserTabTarget
    ) -> (isPlaying: Bool, jsBlocked: Bool) {
        let js = "(function(){var ms=document.querySelectorAll('video,audio');for(var i=0;i<ms.length;i++){if(!ms[i].paused&&!ms[i].ended)return 'playing';}return ms.length?'paused':'none';})()"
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
        if let comps = URLComponents(string: urlString),
           let vid = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !vid.isEmpty {
            return URL(string: "https://i.ytimg.com/vi/\(vid)/mqdefault.jpg")
        }
        if let range = urlString.range(of: "/shorts/") {
            let tail = urlString[range.upperBound...].split(separator: "?").first.map(String.init) ?? ""
            if !tail.isEmpty {
                return URL(string: "https://i.ytimg.com/vi/\(tail)/mqdefault.jpg")
            }
        }
        return nil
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
        return AppleScriptResult(output: nil, errorMessage: "No matching tab", errorNumber: nil)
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
