import XCTest

@testable import CapacitorMeteorWebAppPlugin

final class AssetBundleManagerCleanupTests: XCTestCase {

    private var rootDir: URL!
    private var versionsDir: URL!
    private var initialDir: URL!
    private var configuration: WebAppConfiguration!
    private var sessionConfig: URLSessionConfiguration!

    private let appId = "test-app-id"
    private let rootUrl = "http://mock.test"
    private let compatibility = "ios-1"

    override func setUp() {
        super.setUp()

        rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meteor-cleanup-\(UUID().uuidString)")
        versionsDir = rootDir.appendingPathComponent("versions")
        initialDir = rootDir.appendingPathComponent("initial")
        try! FileManager.default.createDirectory(at: versionsDir, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(at: initialDir, withIntermediateDirectories: true)

        let suiteName = "MeteorWebApp-Cleanup-\(UUID().uuidString)"
        configuration = WebAppConfiguration(userDefaults: UserDefaults(suiteName: suiteName)!)
        configuration.reset()
        configuration.appId = appId
        configuration.rootURL = URL(string: rootUrl)
        configuration.cordovaCompatibilityVersion = compatibility

        sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: rootDir)
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func createBundle(
        version: String,
        directory: URL,
        parent: AssetBundle? = nil
    ) throws -> AssetBundle {
        let builder = TestBundleBuilder(
            version: version, appId: appId, rootUrl: rootUrl, compatibility: compatibility)
            .addAsset("app/main.js", type: "js", content: "console.log('\(version)');")
        try builder.writeToDirectory(directory)
        return try AssetBundle(directoryURL: directory, parentAssetBundle: parent)
    }

    private func createInitialBundle() throws -> AssetBundle {
        try createBundle(version: "v-initial", directory: initialDir)
    }

    private func createManager(initial: AssetBundle) -> AssetBundleManager {
        AssetBundleManager(
            configuration: configuration,
            versionsDirectoryURL: versionsDir,
            initialAssetBundle: initial,
            sessionConfiguration: sessionConfig)
    }

    func testRemoveAllDownloadedAssetBundlesExceptFor_removesOlderVersions() throws {
        let v1 = "v-cleanup-1"
        let v2 = "v-cleanup-2"

        let initial = try createInitialBundle()
        _ = try createBundle(version: v1, directory: versionsDir.appendingPathComponent(v1), parent: initial)
        _ = try createBundle(version: v2, directory: versionsDir.appendingPathComponent(v2), parent: initial)

        let manager = createManager(initial: initial)
        let keep = try XCTUnwrap(manager.downloadedAssetBundleWithVersion(v2))

        try manager.removeAllDownloadedAssetBundlesExceptFor { [keep] }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(v1).path),
            "Older version should be removed")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(v2).path),
            "Kept version should remain")
    }

    func testRemoveAllDownloadedAssetBundlesExceptFor_forgetsBundlesWhoseDirectoryIsGone() throws {
        let gone = "v-cleanup-gone"
        let old = "v-cleanup-old"
        let current = "v-cleanup-current"

        let initial = try createInitialBundle()
        for version in [gone, old, current] {
            _ = try createBundle(
                version: version, directory: versionsDir.appendingPathComponent(version), parent: initial)
        }
        let manager = createManager(initial: initial)
        let keep = try XCTUnwrap(manager.downloadedAssetBundleWithVersion(current))
        try FileManager.default.removeItem(at: versionsDir.appendingPathComponent(gone))

        XCTAssertNoThrow(try manager.removeAllDownloadedAssetBundlesExceptFor { [keep] })

        XCTAssertNil(manager.downloadedAssetBundleWithVersion(gone))
        XCTAssertNil(manager.downloadedAssetBundleWithVersion(old))
        XCTAssertFalse(FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(old).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(current).path))
    }

    func testDownloadedAssetBundleToBoot_serverRolledBackToInitialVersion() throws {
        let initial = try createInitialBundle()
        let good = "v-good"
        _ = try createBundle(version: good, directory: versionsDir.appendingPathComponent(good), parent: initial)
        configuration.lastKnownGoodVersion = good
        configuration.lastDownloadedVersion = initial.version

        XCTAssertNil(
            createManager(initial: initial).downloadedAssetBundleToBoot(),
            "A rollback to the initial version should boot it even with a last known good download")
    }

    func testDownloadedAssetBundleToBoot_fallsBackToLastKnownGoodThenInitial() throws {
        let good = "v-good"
        let lastDownloaded = "v-last-downloaded"

        let initial = try createInitialBundle()
        _ = try createBundle(version: good, directory: versionsDir.appendingPathComponent(good), parent: initial)
        configuration.lastKnownGoodVersion = good
        configuration.lastDownloadedVersion = lastDownloaded

        XCTAssertEqual(
            createManager(initial: initial).downloadedAssetBundleToBoot()?.version, good,
            "A missing last downloaded bundle should fall back to the last known good one")

        let lastDownloadedDir = versionsDir.appendingPathComponent(lastDownloaded)
        _ = try createBundle(version: lastDownloaded, directory: lastDownloadedDir, parent: initial)
        XCTAssertEqual(
            createManager(initial: initial).downloadedAssetBundleToBoot()?.version, lastDownloaded,
            "The last downloaded bundle should boot when both bundles are usable")

        try FileManager.default.removeItem(at: lastDownloadedDir.appendingPathComponent("index.html"))
        XCTAssertEqual(
            createManager(initial: initial).downloadedAssetBundleToBoot()?.version, good,
            "An unusable last downloaded bundle should fall back to the last known good one")

        try FileManager.default.removeItem(
            at: versionsDir.appendingPathComponent(good).appendingPathComponent("index.html"))
        XCTAssertNil(
            createManager(initial: initial).downloadedAssetBundleToBoot(),
            "With neither bundle usable, the initial bundle should boot")
    }

    func testLoadDownloadedAssetBundles_discoversValidVersionFromDisk() throws {
        let version = "v-discover"

        let initial = try createInitialBundle()
        _ = try createBundle(
            version: version,
            directory: versionsDir.appendingPathComponent(version),
            parent: initial)

        let manager = createManager(initial: initial)
        let discovered = manager.downloadedAssetBundleWithVersion(version)

        XCTAssertNotNil(discovered, "Manager should discover pre-existing version on disk")
        XCTAssertEqual(discovered?.version, version)
    }

    func testLoadDownloadedAssetBundles_skipsSpecialDirectoriesAndCorruptBundle() throws {
        let initial = try createInitialBundle()

        _ = try createBundle(
            version: "v-valid",
            directory: versionsDir.appendingPathComponent("v-valid"),
            parent: initial)
        // Work directories hold ordinary bundles; discovery must skip them by name
        _ = try createBundle(
            version: "v-partial",
            directory: versionsDir.appendingPathComponent("PartialDownload"),
            parent: initial)
        _ = try createBundle(
            version: "v-downloading",
            directory: versionsDir.appendingPathComponent("Downloading"),
            parent: initial)

        let corruptDir = versionsDir.appendingPathComponent("v-corrupt")
        try FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try "{not-json}".write(
            to: corruptDir.appendingPathComponent("program.json"),
            atomically: true,
            encoding: .utf8)
        try "<html><body>invalid</body></html>".write(
            to: corruptDir.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8)

        let manager = createManager(initial: initial)

        XCTAssertNotNil(manager.downloadedAssetBundleWithVersion("v-valid"))
        XCTAssertNil(
            manager.downloadedAssetBundleWithVersion("PartialDownload"),
            "PartialDownload directory should be ignored by discovery")
        XCTAssertNil(
            manager.downloadedAssetBundleWithVersion("Downloading"),
            "Downloading directory should be ignored by discovery")
        XCTAssertNil(
            manager.downloadedAssetBundleWithVersion("v-corrupt"),
            "Corrupt bundle should be skipped during discovery")
    }
}
