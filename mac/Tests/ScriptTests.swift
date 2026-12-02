import XCTest
@testable import cabledrop

final class ScriptTests: XCTestCase {
    private func runCase(_ name: String) throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("test_scripts.py")
        let result = try LocalTool.run("/usr/bin/python3", ["-EBs", script.path, "ScriptTests." + name], mergeErrors: true)
        XCTAssertEqual(result.status, 0, String(decoding: result.output, as: UTF8.self))
    }

    func testBundlePrefixGeneration() throws { try runCase("test_prefix") }
    func testTeamChoiceAndCustomPrefix() throws { try runCase("test_teams") }
    func testSetupWithoutAnIdentity() throws { try runCase("test_no_identity") }
    func testSetupFileErrorsFollowTheSystemLanguage() throws { try runCase("test_setup_file_error_language") }
    func testRememberedInstallerSelection() throws { try runCase("test_install_selection") }
    func testInstallerOnlyListsWiredIPhones() throws { try runCase("test_filter") }
    func testBuildOnlyDoesNotInstallOrAccessDevice() throws { try runCase("test_build_only") }
    func testRenewalRequiresMatchingLocalBundleID() throws { try runCase("test_renewal_identity") }
    func testSuccessfulInstallRemembersTheSelectedPhone() throws { try runCase("test_install_record") }
}
