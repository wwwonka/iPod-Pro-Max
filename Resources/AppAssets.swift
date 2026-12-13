import Foundation

/// The assets of this folder that SwiftPM bundles for development runs and tests.
/// The assembled Mac app carries its own copies in Contents/Resources.
public enum AppAssets {
    public static var bundle: Bundle { .module }
}
