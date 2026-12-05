package com.banjerluke.capacitormeteorwebapp;

import org.json.JSONObject;
import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

public class AssetManifestTest {

    @Test
    public void parsesClientEntriesOnly() throws Exception {
        String manifestJson = "{"
            + "\"format\":\"web-program-pre1\","
            + "\"version\":\"v2\","
            + "\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},"
            + "\"manifest\":["
            + "{\"where\":\"server\",\"path\":\"server.js\",\"url\":\"/server.js\",\"type\":\"js\",\"cacheable\":false},"
            + "{\"where\":\"client\",\"path\":\"app.js\",\"url\":\"/app.js\",\"type\":\"js\",\"cacheable\":true,\"hash\":\"0123456789012345678901234567890123456789\"}"
            + "]"
            + "}";

        AssetManifest manifest = new AssetManifest(manifestJson);
        assertEquals("v2", manifest.version);
        assertEquals("android-1", manifest.cordovaCompatibilityVersion);
        assertEquals(1, manifest.entries.size());
        AssetManifest.Entry entry = manifest.entries.get(0);
        assertEquals("app.js", entry.filePath);
        assertEquals("/app.js", entry.urlPath);
        assertEquals("js", entry.fileType);
        assertTrue(entry.cacheable);
        assertEquals("0123456789012345678901234567890123456789", entry.hash);
        assertNull(entry.sourceMapFilePath);
        assertNull(entry.sourceMapUrlPath);
    }

    @Test
    public void throwsOnMissingVersion() {
        String manifestJson = "{"
            + "\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},"
            + "\"manifest\":[]"
            + "}";

        assertInvalidManifest(manifestJson);
    }

    @Test
    public void throwsOnIncompatibleFormat() {
        String manifestJson = "{"
            + "\"format\":\"web-program-pre2\","
            + "\"version\":\"v1\","
            + "\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},"
            + "\"manifest\":[]"
            + "}";

        assertInvalidManifest(manifestJson);
    }

    @Test
    public void throwsOnMissingCompatibilityObject() {
        String manifestJson = "{"
            + "\"version\":\"v1\","
            + "\"manifest\":[]"
            + "}";

        assertInvalidManifest(manifestJson);
    }

    @Test
    public void throwsOnMissingAndroidCompatibilityVersion() {
        String manifestJson = "{"
            + "\"version\":\"v1\","
            + "\"cordovaCompatibilityVersions\":{\"ios\":\"ios-1\"},"
            + "\"manifest\":[]"
            + "}";

        assertInvalidManifest(manifestJson);
    }

    @Test
    public void throwsOnInvalidJson() {
        String manifestJson = "{\"version\":\"v1\"";

        assertInvalidManifest(manifestJson);
    }

    @Test
    public void acceptsMeteorStyleVersionsAndPaths() {
        for (String version : new String[] { "a1b2c3d4e5f6", "v-1.2.3", "..hidden", "Downloading2" }) {
            assertTrue(version, AssetManifest.isValidVersion(version));
        }
        for (String path : new String[] {
            "app/app.js",
            "packages/meteor.js",
            "app/some file.png",
            "app/100%.png",
            "app/..hidden/x.js",
            "app/a..b.js",
            "app/%2e%2e.js",
        }) {
            assertTrue(path, AssetManifest.isValidFilePath(path));
        }
    }

    @Test
    public void rejectsVersionsThatAreNotOneSafeDirectoryName() {
        for (String version : new String[] {
            "",
            ".",
            "..",
            "/",
            "a/b",
            "../x",
            "/abs",
            "v1\u0000",
            "Downloading",
            "PartialDownload",
        }) {
            assertFalse(version, AssetManifest.isValidVersion(version));
            assertInvalidManifest(manifestWithVersion(version), "invalid version");
        }
    }

