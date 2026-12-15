import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PluginKit

/// Manages Spotify user account sign-in, session status, and canonical profile resolution.
struct SpotifyAccount {
    let client: SpotifyClient
    let tokenManager: TokenManager
    let hashes: PathfinderHashes

    func login(key: String, fields: [String: String], userAgent: String) async throws -> PluginAccountStatus {
        let accessToken = fields["accessToken"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let clientToken = fields["clientToken"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spDC = fields["sp_dc"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expiresAtMs = fields["expiresAtMs"].flatMap { Int64($0) } ?? 0
        var displayName = fields["displayName"]?.trimmingCharacters(in: .whitespacesAndNewlines)

        await hashes.merge(jsonString: fields["pathfinderHashesJSON"])

        // When invoked via Sign In button without fields, request the interactive browser/WebView login flow.
        if accessToken.isEmpty && (spDC?.isEmpty ?? true) {
            return PluginAccountStatus(
                status: "waiting",
                openURL: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F"
            )
        }

        let resolvedInputName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedUsername = fields["username"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !accessToken.isEmpty && (Self.needsAccountNameResolution(resolvedInputName) || (resolvedUsername?.isEmpty ?? true)) {
            let profile = await fetchProfileInfo(accessToken: accessToken, clientToken: clientToken, userAgent: userAgent)
            if let uname = profile.username, !uname.isEmpty {
                resolvedUsername = uname
            }
            if Self.needsAccountNameResolution(resolvedInputName),
               let fetched = profile.displayName, !fetched.isEmpty {
                displayName = fetched
            }
        }

        let previousSession = await tokenManager.currentUserSession()
        let mergedSpDC = (spDC?.isEmpty == false) ? spDC : previousSession?.spDC
        let mergedClientToken = (clientToken?.isEmpty == false) ? clientToken : previousSession?.clientToken
        let mergedUsername = resolvedUsername?.isEmpty == false ? resolvedUsername : previousSession?.username
        let resolvedName = (displayName?.isEmpty == false) ? displayName! : (previousSession?.displayName ?? "Spotify Web")
        let webSession = UserWebSession(
            spDC: mergedSpDC,
            username: mergedUsername,
            displayName: resolvedName,
            accessToken: accessToken.isEmpty ? nil : accessToken,
            clientToken: mergedClientToken,
            expiresAtMs: expiresAtMs
        )
        await tokenManager.setUserSession(webSession)
        let st = await tokenManager.currentAccountStatus()
        await client.reportAccountStatus(st)
        return st
    }

    func logout() async -> PluginAccountStatus {
        await tokenManager.clearUserSession()
        let st = PluginAccountStatus(status: "signedOut")
        await client.reportAccountStatus(st)
        return st
    }

    func status(userAgent: String) async -> PluginAccountStatus {
        if var cur = await tokenManager.currentUserSession(),
           cur.isSignedIn,
           (Self.needsAccountNameResolution(cur.displayName) || (cur.username?.isEmpty ?? true)),
           let tok = cur.accessToken, !tok.isEmpty {
            let profile = await fetchProfileInfo(accessToken: tok, clientToken: cur.clientToken, userAgent: userAgent)
            var updated = false
            if let uname = profile.username, !uname.isEmpty, cur.username != uname {
                cur.username = uname
                updated = true
            }
            if Self.needsAccountNameResolution(cur.displayName),
               let dname = profile.displayName, !dname.isEmpty {
                cur.displayName = dname
                updated = true
            }
            if updated {
                await tokenManager.setUserSession(cur)
            }
        }
        return await tokenManager.currentAccountStatus()
    }

    func resolveCanonicalUsername(accessToken: String, clientToken: String?, userAgent: String) async -> String? {
        if let cached = await tokenManager.currentUserSession()?.username?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cached.isEmpty {
            return cached
        }
        let info = await fetchProfileInfo(accessToken: accessToken, clientToken: clientToken, userAgent: userAgent)
        if let uname = info.username, !uname.isEmpty {
            await tokenManager.setResolvedAccountInfo(username: uname, displayName: info.displayName)
            return uname
        }
        return nil
    }

    private static func needsAccountNameResolution(_ raw: String?) -> Bool {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "Spotify Web" || trimmed == "Account" {
            return true
        }
        // Spotify assigns 22-28 char lowercase alphanumeric internal user IDs to non-legacy accounts.
        if trimmed.count >= 20, trimmed.allSatisfy({ ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }) {
            return true
        }
        return false
    }

    private func fetchProfileInfo(accessToken: String, clientToken: String?, userAgent: String) async -> (username: String?, displayName: String?) {
        if let url = URL(string: "https://api.spotify.com/v1/me") {
            let attempts: [URLRequest] = [
                SpotifyClient.authorizedRequest(
                    url: url,
                    token: accessToken,
                    clientToken: clientToken,
                    userAgent: userAgent
                ),
                {
                    var req = URLRequest(url: url, timeoutInterval: 15)
                    req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                    return req
                }(),
            ]
            for req in attempts {
                guard let res = try? await client.send(req) else { continue }
                guard res.statusCode == 200 else {
                    await client.log(.warning, "Spotify /v1/me returned HTTP \(res.statusCode).")
                    continue
                }
                guard let json = (try? JSONSerialization.jsonObject(with: res.body)) as? [String: Any] else {
                    continue
                }
                let id = (json["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let dname = (json["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if (id?.isEmpty == false) || (dname?.isEmpty == false) {
                    return (
                        username: (id?.isEmpty == false) ? id : nil,
                        displayName: (dname?.isEmpty == false) ? dname : ((id?.isEmpty == false) ? id : nil)
                    )
                }
            }
        }

        // Fallback via Pathfinder profileAttributes if already known and /v1/me is rate-limited (never block on JS bundle scans here).
        if let hash = await hashes.resolve(operationName: "profileAttributes", defaultHash: "", allowBundleDiscovery: false),
           !hash.isEmpty,
           let body = Pathfinder.buildPersistedMutationBody(operationName: "profileAttributes", variables: [:], sha256Hash: hash),
           let pfURL = URL(string: Pathfinder.mutationEndpointV2) {
            let req = SpotifyClient.authorizedRequest(
                url: pfURL,
                token: accessToken,
                clientToken: clientToken,
                userAgent: userAgent,
                method: "POST",
                contentType: "application/json;charset=UTF-8",
                body: body
            )
            if let res = try? await client.send(req),
               res.statusCode == 200,
               let json = (try? JSONSerialization.jsonObject(with: res.body)) as? [String: Any],
               let data = json["data"] as? [String: Any],
               let profile = (data["me"] as? [String: Any])?["profile"] as? [String: Any]
                    ?? (data["profile"] as? [String: Any]) {
                let uname = (profile["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = (profile["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (
                    username: (uname?.isEmpty == false) ? uname : nil,
                    displayName: (name?.isEmpty == false) ? name : ((uname?.isEmpty == false) ? uname : nil)
                )
            }
        }

        return (nil, nil)
    }
}
