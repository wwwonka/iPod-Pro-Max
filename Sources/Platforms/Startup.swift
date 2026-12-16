import AppLogic

/// Before the first window: gives Logic what only this OS can do, and puts up what must come first.
@MainActor
public func startInterface() {
    #if canImport(AppKitBackend)
    // First thing: the launch panel is up before anything loads.
    MacChrome.shared.beginLaunch()
    #endif
    let model = AppModel.shared
    model.plugins.accounts.webSignIns = .platform
    #if os(macOS)
    model.devices.renaming.requestApproval = DeviceRenameApprovalMac.requestApproval
    #endif
    #if canImport(AppKitBackend)
    MacChrome.shared.observe(model)
    model.devices.cache.onForget = { MacVolumeIconLoader.shared.remove($0.mountPoint) }
    AppMenuMac.shared.install()
    #endif
}
