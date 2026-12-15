import Foundation

// MARK: - Discovered Plug-in Record

public struct DiscoveredPlugin: Sendable, Identifiable {
    public enum AvailabilityState: Sendable, Equatable {
        case available
        case unavailable(String) // e.g. "Not available on Windows"
        case error(String)       // e.g. "plugin.json: missing field 'roles'" or "Folder not found"
    }

    public var id: String
    public var name: String
    public var version: String
    public var isUnpacked: Bool
    public var rootURL: URL
    public var manifest: PluginManifest?
    public var executableURL: URL?
    public var badgeSVG: ParsedSVGBadge?
    public var badgeError: String?
    public var warnings: [String]
    public var availability: AvailabilityState
    public var overriddenByUnpacked: Bool = false

    public var isEnabledEligible: Bool {
        if case .available = availability { return !overriddenByUnpacked }
        return false
    }
}

/// Scans installed and development folders and validates each manifest.
enum PluginDiscovery {
    static func scan(installedAt pluginsDir: URL, unpacked: [String], platform: PluginPlatform) -> [DiscoveredPlugin] {
        let fm = FileManager.default
        var unpackedResults: [DiscoveredPlugin] = []
        var activeUnpackedIDs = Set<String>()

        for rawPath in unpacked {
            let folderURL = URL(fileURLWithPath: rawPath, isDirectory: true)
            let plugin = inspect(
                folderURL,
                isUnpacked: true,
                platform: platform
            )
            unpackedResults.append(plugin)
            if !plugin.id.isEmpty {
                activeUnpackedIDs.insert(plugin.id)
            }
        }

        var installedResults: [DiscoveredPlugin] = []
        if let children = try? fm.contentsOfDirectory(
            at: pluginsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
                var plugin = inspect(
                    child,
                    isUnpacked: false,
                    platform: platform
                )
                if activeUnpackedIDs.contains(plugin.id) {
                    plugin.overriddenByUnpacked = true
                }
                installedResults.append(plugin)
            }
        }

        return (unpackedResults + installedResults).sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return $0.isUnpacked && !$1.isUnpacked
        }
    }

    static func inspect(
        _ folderURL: URL,
        isUnpacked: Bool,
        platform: PluginPlatform = .current
    ) -> DiscoveredPlugin {
        let fm = FileManager.default
        let fallbackName = folderURL.lastPathComponent

        func unavailable(_ message: String) -> DiscoveredPlugin {
            DiscoveredPlugin(
                id: fallbackName,
                name: fallbackName,
                version: "",
                isUnpacked: isUnpacked,
                rootURL: folderURL,
                manifest: nil,
                executableURL: nil,
                badgeSVG: nil,
                badgeError: nil,
                warnings: [],
                availability: .error(message)
            )
        }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return unavailable("Folder not found")
        }

        let manifestURL = folderURL.appendingPathComponent("plugin.json")
        let validated: ValidatedManifest
        do {
            validated = try ManifestValidator.loadAndValidate(
                from: manifestURL,
                expectedFolderName: isUnpacked ? nil : folderURL.lastPathComponent,
                platform: platform
            )
        } catch {
            return unavailable(error.localizedDescription)
        }

        let manifest = validated.manifest
        var badgeSVG: ParsedSVGBadge?
        var badgeError: String?
        if let badgeRel = manifest.badge, !badgeRel.isEmpty {
            let badgeURL = folderURL.appendingPathComponent(badgeRel)
            if let data = try? Data(contentsOf: badgeURL) {
                do {
                    badgeSVG = try SVGBadgeParser.parse(data: data)
                } catch {
                    badgeError = error.localizedDescription
                }
            } else {
                badgeError = "Badge file '\(badgeRel)' could not be read"
            }
        }

        guard let execRel = validated.executableRelativePath else {
            return DiscoveredPlugin(
                id: manifest.id,
                name: manifest.name,
                version: manifest.version,
                isUnpacked: isUnpacked,
                rootURL: folderURL,
                manifest: manifest,
                executableURL: nil,
                badgeSVG: badgeSVG,
                badgeError: badgeError,
                warnings: validated.warnings,
                availability: .unavailable("Not available on \(PluginPlatform.osDisplayName)")
            )
        }

        let execURL = folderURL.appendingPathComponent(execRel)
        return DiscoveredPlugin(
            id: manifest.id,
            name: manifest.name,
            version: manifest.version,
            isUnpacked: isUnpacked,
            rootURL: folderURL,
            manifest: manifest,
            executableURL: execURL,
            badgeSVG: badgeSVG,
            badgeError: badgeError,
            warnings: validated.warnings,
            availability: .available
        )
    }
}
