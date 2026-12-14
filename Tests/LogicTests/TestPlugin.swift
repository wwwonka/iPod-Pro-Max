#if !os(Windows)
import Foundation
import PluginKit

/// A real plug-in, small and offline: a service with an account, playlists and settings. Needs Python.
enum TestPlugin {
    static func write(_ id: String, name: String = "Test Service", in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
        {"id": "\(id)", "name": "\(name)", "version": "1.0.0", "apiVersion": 1, "description": "Test",
         "roles": ["resolver", "share", "playlistSource"], "urlPatterns": ["^https?://test\\\\.example/"], "executable": {"\(PluginPlatform.current.executableKeys[0])": "plugin.py"},
         "account": {"id": "test", "name": "Test", "method": "credentials", "fields": [{"key": "user", "label": "User"}]},
         "settings": [{"key": "bonus", "type": "bool", "label": "Bonus", "default": false},
                      {"key": "count", "type": "int", "label": "Count", "default": 1},
                      {"key": "folder", "type": "folder", "label": "Folder"},
                      {"key": "hello", "type": "action", "label": "Say hello"}]}
        """
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("plugin.json"))
        let script = folder.appendingPathComponent("plugin.py")
        try Data("""
        #!/usr/bin/python3
        import json, sys
        user = None
        for line in sys.stdin:
            call = json.loads(line)
            if "id" not in call: continue
            method, params, result = call["method"], call.get("params") or {}, {}
            if method == "initialize": result = {"roles": ["resolver", "share", "playlistSource"], "version": "1.0.0"}
            if method == "action/hello": result = {"message": "Hello!"}
            if method == "account/login":
                user = params["fields"].get("user")
            if method == "account/logout": user = None
            if method.startswith("account/"):
                result = {"status": "signedIn", "displayName": user} if user else {"status": "signedOut"}
                if user == "wrong": result = {"status": "error", "message": "Wrong password."}
            playlists = [{"id": id, "title": title, "url": "https://test.example/" + id, "trackCount": 1, "isLikedSongs": id == "liked"}
                         for id, title in [("mix", "Mix"), ("liked", "Liked"), ("broken", "Broken")]]
            if method == "source/listUserPlaylists": result = {"playlists": playlists}
            if method == "source/fetch":
                result = {"playlist": {"source": "test", "sourceID": params["url"].split("/")[-1], "title": "Mix", "revision": "1"}, "tracks": []}
            answer = {"jsonrpc": "2.0", "id": call["id"], "result": result}
            if method == "source/listUserPlaylists" and not user or str(params.get("url", "")).endswith("broken"):
                del answer["result"]
                answer["error"] = {"code": -32000, "message": "Gone." if user else "Sign in.", "data": {"code": "notFound" if user else "unauthorized"}}
            print(json.dumps(answer), flush=True)
            if method == "shutdown": break
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    static func removeCaches(of ids: [String]) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for folder in [caches, FileManager.default.temporaryDirectory] {
            for id in ids { try? FileManager.default.removeItem(at: folder.appendingPathComponent("iPodProMax/Plug-ins/\(id)")) }
        }
    }
}
#endif