    @Test
    public void rejectsTraversalAbsoluteAndNulPathsIncludingEncodedForms() {
        for (String path : new String[] {
            "",
            "/etc/passwd",
            "..",
            "../x",
            "app/../../x",
            "app/..",
            "app\u0000.js",
            "%2e%2e/x",
            "%2E%2E/x",
            ".%2e/x",
            "app%2f..%2f..%2fx",
            "%2fetc/passwd",
            "app%00.js",
            "%2e%2e/%zz",
        }) {
            assertFalse(path, AssetManifest.isValidFilePath(path));
        }
    }

    @Test
    public void throwsOnInvalidAssetOrSourceMapPath() {
        assertInvalidManifest(manifestWithEntry("../escape.js", null), "invalid file path");
        assertInvalidManifest(manifestWithEntry("%2e%2e/escape.js", null), "invalid file path");
        assertInvalidManifest(manifestWithEntry("app/main.js", "/abs/main.js.map"), "invalid file path");
        assertInvalidManifest(manifestWithEntry("app/main.js", "app/../../main.js.map"), "invalid file path");
    }

    private static String manifestWithVersion(String version) {
        return "{\"version\":" + JSONObject.quote(version)
            + ",\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},\"manifest\":[]}";
    }

    private static String manifestWithEntry(String path, String sourceMap) {
        String sourceMapField = sourceMap == null ? "" : ",\"sourceMap\":" + JSONObject.quote(sourceMap);
        return "{\"version\":\"v1\",\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},\"manifest\":["
            + "{\"where\":\"client\",\"path\":" + JSONObject.quote(path)
            + ",\"url\":\"/main.js\",\"type\":\"js\",\"cacheable\":true"
            + sourceMapField
            + "}]}";
    }

    private static void assertInvalidManifest(String manifestJson) {
        assertInvalidManifest(manifestJson, null);
    }

    private static void assertInvalidManifest(String manifestJson, String messageFragment) {
        try {
            new AssetManifest(manifestJson);
        } catch (WebAppError error) {
            assertEquals(WebAppError.Type.INVALID_ASSET_MANIFEST, error.getType());
            if (messageFragment != null) {
                assertTrue(error.getMessage(), error.getMessage().contains(messageFragment));
            }
            return;
        }

        throw new AssertionError("Expected WebAppError for invalid manifest");
    }

    @Test
    public void parsesOptionalFieldsAsNull() throws Exception {
        String manifestJson = "{"
            + "\"version\":\"v1\","
            + "\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},"
            + "\"manifest\":[{\"where\":\"client\",\"path\":\"app.js\",\"url\":\"/app.js\",\"type\":\"js\",\"cacheable\":true}]"
            + "}";

        AssetManifest manifest = new AssetManifest(manifestJson);
        AssetManifest.Entry entry = manifest.entries.get(0);
        assertNull(entry.hash);
        assertNull(entry.sourceMapFilePath);
        assertNull(entry.sourceMapUrlPath);
    }

    @Test
    public void parsesSourceMapFieldsWhenPresent() throws Exception {
        String manifestJson = "{"
            + "\"version\":\"v3\","
            + "\"cordovaCompatibilityVersions\":{\"android\":\"android-1\"},"
            + "\"manifest\":[{"
            + "\"where\":\"client\","
            + "\"path\":\"app/main.js\","
            + "\"url\":\"/app/main.js\","
            + "\"type\":\"js\","
            + "\"cacheable\":true,"
            + "\"hash\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\","
            + "\"sourceMap\":\"app/main.js.map\","
            + "\"sourceMapUrl\":\"/app/main.js.map\""
            + "}]"
            + "}";

        AssetManifest manifest = new AssetManifest(manifestJson);
        assertEquals(1, manifest.entries.size());

        AssetManifest.Entry entry = manifest.entries.get(0);
        assertEquals("app/main.js", entry.filePath);
        assertEquals("/app/main.js", entry.urlPath);
        assertEquals("js", entry.fileType);
        assertTrue(entry.cacheable);
        assertEquals("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", entry.hash);
        assertEquals("app/main.js.map", entry.sourceMapFilePath);
        assertEquals("/app/main.js.map", entry.sourceMapUrlPath);
    }
}
