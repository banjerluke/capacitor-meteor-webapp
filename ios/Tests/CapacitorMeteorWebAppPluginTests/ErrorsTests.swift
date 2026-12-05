import XCTest

@testable import CapacitorMeteorWebAppPlugin

final class ErrorsTests: XCTestCase {

    func testBundleOrganizationFailedWithoutUnderlyingErrorKeepsReason() {
        let error = HotCodePushError.bundleOrganizationFailed(
            reason: "Failed to organize bundle for version v2", underlyingError: nil)

        XCTAssertEqual(
            error.localizedDescription, "Failed to organize bundle: Failed to organize bundle for version v2")
    }

    func testBundleOrganizationFailedIncludesUnderlyingWebAppError() {
        let underlying = WebAppError.unsuitableAssetBundle(
            reason: "Bundle validation failed: Duplicate normalized URL path: app.js", underlyingError: nil)
        let error = HotCodePushError.bundleOrganizationFailed(
            reason: "Failed to organize bundle for version v2", underlyingError: underlying)

        XCTAssertEqual(
            error.localizedDescription,
            "Failed to organize bundle: Failed to organize bundle for version v2: "
                + "Bundle validation failed: Duplicate normalized URL path: app.js")
        XCTAssertNotNil(error.underlyingError)
    }

    func testBundleOrganizationFailedIncludesFileSystemErrorDomainAndCode() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)")
        var underlying: Error?
        do {
            try FileManager.default.removeItem(at: missingURL)
        } catch {
            underlying = error
        }
        let error = HotCodePushError.bundleOrganizationFailed(
            reason: "Failed to organize bundle for version v2", underlyingError: underlying)

        let message = error.localizedDescription
        XCTAssertTrue(message.hasPrefix("Failed to organize bundle: Failed to organize bundle for version v2: "), message)
        XCTAssertTrue(message.contains("NSCocoaErrorDomain"), message)
        XCTAssertTrue(message.contains("Code=4"), message)
    }
}
