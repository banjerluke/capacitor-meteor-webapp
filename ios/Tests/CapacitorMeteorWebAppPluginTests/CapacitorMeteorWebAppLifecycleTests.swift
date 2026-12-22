import WebKit
import XCTest

@testable import CapacitorMeteorWebAppPlugin

@available(iOS 13.0, *)
final class CapacitorMeteorWebAppLifecycleTests: XCTestCase {

    private var rootDir: URL!
    private var versionsDir: URL!
    private var servingDir: URL!
    private var initialDir: URL!
    private var configuration: WebAppConfiguration!
    private var sessionConfig: URLSessionConfiguration!

    private let appId = "test-app-id"
    private let rootUrl = "http://mock.test"
    private let compatibility = "ios-1"

    override func setUp() {
        super.setUp()

        rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meteor-app-lifecycle-\(UUID().uuidString)")
        versionsDir = rootDir.appendingPathComponent("versions")
        servingDir = rootDir.appendingPathComponent("serving")
        initialDir = rootDir.appendingPathComponent("initial")

        try! FileManager.default.createDirectory(at: versionsDir, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(at: servingDir, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(at: initialDir, withIntermediateDirectories: true)

        let suiteName = "MeteorWebApp-Lifecycle-\(UUID().uuidString)"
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

    private func createManager(initial: AssetBundle) -> AssetBundleManager {
        AssetBundleManager(
            configuration: configuration,
            versionsDirectoryURL: versionsDir,
            initialAssetBundle: initial,
            sessionConfiguration: sessionConfig)
    }

    private func assertEventually(
        _ message: String,
        timeout: TimeInterval = 5.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTFail(message, file: file, line: line)
    }

    func testStartupDidComplete_marksCurrentAsGoodAndCleansOlderVersions() throws {
        let v1 = "v-cleanup-1"
        let v2 = "v-cleanup-2"

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        _ = try createBundle(version: v1, directory: versionsDir.appendingPathComponent(v1), parent: initial)
        _ = try createBundle(version: v2, directory: versionsDir.appendingPathComponent(v2), parent: initial)

        let manager = createManager(initial: initial)
        let current = try XCTUnwrap(manager.downloadedAssetBundleWithVersion(v2))
        let app = CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: current,
            servingDirectoryURL: servingDir)

        let callback = expectation(description: "startup callback")
        var callbackError: Error?
        app.startupDidComplete { error in
            callbackError = error
            callback.fulfill()
        }
        wait(for: [callback], timeout: 5)

        XCTAssertNil(callbackError)
        XCTAssertEqual(configuration.lastKnownGoodVersion, v2)

        let v1Dir = versionsDir.appendingPathComponent(v1)
        let v2Dir = versionsDir.appendingPathComponent(v2)
        assertEventually("Expected older bundle to be removed and current bundle retained") {
            !FileManager.default.fileExists(atPath: v1Dir.path)
                && FileManager.default.fileExists(atPath: v2Dir.path)
        }
    }

    func testStartupDidComplete_withoutSwitch_keepsPendingBundle() throws {
        let old = "v-old"
        let current = "v-current"
        let pending = "v-pending"

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        for version in [old, current, pending] {
            _ = try createBundle(
                version: version, directory: versionsDir.appendingPathComponent(version), parent: initial)
        }

        // The page reloaded on the current bundle while another was pending, and reports startup.
        let manager = createManager(initial: initial)
        let app = CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: try XCTUnwrap(manager.downloadedAssetBundleWithVersion(current)),
            pendingAssetBundle: try XCTUnwrap(manager.downloadedAssetBundleWithVersion(pending)),
            servingDirectoryURL: servingDir)

        let callback = expectation(description: "startup callback")
        app.startupDidComplete { _ in callback.fulfill() }
        wait(for: [callback], timeout: 5)

        assertEventually("Expected the superseded bundle to be removed") {
            !FileManager.default.fileExists(atPath: self.versionsDir.appendingPathComponent(old).path)
        }
        // Waits out the rest of the cleanup, which holds the manager's queue.
        _ = manager.downloadedAssetBundleWithVersion(pending)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(current).path))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: versionsDir.appendingPathComponent(pending).path),
            "Startup without a switch should keep the pending bundle")
        XCTAssertTrue(app.isUpdateAvailable())
    }

    func testStartupDidComplete_downloadFinishesBeforeCleanup_keepsNewPendingBundle() throws {
        let old = "v-old"
        let version = "v-finishing"
        _ = try createBundle(version: old, directory: versionsDir.appendingPathComponent(old))
        let app = try createAppWithUpdate(version: version)
        let manager = try XCTUnwrap(app.assetBundleManager)
        XCTAssertNotNil(manager.downloadedAssetBundleWithVersion(old))

        // The manager holds its queue until the delegate returns. Schedule cleanup now,
        // then let the app learn of the download before cleanup can take the queue.
        let delegate = TestManagerDelegate()
        manager.delegate = delegate
        delegate.onFinish = { bundle in
            app.startupDidComplete { error in XCTAssertNil(error) }
            app.assetBundleManager(manager, didFinishDownloadingBundle: bundle)
        }
        withExtendedLifetime(delegate) {
            checkForUpdates(app, expecting: version)
        }

        // The lookup takes the same queue, so once the old bundle is gone cleanup has finished.
        assertEventually("Expected cleanup to remove the old bundle") {
            manager.downloadedAssetBundleWithVersion(old) == nil
        }
        XCTAssertNotNil(manager.downloadedAssetBundleWithVersion(version))
        XCTAssertTrue(app.isUpdateAvailable())
    }

    private func createAppWithUpdate(version: String) throws -> CapacitorMeteorWebApp {
        MockURLProtocol.routes = TestBundleBuilder(
            version: version, appId: appId, rootUrl: rootUrl, compatibility: compatibility)
            .addAsset("app/main.js", type: "js", content: "console.log('\(version)');")
            .buildRoutes(basePath: "/__cordova")

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        return CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: createManager(initial: initial),
            currentAssetBundle: initial,
            servingDirectoryURL: servingDir)
    }

    private func checkForUpdates(_ app: CapacitorMeteorWebApp, expecting version: String) {
        let update = expectation(forNotification: .meteorWebappUpdateAvailable, object: nil) { note in
            note.userInfo?["version"] as? String == version
        }
        app.checkForUpdates { error in XCTAssertNil(error) }
        wait(for: [update], timeout: 5)
        XCTAssertTrue(app.isUpdateAvailable())
    }

    func testCheckForUpdates_pendingVersionPostsUpdateAvailableAgainWithoutDownloading() throws {
        let version = "v-pending"
        let app = try createAppWithUpdate(version: version)
        checkForUpdates(app, expecting: version)
        let requestCount = MockURLProtocol.requestedPaths.count

        checkForUpdates(app, expecting: version)
        XCTAssertEqual(Array(MockURLProtocol.requestedPaths.dropFirst(requestCount)), ["/__cordova/manifest.json"])
    }

    func testPendingBundleWhoseFilesAreGone_isNotAvailableAndIsDownloadedAgain() throws {
        let pendingVersion = "v-gone"
        let pendingIndex = versionsDir.appendingPathComponent(pendingVersion)
            .appendingPathComponent("index.html")
        let app = try createAppWithUpdate(version: pendingVersion)
        checkForUpdates(app, expecting: pendingVersion)

        try FileManager.default.removeItem(at: pendingIndex.deletingLastPathComponent())
        XCTAssertFalse(app.isUpdateAvailable())

        let reload = expectation(description: "reload callback")
        app.reload { error in
            defer { reload.fulfill() }
            guard case .noPendingVersion? = error as? HotCodePushError else {
                return XCTFail("Expected no pending version, got \(String(describing: error))")
            }
        }
        wait(for: [reload], timeout: 5)

        checkForUpdates(app, expecting: pendingVersion)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingIndex.path))
    }

    func testDidFinishDownloadingBundle_setsPendingAndPostsUpdateAvailable() throws {
        let pendingVersion = "v-pending"

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        let manager = createManager(initial: initial)
        let app = CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: initial,
            servingDirectoryURL: servingDir)

        let pendingBundle = try createBundle(
            version: pendingVersion,
            directory: versionsDir.appendingPathComponent(pendingVersion),
            parent: initial)

        let notification = expectation(forNotification: .meteorWebappUpdateAvailable, object: nil) {
            note in
            let version = note.userInfo?["version"] as? String
            return version == pendingVersion
        }

        app.assetBundleManager(manager, didFinishDownloadingBundle: pendingBundle)
        wait(for: [notification], timeout: 3)

        XCTAssertEqual(configuration.lastDownloadedVersion, pendingVersion)
        XCTAssertTrue(app.isUpdateAvailable())
    }

    func testReload_switchesToPendingVersionAndUpdatesServingPath() throws {
        let pendingVersion = "v-reload"

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        let manager = createManager(initial: initial)
        let bridge = TestCapacitorBridge()
        let app = CapacitorMeteorWebApp(
            capacitorBridge: bridge,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: initial,
            servingDirectoryURL: servingDir)

        let pendingBundle = try createBundle(
            version: pendingVersion,
            directory: versionsDir.appendingPathComponent(pendingVersion),
            parent: initial)
        app.assetBundleManager(manager, didFinishDownloadingBundle: pendingBundle)
        XCTAssertTrue(app.isUpdateAvailable())

        let reloadDone = expectation(description: "reload callback")
        var reloadError: Error?
        app.reload { error in
            reloadError = error
            reloadDone.fulfill()
        }
        wait(for: [reloadDone], timeout: 10)

        XCTAssertNil(reloadError)
        XCTAssertEqual(app.getCurrentVersion(), pendingVersion)
        XCTAssertFalse(app.isUpdateAvailable())

        let servingVersionDir = servingDir.appendingPathComponent(pendingVersion)
        XCTAssertTrue(FileManager.default.fileExists(atPath: servingVersionDir.path))
        XCTAssertEqual(bridge.reloadCount, 1)
        XCTAssertEqual(bridge.serverBasePaths.last, servingVersionDir.path)
    }

    func testReload_downloadFinishesDuringSwitch_keepsNewPendingBundle() throws {
        let initial = try createBundle(version: "v-initial", directory: initialDir)
        let target = try createBundle(
            version: "v-target", directory: versionsDir.appendingPathComponent("v-target"), parent: initial)
        let next = try createBundle(
            version: "v-next", directory: versionsDir.appendingPathComponent("v-next"), parent: initial)
        let manager = createManager(initial: initial)
        let app = CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: initial,
            pendingAssetBundle: target,
            servingDirectoryURL: servingDir)

        // Make the switch write the app ID. UserDefaults notifies us synchronously
        // inside currentAssetBundle.didSet, before reload clears the pending bundle.
        configuration.appId = nil
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: configuration.userDefaults, queue: nil
        ) { _ in
            guard self.configuration.lastDownloadedVersion != next.version else { return }
            app.assetBundleManager(manager, didFinishDownloadingBundle: next)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let reloadDone = expectation(description: "reload callback")
        app.reload { error in
            XCTAssertNil(error)
            reloadDone.fulfill()
        }
        wait(for: [reloadDone], timeout: 5)

        XCTAssertEqual(app.getCurrentVersion(), target.version)
        XCTAssertEqual(configuration.lastDownloadedVersion, next.version)
        XCTAssertTrue(app.isUpdateAvailable())
    }

    private func waitForStartupTimer() {
        // Let a queued lifecycle handler and any timer start it queues run
        // before we change the simulated app state.
        let done = expectation(description: "startup timer work finished")
        DispatchQueue.main.async {
            DispatchQueue.main.async { done.fulfill() }
        }
        wait(for: [done], timeout: 5)
    }

    func testStartupTimer_pausesInBackgroundAndResumesOnActivation() throws {
        let goodVersion = "v-good-bg"
        let badVersion = "v-bad-bg"
        var state = UIApplication.State.active

        let initial = try createBundle(version: goodVersion, directory: initialDir)
        let manager = createManager(initial: initial)
        let bridge = TestCapacitorBridge()
        let app = CapacitorMeteorWebApp(
            capacitorBridge: bridge,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: initial,
            servingDirectoryURL: servingDir,
            startupTimeoutInterval: 0.5,
            applicationState: { state })

        configuration.lastKnownGoodVersion = goodVersion

        let badBundle = try createBundle(
            version: badVersion,
            directory: versionsDir.appendingPathComponent(badVersion),
            parent: initial)
        app.assetBundleManager(manager, didFinishDownloadingBundle: badBundle)
        XCTAssertTrue(app.isUpdateAvailable())

        let reloadDone = expectation(description: "reload callback")
        var reloadError: Error?
        app.reload { error in
            reloadError = error
            reloadDone.fulfill()
        }
        wait(for: [reloadDone], timeout: 5)

        XCTAssertNil(reloadError)
        XCTAssertEqual(app.getCurrentVersion(), badVersion)
        let deadline = try XCTUnwrap(app.startupTimerDeadline)

        // Use enough of the timeout to distinguish a resume from a fresh countdown.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let remaining = deadline.timeIntervalSinceNow
        state = .background
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        RunLoop.current.run(until: deadline.addingTimeInterval(0.15))
        XCTAssertEqual(
            app.getCurrentVersion(), badVersion,
            "Version should not be reverted while startup timer is paused in background")

        state = .active
        let activatedAt = Date()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        waitForStartupTimer()
        let resumedDeadline = try XCTUnwrap(app.startupTimerDeadline)
        XCTAssertEqual(resumedDeadline.timeIntervalSince(activatedAt), remaining, accuracy: 0.1)
        assertEventually("Expected app to revert to good version after activation") {
            app.getCurrentVersion() == goodVersion
        }
        assertEventually("Expected second reload after revert") {
            bridge.reloadCount >= 2
        }
        XCTAssertTrue(configuration.versionsToRetry.contains(badVersion))
    }

    private func launchWithUnconfirmedDownload(
        applicationState: @escaping @MainActor () -> UIApplication.State
    ) throws -> CapacitorMeteorWebApp {
        let initial = try createBundle(version: "v-initial", directory: initialDir)
        _ = try createBundle(
            version: "v-downloaded", directory: versionsDir.appendingPathComponent("v-downloaded"),
            parent: initial)
        configuration.lastDownloadedVersion = "v-downloaded"
        configuration.lastKnownGoodVersion = initial.version

        let app = CapacitorMeteorWebApp(
            capacitorBridge: nil,
            configuration: configuration,
            assetBundleManager: createManager(initial: initial),
            servingDirectoryURL: servingDir,
            applicationState: applicationState)
        waitForStartupTimer()
        XCTAssertEqual(app.getCurrentVersion(), "v-downloaded")
        return app
    }

    func testStartupTimer_unconfirmedDownloadAtColdLaunchWaitsForActivation() throws {
        var state = UIApplication.State.inactive
        let app = try launchWithUnconfirmedDownload { state }
        XCTAssertNil(app.startupTimerDeadline)

        state = .active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        waitForStartupTimer()
        XCTAssertNotNil(app.startupTimerDeadline)
    }

    func testStartupTimer_startupCompletesDuringActivation_leavesTimerStopped() throws {
        weak var activatingApp: CapacitorMeteorWebApp?
        let app = try launchWithUnconfirmedDownload {
            guard let app = activatingApp else { return .inactive }

            // Activation has checked for a saved interval but hasn't armed the timer yet.
            // Let the plugin call finish on a background queue before activation continues.
            let completed = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                app.startupDidComplete { error in
                    XCTAssertNil(error)
                    completed.signal()
                }
            }
            XCTAssertEqual(completed.wait(timeout: .now() + 5), .success)
            return .active
        }

        activatingApp = app
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        waitForStartupTimer()
        XCTAssertEqual(configuration.lastKnownGoodVersion, app.getCurrentVersion())
        XCTAssertNil(app.startupTimerDeadline)
    }

    func testStartupTimer_transientInactivityDoesNotStartOrRestartTimer() throws {
        var state = UIApplication.State.active
        let app = try launchWithUnconfirmedDownload { state }

        func interruptAndReactivate() {
            state = .inactive
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            waitForStartupTimer()
            state = .active
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            waitForStartupTimer()
        }

        let deadline = try XCTUnwrap(app.startupTimerDeadline)
        interruptAndReactivate()
        XCTAssertEqual(app.startupTimerDeadline, deadline)

        app.startupDidComplete { error in XCTAssertNil(error) }
        interruptAndReactivate()
        XCTAssertNil(app.startupTimerDeadline)
    }

    func testStartupTimeout_revertsToLastKnownGoodVersionAndMarksRetry() throws {
        let goodVersion = "v-good"
        let badVersion = "v-bad"

        let initial = try createBundle(version: "v-initial", directory: initialDir)
        _ = try createBundle(
            version: goodVersion,
            directory: versionsDir.appendingPathComponent(goodVersion),
            parent: initial)
        _ = try createBundle(
            version: badVersion,
            directory: versionsDir.appendingPathComponent(badVersion),
            parent: initial)

        let manager = createManager(initial: initial)
        let badBundle = try XCTUnwrap(manager.downloadedAssetBundleWithVersion(badVersion))
        configuration.lastKnownGoodVersion = goodVersion

        let bridge = TestCapacitorBridge()
        let app = CapacitorMeteorWebApp(
            capacitorBridge: bridge,
            configuration: configuration,
            assetBundleManager: manager,
            currentAssetBundle: badBundle,
            servingDirectoryURL: servingDir)

        app.triggerStartupTimeoutForTesting()

        assertEventually("Expected app to revert to last known good version") {
            app.getCurrentVersion() == goodVersion
        }
        assertEventually("Expected bridge reload to be triggered") {
            bridge.reloadCount == 1
        }
        XCTAssertTrue(configuration.versionsToRetry.contains(badVersion))
        XCTAssertFalse(app.isUpdateAvailable())

        let servingGoodDir = servingDir.appendingPathComponent(goodVersion)
        assertEventually("Expected good version to be organized for serving") {
            FileManager.default.fileExists(atPath: servingGoodDir.path)
        }
    }
}

@available(iOS 13.0, *)
private final class TestCapacitorBridge: CapacitorBridge {
    private(set) var serverBasePaths: [String] = []
    private(set) var reloadCount = 0
    var webView: WKWebView? = nil

    func setServerBasePath(_ path: String) {
        serverBasePaths.append(path)
    }

    func getWebView() -> AnyObject? {
        webView
    }

    func reload() {
        reloadCount += 1
    }
}
