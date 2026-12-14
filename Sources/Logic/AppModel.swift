/// The controllers behind the main window, each given what it needs. This is the one place that
/// says who talks to whom; the window reads them and forwards what the user does.
@MainActor
public final class AppModel {
    public static let shared = AppModel()

    public let session = LibrarySession()
    public let navigation: AppNavigation
    public let organization: MusicFolderOrganization
    public let metadata: MetadataEdits
    public let deviceImport: DeviceSongImport
    /// Something the window shows changed in one of them.
    public let didChange = ChangeSignal()
    private var observations: [ChangeObservation] = []

    private init() {
        let settings = SettingsController.shared, activity = PlayerActivityController.shared
        navigation = AppNavigation(session: session, preferences: .shared)
        organization = MusicFolderOrganization(session: session, settings: settings, activity: activity)
        metadata = MetadataEdits(session: session, organization: organization, activity: activity)
        deviceImport = DeviceSongImport(session: session, settings: settings, activity: activity)

        settings.onSetKeepMusicFoldersOrganized = { [organization] enabled in Task { await organization.setEnabled(enabled) } }
        settings.onUndoOrganization = { [organization] in Task { await organization.undoLastMoves() } }
        metadata.lyricsProviders = { PluginController.shared.activeLyricsProviders() }
        metadata.onSaved = { PlaybackController.shared.refreshMetadata($0) }
        observations = [session.didChange, navigation.didChange, deviceImport.didChange].map { $0.observe { [didChange] in didChange.send() } }
    }
}
