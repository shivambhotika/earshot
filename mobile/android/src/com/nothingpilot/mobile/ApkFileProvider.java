package com.nothingpilot.mobile;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileNotFoundException;

/**
 * Minimal, zero-dependency ContentProvider that exposes ONLY the SHA-256-verified
 * OTA APK at `<cacheDir>/ota/update.apk` to Android's package installer.
 */
public final class ApkFileProvider extends ContentProvider {
    public static final String AUTHORITY = "com.nothingpilot.mobile.ota";

    public static Uri uriForUpdateApk() {
        return Uri.parse("content://" + AUTHORITY + "/update.apk");
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (getContext() == null || uri == null || !"/update.apk".equals(uri.getPath())) {
            throw new FileNotFoundException("Unsupported URI");
        }
        File file = new File(new File(getContext().getCacheDir(), "ota"), "update.apk");
        if (!file.exists()) {
            throw new FileNotFoundException("Update APK not downloaded");
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override
    public String getType(Uri uri) {
        return "application/vnd.android.package-archive";
    }

    @Override
    public Cursor query(Uri uri, String[] p, String s, String[] sa, String so) { return null; }

    @Override
    public Uri insert(Uri uri, ContentValues values) { return null; }

    @Override
    public int delete(Uri uri, String s, String[] sa) { return 0; }

    @Override
    public int update(Uri uri, ContentValues v, String s, String[] sa) { return 0; }
}
