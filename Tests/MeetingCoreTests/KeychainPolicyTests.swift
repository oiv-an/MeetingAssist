import XCTest
import Security
@testable import MeetingCore

final class KeychainPolicyTests: XCTestCase {
    func testEveryCredentialQueryForbidsAuthenticationDialogs() {
        let request = KeychainStore.query(service: "fixture-service", account: "https://fixture.test")
        XCTAssertEqual(request[kSecUseAuthenticationUI as String] as? String, kSecUseAuthenticationUIFail as String)
        XCTAssertEqual(request[kSecAttrService as String] as? String, "fixture-service")
        XCTAssertEqual(request[kSecAttrAccount as String] as? String, "https://fixture.test")
        XCTAssertNil(request[kSecValueData as String])
    }

    func testProcessWideLegacyKeychainDialogsStayDisabled() {
        XCTAssertTrue(KeychainStore.disableUserInteraction())
        var allowed: DarwinBoolean = true
        XCTAssertEqual(SecKeychainGetUserInteractionAllowed(&allowed), errSecSuccess)
        XCTAssertFalse(allowed.boolValue)
        XCTAssertTrue(KeychainStore.disableUserInteraction())
    }
}
