import Foundation
import PluginKit

// PluginMain owns the stdin/stdout JSON-RPC 2.0 loop, routes requests to the
// declared role handlers, handles $/cancelRequest and shutdown, and exits on EOF.
await PluginMain.run(roles: [TemplateHandler()], pluginID: "template", version: "1.0.0")
