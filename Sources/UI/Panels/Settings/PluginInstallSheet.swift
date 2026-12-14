import AppLogic
import Foundation
import PluginKit
import SwiftCrossUI

// MARK: - Package Install Confirmation Sheet (PLG-13)

struct PluginInstallSheet: View {
    @State private var revision = 0
    private var controller: PluginController { .shared }

    var body: some View {
        let _ = revision
        let pending = controller.pendingInstall
        VStack(alignment: .leading, spacing: 14) {
            if let error = controller.installErrorMessage ?? pending?.verificationError {
                Text("Couldn't Install Plug-in")
                    .font(.system(size: 16, weight: .semibold))
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(MacColor.red)
                HStack {
                    Spacer()
                    Button("OK") { controller.cancelInstall() }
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

                if controller.isInstalling {
                    ProgressView(value: Double?.none)
                }

                HStack {
                    Button("Cancel") { controller.cancelInstall() }
                        .disabled(controller.isInstalling)
                    Spacer()
                    Button("Install") { controller.confirmInstall() }
                        .disabled(controller.isInstalling)
                }
            }
        }
        .padding(22)
        .frame(width: 400)
        .task { controller.observe("install-sheet") { revision += 1 } }
    }

    private func sheetTitle(manifest: PluginManifest, pending: PluginController.PendingPackageInstall) -> String {
        if let existing = pending.existingInstalled {
            let verb = pending.isDowngrade ? "Downgrade" : "Update"
            return "\(verb) \(manifest.name) \(existing.version) → \(manifest.version)"
        }
        return "Install \(manifest.name) \(manifest.version)?"
    }
}
