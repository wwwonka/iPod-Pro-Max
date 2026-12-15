#if os(macOS)
import AppLogic
import Foundation

enum SafariCookieStore {
    private static var cookieFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies")
    }

    static func discover(for service: BrowserCookieService) -> BrowserCookieCandidate? {
        let safariPath = cookieFile.path
        if let data = try? Data(contentsOf: URL(fileURLWithPath: safariPath)) {
            let safariCookies = parse(data: data, domains: service.primaryDomains)
            if service.probeCookieNames.contains(where: { !(safariCookies[$0]?.isEmpty ?? true) }) {
                return BrowserCookieCandidate(
                    id: "safari:\(safariPath)",
                    browserName: "Safari",
                    profileLabel: nil,
                    lastExpiry: Int64.max / 2,
                    kind: .safari(binaryCookiesPath: safariPath)
                )
            }
        }
        return nil
    }

    static func read(at fileURL: URL, for service: BrowserCookieService) throws -> [String: String] {
        do {
            let data = try Data(contentsOf: fileURL)
            let map = parse(data: data, domains: service.primaryDomains)
            guard !map.isEmpty else {
                throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
            }
            return map
        } catch let err as NSError where err.domain == NSCocoaErrorDomain && (err.code == NSFileReadNoPermissionError || err.code == NSFileNoSuchFileError) {
            if err.code == NSFileReadNoPermissionError {
                throw BrowserCookieImportError.safariPermissionDenied
            }
            throw BrowserCookieImportError.noCookiesFound(service: service.serviceDisplayName)
        }
    }

    static func isBlockedByPermissions() -> Bool {
        let url = cookieFile
        do {
            _ = try Data(contentsOf: url)
            return false
        } catch let err as NSError {
            return err.domain == NSCocoaErrorDomain && err.code == NSFileReadNoPermissionError
        }
    }

    static func parse(data: Data, domains: [String]) -> [String: String] {
        func readUInt32BE(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            var val: UInt32 = 0
            for i in 0..<4 {
                val = (val << 8) | UInt32(data[offset + i])
            }
            return val
        }
        func readUInt32LE(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            return UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }
        func readCString(from start: Int, limit: Int) -> String? {
            guard start >= 0, start < limit, limit <= data.count else { return nil }
            var end = start
            while end < limit && data[end] != 0 {
                end += 1
            }
            return String(data: data[start..<end], encoding: .utf8)
        }

        guard data.count >= 8,
              String(data: data.prefix(4), encoding: .ascii) == "cook",
              let numPages = readUInt32BE(4) else {
            return [:]
        }

        var cursor = 8
        var pageSizes: [Int] = []
        for _ in 0..<numPages {
            guard let sz = readUInt32BE(cursor) else { return [:] }
            pageSizes.append(Int(sz))
            cursor += 4
        }

        var collected: [String: String] = [:]
        for pageSize in pageSizes {
            let pageStart = cursor
            let pageEnd = min(pageStart + pageSize, data.count)
            cursor = pageEnd
            guard pageStart + 8 <= pageEnd,
                  let count = readUInt32LE(pageStart + 4) else { continue }

            for idx in 0..<Int(count) {
                guard let relOffset = readUInt32LE(pageStart + 8 + idx * 4) else { continue }
                let cookieStart = pageStart + Int(relOffset)
                guard cookieStart + 32 <= pageEnd,
                      let cookieSize = readUInt32LE(cookieStart),
                      let urlOff = readUInt32LE(cookieStart + 16),
                      let nameOff = readUInt32LE(cookieStart + 20),
                      let valueOff = readUInt32LE(cookieStart + 28) else { continue }

                let cookieLimit = min(cookieStart + Int(cookieSize), pageEnd)
                guard let domain = readCString(from: cookieStart + Int(urlOff), limit: cookieLimit),
                      let name = readCString(from: cookieStart + Int(nameOff), limit: cookieLimit),
                      let value = readCString(from: cookieStart + Int(valueOff), limit: cookieLimit) else {
                    continue
                }
                let matchesDomain = domains.contains { d in
                    domain == d || domain.hasSuffix("." + d)
                }
                if matchesDomain && !name.isEmpty && !value.isEmpty {
                    if collected[name] == nil || domain.contains("youtube.com") {
                        collected[name] = value
                    }
                }
            }
        }
        return collected
    }
}
#endif
