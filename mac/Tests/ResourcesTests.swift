import XCTest
@testable import cabledrop

final class ResourcesTests: XCTestCase {
    func testExpiryFromEmbeddedProfileAndAbsentSimulatorProfile() throws {
        let date = Date(timeIntervalSinceReferenceDate: 12345)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": date], format: .xml, options: 0)
        let envelope = Data([0x30, 0x80]) + plist + Data([0x00])
        XCTAssertEqual(ProvisioningProfile.expiry(in: envelope), date)
        XCTAssertNil(ProvisioningProfile.expiry(in: Data()))
        XCTAssertNil(ProvisioningProfile.expiry(in: plist.prefix(25)))
    }

    func testBothLanguagesCoverTheSameKeysAndPlaceholders() throws {
        let mac = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func strings(_ url: URL) throws -> [String: String] {
            let data = try Data(contentsOf: url)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }
        let tables = mac.appendingPathComponent("Sources/CableDropCore")
        let en = try strings(tables.appendingPathComponent("en.lproj/Localizable.strings"))
        let zh = try strings(tables.appendingPathComponent("zh-Hans.lproj/Localizable.strings"))
        XCTAssertEqual(Set(en.keys), Set(zh.keys))
        XCTAssertEqual(en["Dismiss"], "Dismiss")
        XCTAssertEqual(zh["Dismiss"], "关闭提示")
        for (key, english) in en {
            let chinese = try XCTUnwrap(zh[key])
            XCTAssertFalse(chinese.isEmpty)
            XCTAssertEqual(english.components(separatedBy: "%@").count, chinese.components(separatedBy: "%@").count, key)
        }
        for dir in [mac.appendingPathComponent("Bundle"), mac.deletingLastPathComponent().appendingPathComponent("ios/CableDrop")] {
            XCTAssertEqual(try strings(dir.appendingPathComponent("en.lproj/InfoPlist.strings"))["CFBundleDisplayName"], "CableDrop")
            for language in ["zh-Hans", "zh-Hant"] {
                XCTAssertEqual(try strings(dir.appendingPathComponent(language + ".lproj/InfoPlist.strings"))["CFBundleDisplayName"], "直传")
            }
        }
    }

    func testWireProblemKeepsFilenameLiteralAcrossEncoding() throws {
        let problem = DisplayMessage(key: "Checking the size and SHA-256 of %@.", arguments: ["Demo 100%@.png"])
        XCTAssertEqual(try JSONDecoder().decode(DisplayMessage.self, from: JSONEncoder().encode(problem)), problem)
        XCTAssertTrue(problem.text.contains("Demo 100%@.png"))
    }

    func testPanelAndReceiverMessagesInBothLanguages() throws {
        // Each process resolves its preferred language at launch, just like the two apps.
        let probes = [
            (PanelAndDeviceTests.self as AnyClass, "testBannerCanBeDismissedByItsLocalizedAccessibilityLabel"),
            (TransferTests.self as AnyClass, "testUncertainPhotoSaveSendsALocalizableKeyToTheMac")
        ]
        let selection = probes.map { "\(NSStringFromClass($0.0))/\($0.1)" }.joined(separator: ",")
        for language in ["en", "zh-Hans"] {
            let result = try LocalTool.run("/usr/bin/xcrun", [
                "xctest", "-AppleLanguages", "(\(language))", "-XCTest", selection, Bundle(for: Self.self).bundlePath
            ], mergeErrors: true)
            let output = String(decoding: result.output, as: UTF8.self)
            XCTAssertEqual(result.status, 0, "\(language)\n\(output)")
            for (_, name) in probes {
                XCTAssertTrue(output.contains(name), "XCTest did not run \(name) for \(language).\n\(output)")
            }
        }
    }
}
