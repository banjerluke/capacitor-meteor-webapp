package com.banjerluke.capacitormeteorwebapp;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

final class AssetManifest {

    static final class Entry {
        final String filePath;
        final String urlPath;
        final String fileType;
        final boolean cacheable;
        final String hash;
        final String sourceMapFilePath;
        final String sourceMapUrlPath;

        Entry(
            String filePath,
            String urlPath,
            String fileType,
            boolean cacheable,
            String hash,
            String sourceMapFilePath,
            String sourceMapUrlPath
        ) {
            this.filePath = filePath;
            this.urlPath = urlPath;
            this.fileType = fileType;
            this.cacheable = cacheable;
            this.hash = hash;
            this.sourceMapFilePath = sourceMapFilePath;
            this.sourceMapUrlPath = sourceMapUrlPath;
        }
    }

    final String version;
    final String cordovaCompatibilityVersion;
    final List<Entry> entries;

    AssetManifest(String jsonString) throws WebAppError {
        try {
            JSONObject json = new JSONObject(jsonString);
            String format = json.optString("format", null);
            if (format != null && !"web-program-pre1".equals(format)) {
                throw new WebAppError(
                    WebAppError.Type.INVALID_ASSET_MANIFEST,
                    "The asset manifest format is incompatible: " + format
                );
            }

            version = json.optString("version", null);
            if (version == null) {
                throw new WebAppError(
                    WebAppError.Type.INVALID_ASSET_MANIFEST,
                    "Asset manifest does not have a version"
                );
            }
            // The version names the bundle's directory under the versions directory
            if (!isValidVersion(version)) {
                throw new WebAppError(
                    WebAppError.Type.INVALID_ASSET_MANIFEST,
                    "Asset manifest has an invalid version: " + version
                );
            }

            JSONObject compatibility = json.optJSONObject("cordovaCompatibilityVersions");
            if (compatibility == null) {
                throw new WebAppError(
                    WebAppError.Type.INVALID_ASSET_MANIFEST,
                    "Asset manifest does not have cordovaCompatibilityVersions"
                );
            }

            cordovaCompatibilityVersion = compatibility.optString("android", null);
            if (cordovaCompatibilityVersion == null) {
                throw new WebAppError(
                    WebAppError.Type.INVALID_ASSET_MANIFEST,
                    "Asset manifest does not have a cordovaCompatibilityVersion for android"
                );
            }

            JSONArray manifestEntries = json.optJSONArray("manifest");
            if (manifestEntries == null) {
                entries = Collections.emptyList();
                return;
            }

            List<Entry> parsedEntries = new ArrayList<>(manifestEntries.length());
            for (int i = 0; i < manifestEntries.length(); i++) {
                JSONObject entryJson = manifestEntries.getJSONObject(i);
                if (!"client".equals(entryJson.optString("where", null))) {
                    continue;
                }

                String filePath = entryJson.getString("path");
                String urlPath = entryJson.getString("url");
                String fileType = entryJson.getString("type");
                boolean cacheable = entryJson.getBoolean("cacheable");
                String hash = entryJson.optString("hash", null);
                String sourceMapFilePath = entryJson.optString("sourceMap", null);
                String sourceMapUrlPath = entryJson.optString("sourceMapUrl", null);

                for (String path : new String[] { filePath, sourceMapFilePath }) {
                    if (path != null && !isValidFilePath(path)) {
                        throw new WebAppError(
                            WebAppError.Type.INVALID_ASSET_MANIFEST,
                            "Asset manifest contains an invalid file path: " + path
                        );
                    }
                }

                parsedEntries.add(
                    new Entry(
                        filePath,
                        urlPath,
                        fileType,
                        cacheable,
                        hash,
                        sourceMapFilePath,
                        sourceMapUrlPath
                    )
                );
            }
            entries = Collections.unmodifiableList(parsedEntries);
        } catch (JSONException e) {
            throw new WebAppError(
                WebAppError.Type.INVALID_ASSET_MANIFEST,
                "Error parsing asset manifest",
                e
            );
        }
    }

    /** Rejects empty, absolute, NUL, or traversal paths, including percent-encoded forms. */
    static boolean isValidFilePath(String filePath) {
        return isSafeRelativePath(filePath) && isSafeRelativePath(percentDecode(filePath));
    }

    /** Requires one directory name that is not one of the manager's working directories. */
    static boolean isValidVersion(String version) {
        return !version.isEmpty()
            && !version.equals(".")
            && !version.equals("..")
            && !version.contains("/")
            && version.indexOf(0) == -1
            && !version.equals("Downloading")
            && !version.equals("PartialDownload");
    }

    private static boolean isSafeRelativePath(String path) {
        if (path.isEmpty() || path.startsWith("/") || path.indexOf(0) != -1) {
            return false;
        }
        for (String segment : path.split("/", -1)) {
            if (segment.equals("..")) {
                return false;
            }
        }
        return true;
    }

    /**
     * Decodes valid %XX escapes and leaves malformed ones literal, like android.net.Uri.decode,
     * which local JUnit tests can't call.
     */
    private static String percentDecode(String value) {
        byte[] bytes = value.getBytes(StandardCharsets.UTF_8);
        ByteArrayOutputStream decoded = new ByteArrayOutputStream(bytes.length);
        for (int i = 0; i < bytes.length; i++) {
            if (bytes[i] == '%' && i + 2 < bytes.length) {
                int high = Character.digit(bytes[i + 1], 16);
                int low = Character.digit(bytes[i + 2], 16);
                if (high >= 0 && low >= 0) {
                    decoded.write((high << 4) | low);
                    i += 2;
                    continue;
                }
            }
            decoded.write(bytes[i]);
        }
        return new String(decoded.toByteArray(), StandardCharsets.UTF_8);
    }
}
