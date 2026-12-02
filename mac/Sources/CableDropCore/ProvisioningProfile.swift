import Foundation

enum ProvisioningProfile {
    // The embedded CMS envelope contains an XML plist. Expiry is informational.
    static func expiry(in data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let fields = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return fields["ExpirationDate"] as? Date
    }
}
