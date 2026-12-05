package com.nothingpilot.mobile;

import android.content.ComponentName;
import android.content.Context;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.service.notification.NotificationListenerService;
import android.view.KeyEvent;
import java.util.List;

/**
 * Part 4: Opt-in MediaSessionManager observer & remote control helper.
 * Non-Intrusive Defaults: NEVER prompts for Notification Access automatically.
 * When Notification Access is granted by the user, reads real track title/artist/app;
 * otherwise falls back cleanly to AudioManager.isMusicActive() and AudioManager media key dispatch.
 */
public class PilotMediaSessionListener extends NotificationListenerService {
    public static final class MediaSnapshot {
        public final boolean isPlaying;
        public final String title;
        public final String artist;
        public final String app;

        public MediaSnapshot(boolean isPlaying, String title, String artist, String app) {
            this.isPlaying = isPlaying;
            this.title = title == null ? "" : title;
            this.artist = artist == null ? "" : artist;
            this.app = app == null ? "Phone" : app;
        }
    }

    public static MediaSnapshot readCurrentMedia(Context ctx) {
        try {
            MediaSessionManager msm = (MediaSessionManager) ctx.getSystemService(Context.MEDIA_SESSION_SERVICE);
            if (msm != null) {
                ComponentName comp = new ComponentName(ctx, PilotMediaSessionListener.class);
                List<MediaController> controllers = msm.getActiveSessions(comp);
                for (MediaController mc : controllers) {
                    PlaybackState ps = mc.getPlaybackState();
                    boolean active = ps != null && ps.getState() == PlaybackState.STATE_PLAYING;
                    if (active) {
                        MediaMetadata meta = mc.getMetadata();
                        String title = meta != null ? String.valueOf(meta.getText(MediaMetadata.METADATA_KEY_TITLE) != null ? meta.getText(MediaMetadata.METADATA_KEY_TITLE) : "") : "";
                        String artist = meta != null ? String.valueOf(meta.getText(MediaMetadata.METADATA_KEY_ARTIST) != null ? meta.getText(MediaMetadata.METADATA_KEY_ARTIST) : "") : "";
                        String pkg = mc.getPackageName() != null ? shortAppLabel(mc.getPackageName()) : "Phone";
                        return new MediaSnapshot(true, title.isEmpty() ? "Playing on Phone" : title, artist.isEmpty() ? "Dual Link" : artist, pkg);
                    }
                }
            }
        } catch (SecurityException ignored) {
            // Notification listener not enabled — expected by default!
        } catch (Throwable ignored) {}

        AudioManager am = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
        boolean playing = am != null && am.isMusicActive();
        return new MediaSnapshot(playing, "Playing on Phone", "Dual Link", "Phone");
    }

    public static void executeMediaCommand(Context ctx, String cmd) {
        if (cmd == null || cmd.isEmpty()) return;
        try {
            MediaSessionManager msm = (MediaSessionManager) ctx.getSystemService(Context.MEDIA_SESSION_SERVICE);
            if (msm != null) {
                ComponentName comp = new ComponentName(ctx, PilotMediaSessionListener.class);
                List<MediaController> controllers = msm.getActiveSessions(comp);
                if (!controllers.isEmpty()) {
                    MediaController.TransportControls tc = controllers.get(0).getTransportControls();
                    PlaybackState ps = controllers.get(0).getPlaybackState();
                    boolean isPlaying = ps != null && ps.getState() == PlaybackState.STATE_PLAYING;
                    if ("playPause".equals(cmd)) {
                        if (isPlaying) tc.pause(); else tc.play();
                        return;
                    } else if ("next".equals(cmd)) {
                        tc.skipToNext();
                        return;
                    } else if ("previous".equals(cmd)) {
                        tc.skipToPrevious();
                        return;
                    }
                }
            }
        } catch (Throwable ignored) {}

        // Fallback: dispatch standard Android AudioManager media key event (no special permission required!)
        AudioManager am = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
        if (am == null) return;
        int keyCode = KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE;
        if ("next".equals(cmd)) keyCode = KeyEvent.KEYCODE_MEDIA_NEXT;
        else if ("previous".equals(cmd)) keyCode = KeyEvent.KEYCODE_MEDIA_PREVIOUS;
        am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, keyCode));
        am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, keyCode));
    }

    private static String shortAppLabel(String pkg) {
        String lower = pkg.toLowerCase();
        if (lower.contains("spotify")) return "Spotify";
        if (lower.contains("apple.android.music")) return "Apple Music";
        if (lower.contains("youtube.music") || lower.contains("apps.youtube.music")) return "YT Music";
        if (lower.contains("youtube")) return "YouTube";
        if (lower.contains("pocketcasts")) return "Pocket Casts";
        return "Phone";
    }
}
