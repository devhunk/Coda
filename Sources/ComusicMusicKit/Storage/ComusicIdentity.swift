import Foundation

/// All persistent state is scoped to an installation's product identity.
/// Unit-test executables do not carry our Info.plist, so they use the release namespace.
 public enum ComusicIdentity {
    public static let releaseBundleIdentifier = "com.iodevo.comusic"
    public static let developmentBundleIdentifier = releaseBundleIdentifier + ".dev"
    public static let development2BundleIdentifier = releaseBundleIdentifier + ".dev2"

    public static func namespace(for bundleIdentifier: String?) -> String {
        guard let bundleIdentifier else { return releaseBundleIdentifier }
        if bundleIdentifier == developmentBundleIdentifier
            || bundleIdentifier.hasPrefix(developmentBundleIdentifier + ".")
            || bundleIdentifier == development2BundleIdentifier
            || bundleIdentifier.hasPrefix(development2BundleIdentifier + ".") {
            return developmentBundleIdentifier
        }
        return releaseBundleIdentifier
    }

    public static var namespace: String { namespace(for: Bundle.main.bundleIdentifier) }
    public static var syncDirectoryName: String { namespace == developmentBundleIdentifier ? "Comusic Dev" : "Comusic" }
    public static func keychainService(_ purpose: String) -> String { namespace + "." + purpose }
    public static var releaseRepository: String {
        (Bundle.main.object(forInfoDictionaryKey: "ComusicReleaseRepository") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
