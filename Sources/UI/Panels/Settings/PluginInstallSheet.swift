import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

// MARK: - Package Install Confirmation Sheet (PLG-13)

struct PluginInstallSheet: View {
    @State private var plugins = Watched(AppModel.shared.plugins, \.didChange)
    private var installer: PluginInstaller { plugins.value.installer }

    var body: some View {
        let pending = installer.review
        VStack(alignment: .leading, spacing: 14) {
            if let error = installer.problem ?? pending?.verificationError {
                Text("Couldn't Install Plug-in")
                    .font(.system(size: 16, weight: .semibold))
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(MacColor.red)
                HStack {
                    Spacer()
                    Button("OK") { installer.cancel() }
                }
            } else if let pending, let verified = pending.verified {
                let m = verified.manifest
                Text(sheetTitle(manifest: m, pending: pending))
                    .font(.system(size: 16, weight: .semibold))

                VStack(alignment: .leading, spacing: 6) {
                    Text(m.description).font(.system(size: 12))
                    if let author = m.author, !author.isEmpty {
                        Text("Author: \(author)")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    }
                    Text("Roles: \(m.knownRoles.map(\.badgeLabel).joined(separator: ", "))")
                        .font(.system(size: 11))
                        .foregroundColor(MacColor.secondaryText)
                    if let consent = m.requiresConsent {
                        Text("Risk: \(consent.rawValue)")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    }
                    if pending.isOverriddenByUnpacked {
                        Text("An unpacked plug-in with id '\(m.id)' is currently loaded and will remain prioritized.")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    }
                    if pending.isInUse {
                        Text("\(m.name) is currently running; installing will stop it first.")
                            .font(.system(size: 11))
                            .foregroundColor(MacColor.secondaryText)
                    }
                }

                if installer.isInstalling {
                    ProgressView(value: Double?.none)
                }

                HStack {
                    Button("Cancel") { installer.cancel() }
                        .disabled(installer.isInstalling)
                    Spacer()
                    Button("Install") { installer.confirm() }
                        .disabled(installer.isInstalling)
                }
            }
        }
        .padding(22)
        .frame(width: 400)
    }

    private func sheetTitle(manifest: PluginManifest, pending: PluginInstallReview) -> String {
        if let existing = pending.existingInstalled {
            let verb = pending.isDowngrade ? "Downgrade" : "Update"
            return "\(verb) \(manifest.name) \(existing.version) → \(manifest.version)"
        }
        return "Install \(manifest.name) \(manifest.version)?"
    }
}
