import XCTest

@testable import CapacitorMeteorWebAppPlugin

final class AssetManifestTests: XCTestCase {

    private func manifestData(_ json: String) -> Data {
        return json.data(using: .utf8)!
    }

    private func assertInvalidManifest(
        data: Data,
        reasonContains expectedReasonFragment: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try AssetManifest(data: data)
            XCTFail("Expected invalid asset manifest error", file: file, line: line)
        } catch let error as WebAppError {
            guard case .invalidAssetManifest(let reason, _) = error else {
                XCTFail("Expected .invalidAssetManifest, got \(error)", file: file, line: line)
                return
            }
            if let expectedReasonFragment {
                XCTAssertTrue(
                    reason.contains(expectedReasonFragment),
                    "Expected reason to contain '\(expectedReasonFragment)', got '\(reason)'",
                    file: file,
                    line: line)
            }
        } catch {
            XCTFail("Expected WebAppError, got \(error)", file: file, line: line)
        }
    }

    private func assertInvalidManifest(
        json: String,
        reasonContains expectedReasonFragment: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertInvalidManifest(
            data: manifestData(json),
            reasonContains: expectedReasonFragment,
            file: file,
            line: line)
    }

    // MARK: - Parsing

    func testParsesClientEntriesOnly() throws {
        let json = """
        {
            "version": "v1",
            "cordovaCompatibilityVersions": {"ios": "ios-1"},
            "manifest": [
                {"where": "client", "path": "app.js", "url": "/app.js", "type": "js", "cacheable": true, "hash": "abc123"},
                {"where": "internal", "path": "packages.js", "url": "/packages.js", "type": "js", "cacheable": true, "hash": "def456"},
                {"where": "server", "path": "server.js", "url": "/server.js", "type": "js", "cacheable": true, "hash": "ghi789"},
                {"where": "client", "path": "style.css", "url": "/style.css", "type": "css", "cacheable": true, "hash": "jkl012"}
            ]
        }
        """
        let manifest = try AssetManifest(data: manifestData(json))

        // Only "client" entries should be parsed
        XCTAssertEqual(manifest.entries.count, 2)
        XCTAssertEqual(manifest.entries[0].filePath, "app.js")
        XCTAssertEqual(manifest.entries[1].filePath, "style.css")
    }

    func testThrowsOnMissingVersion() {
        let json = """
        {
            "cordovaCompatibilityVersions": {"ios": "ios-1"},
            "manifest": []
        }
        """
        assertInvalidManifest(json: json, reasonContains: "version")
    }

    func testThrowsOnMissingCordovaCompatibilityVersion() {
        let json = """
        {
            "version": "v1",
            "cordovaCompatibilityVersions": {"android": "android-1"},
            "manifest": []
        }
        """
        assertInvalidManifest(json: json, reasonContains: "cordovaCompatibilityVersion")
    }

    func testThrowsOnMissingCordovaCompatibilityVersionsObject() {
        let json = """
        {
            "version": "v1",
            "manifest": []
        }
        """
        assertInvalidManifest(json: json, reasonContains: "cordovaCompatibilityVersion")
    }

    func testThrowsOnIncompatibleFormat() {
        let json = """
        {
            "format": "web-program-pre2",
            "version": "v1",
            "cordovaCompatibilityVersions": {"ios": "ios-1"},
            "manifest": []
        }
        """
        assertInvalidManifest(json: json, reasonContains: "incompatible")
    }

    func testThrowsOnInvalidJSON() {
        assertInvalidManifest(
            data: Data("{\"version\":\"v1\"".utf8),
            reasonContains: "Error parsing asset manifest")
    }

    func testParsesHashAndSourceMapFields() throws {
        let json = """
        {
            "version": "v1",
            "cordovaCompatibilityVersions": {"ios": "ios-1"},
            "manifest": [
                {
                    "where": "client",
                    "path": "app.js",
                    "url": "/app.js",
                    "type": "js",
                    "cacheable": true,
                    "hash": "abc123def456",
                    "sourceMap": "app.js.map",
                    "sourceMapUrl": "/app.js.map"
                }
            ]
        }
        """
        let manifest = try AssetManifest(data: manifestData(json))

        XCTAssertEqual(manifest.entries.count, 1)
        let entry = manifest.entries[0]
        XCTAssertEqual(entry.hash, "abc123def456")
        XCTAssertEqual(entry.sourceMapPath, "app.js.map")
        XCTAssertEqual(entry.sourceMapURLPath, "/app.js.map")
    }

    func testParsesMissingHashAsNil_hashIsOptionalByDesign() throws {
        let json = """
        {
            "version": "v1",
            "cordovaCompatibilityVersions": {"ios": "ios-1"},
            "manifest": [
                {
                    "where": "client",
                    "path": "app.js",
                    "url": "/app.js",
                    "type": "js",
                    "cacheable": true
                }
            ]
        }
        """
        let manifest = try AssetManifest(data: manifestData(json))

        XCTAssertEqual(manifest.entries.count, 1)
        let entry = manifest.entries[0]
        // hash is intentionally optional - assets without hashes skip cache validation.
        XCTAssertNil(entry.hash)
        XCTAssertNil(entry.sourceMapPath)
        XCTAssertNil(entry.sourceMapURLPath)
    }

    // MARK: - Version and path validation

    private func manifestData(version: String = "v1", entry: [String: Any]? = nil) throws -> Data {
        let json: [String: Any] = [
            "version": version,
            "cordovaCompatibilityVersions": ["ios": "ios-1"],
            "manifest": entry.map { [$0] } ?? []
        ]
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func entry(path: String, sourceMap: String? = nil) -> [String: Any] {
        var entry: [String: Any] = [
            "where": "client", "path": path, "url": "/main.js", "type": "js", "cacheable": true
        ]
        entry["sourceMap"] = sourceMap
        return entry
    }

    func testAcceptsMeteorStyleVersionsAndPaths() throws {
        for version in ["a1b2c3d4e5f6", "v-1.2.3", "..hidden", "Downloading2"] {
            XCTAssertTrue(AssetManifest.isValidVersion(version), version)
            XCTAssertEqual(try AssetManifest(data: try manifestData(version: version)).version, version)
        }
        for path in [
            "app/app.js", "packages/meteor.js", "app/some file.png", "app/100%.png",
            "app/..hidden/x.js", "app/a..b.js", "%2e%2e/x.js"
        ] {
            XCTAssertTrue(AssetManifest.isValidFilePath(path), path)
            XCTAssertEqual(try AssetManifest(data: try manifestData(entry: entry(path: path))).entries.count, 1)
        }
    }

    func testPercentEncodedTraversalStaysInsideBundleDirectory() {
        // File URL APIs append the path literally, so this names a directory called "%2e%2e"
        let bundleURL = URL(fileURLWithPath: "/tmp/bundle", isDirectory: true)
        let fileURL = bundleURL.appendingPathComponent("%2e%2e/escape.js").standardizedFileURL
        XCTAssertEqual(fileURL.path, "/tmp/bundle/%2e%2e/escape.js")
    }

    func testRejectsVersionsThatAreNotOneSafeDirectoryName() throws {
        for version in ["", ".", "..", "/", "a/b", "../x", "/abs", "v1\0", "Downloading", "PartialDownload"] {
            XCTAssertFalse(AssetManifest.isValidVersion(version), version)
            assertInvalidManifest(data: try manifestData(version: version), reasonContains: "invalid version")
        }
    }

    func testRejectsTraversalAbsoluteAndNulPaths() throws {
        for path in ["", "/etc/passwd", "..", "../x", "app/../../x", "app/..", "app\0.js"] {
            XCTAssertFalse(AssetManifest.isValidFilePath(path), path)
            assertInvalidManifest(
                data: try manifestData(entry: entry(path: path)), reasonContains: "invalid file path")
        }
    }

    func testRejectsInvalidSourceMapPath() throws {
        for sourceMap in ["/abs/main.js.map", "app/../../main.js.map"] {
            assertInvalidManifest(
                data: try manifestData(entry: entry(path: "app/main.js", sourceMap: sourceMap)),
                reasonContains: "invalid file path")
        }
    }
}
