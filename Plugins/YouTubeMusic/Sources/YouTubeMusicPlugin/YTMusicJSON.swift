import Foundation

/// Navigation and HTML extraction helpers for InnerTube's deeply nested JSON responses.
enum YTMusicJSON {
    // MARK: - Dictionary Navigation

    static func dict(_ root: Any?, _ keys: String...) -> [String: Any]? {
        var cur = root as? [String: Any]
        for key in keys {
            guard let next = cur?[key] as? [String: Any] else { return nil }
            cur = next
        }
        return cur
    }

    static func dictArray(_ root: Any?, _ keys: String...) -> [[String: Any]] {
        guard !keys.isEmpty else { return (root as? [[String: Any]]) ?? [] }
        var cur = root as? [String: Any]
        for key in keys.dropLast() {
            cur = cur?[key] as? [String: Any]
        }
        return (keys.last.flatMap { cur?[$0] as? [[String: Any]] }) ?? []
    }

    static func joinedRunsText(_ obj: Any?) -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String {
            return simple.nilIfEmpty
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined().nilIfEmpty
        }
        return nil
    }

    static func flexColumnRuns(at index: Int, in flexCols: [[String: Any]]) -> [[String: Any]] {
        guard index < flexCols.count,
              let fc = flexCols[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] else {
            return []
        }
        return dictArray(fc["text"], "runs")
    }

    static func firstTabSectionContents(in container: [String: Any]?) -> [[String: Any]] {
        let tabs = dictArray(container, "tabs")
        return dictArray(tabs.first, "tabRenderer", "content", "sectionListRenderer", "contents")
    }

    static func browseHeaderRenderer(in firstTabContents: [[String: Any]], root: [String: Any]) -> [String: Any]? {
        for entry in firstTabContents {
            if let r = entry["musicResponsiveHeaderRenderer"] as? [String: Any] { return r }
            if let inner = dict(entry, "musicEditablePlaylistDetailHeaderRenderer", "header", "musicResponsiveHeaderRenderer") {
                return inner
            }
            if let r = entry["musicDetailHeaderRenderer"] as? [String: Any] { return r }
        }
        guard let topHeader = root["header"] as? [String: Any] else { return nil }
        if let r = topHeader["musicResponsiveHeaderRenderer"] as? [String: Any] { return r }
        if let editable = topHeader["musicEditablePlaylistDetailHeaderRenderer"] as? [String: Any] {
            return dict(editable, "header", "musicResponsiveHeaderRenderer")
                ?? dict(editable, "header", "musicDetailHeaderRenderer")
        }
        return topHeader["musicDetailHeaderRenderer"] as? [String: Any]
    }

    static func thumbnails(in obj: Any?) -> [[String: Any]] {
        guard let dictObj = obj as? [String: Any] else { return [] }
        let nested = dictArray(dictObj, "musicThumbnailRenderer", "thumbnail", "thumbnails")
        return nested.isEmpty ? dictArray(dictObj, "thumbnails") : nested
    }

    static func largestThumbnailURL(in obj: Any?) -> URL? {
        var bestURL: URL?
        var bestArea = -1
        for entry in thumbnails(in: obj) {
            guard let urlStr = entry["url"] as? String,
                  let url = URL(string: urlStr) else { continue }
            let area = (entry["width"] as? Int ?? 0) * (entry["height"] as? Int ?? 0)
            if area >= bestArea {
                bestArea = area
                bestURL = url
            }
        }
        return bestURL
    }

    static func continuationToken(in container: [String: Any]?) -> String? {
        guard let container else { return nil }
        for cont in dictArray(container, "continuations") {
            if let token = (dict(cont, "nextContinuationData")?["continuation"] as? String)?.nilIfEmpty {
                return token
            }
        }
        if let token = (dict(container, "continuationItemRenderer", "continuationEndpoint", "continuationCommand")?["token"] as? String)?.nilIfEmpty {
            return token
        }
        return nil
    }

    static func continuationToken(shelf: [String: Any]?, items: [[String: Any]]) -> String? {
        if let token = continuationToken(in: shelf) {
            return token
        }
        for item in items.reversed() {
            if let token = continuationToken(in: item) {
                return token
            }
        }
        return nil
    }

    static func findDictionary(
        named key: String,
        in node: Any,
        skippingKeys: Set<String> = [],
        maxDepth: Int = 64
    ) -> [String: Any]? {
        guard maxDepth > 0 else { return nil }
        if let dictObj = node as? [String: Any] {
            if let match = dictObj[key] as? [String: Any] { return match }
            for (k, value) in dictObj where !skippingKeys.contains(k) {
                if let nested = findDictionary(named: key, in: value, skippingKeys: skippingKeys, maxDepth: maxDepth - 1) {
                    return nested
                }
            }
        } else if let array = node as? [Any] {
            for element in array {
                if let nested = findDictionary(named: key, in: element, skippingKeys: skippingKeys, maxDepth: maxDepth - 1) {
                    return nested
                }
            }
        }
        return nil
    }

    // MARK: - Auth Status Checks

    static func isLoggedOutResponse(data: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        return dict(root, "responseContext", "mainAppWebResponseContext")?["loggedOut"] as? Bool ?? false
    }

    static func isHTMLPageLoggedOut(_ html: String) -> Bool {
        html.range(of: #""LOGGED_IN"\s*:\s*false"#, options: .regularExpression) != nil
    }

    // MARK: - Embedded HTML JSON Extraction

    static func balancedJSONSlice(in text: String, from start: String.Index) -> String? {
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...idx])
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    static func extractEmbeddedJSONCandidates(fromHTML html: String) -> [String] {
        var candidates = extractInitialDataPushPayloads(fromHTML: html)
        if let regex = try? NSRegularExpression(pattern: #"var\s+ytInitialData\s*=\s*"#) {
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                if let r = Range(match.range, in: html),
                   r.upperBound < html.endIndex,
                   html[r.upperBound] == "{",
                   let slice = balancedJSONSlice(in: html, from: r.upperBound) {
                    candidates.append(slice)
                }
            }
        }
        return candidates
    }

    private static func extractInitialDataPushPayloads(fromHTML html: String) -> [String] {
        var payloads: [String] = []
        var searchRange = html.startIndex..<html.endIndex
        while let marker = html.range(of: "initialData.push(", range: searchRange) {
            if let literal = extractDataPropertyLiteral(in: html, from: marker.upperBound) {
                payloads.append(unescapeJSStringLiteral(literal))
            }
            searchRange = marker.upperBound..<html.endIndex
        }
        return payloads
    }

    private static func extractDataPropertyLiteral(in html: String, from start: String.Index) -> String? {
        var idx = start
        var inString: Character?
        var escaped = false
        var parenDepth = 1
        while idx < html.endIndex {
            let ch = html[idx]
            if let quote = inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == quote {
                    inString = nil
                }
                idx = html.index(after: idx)
                continue
            }
            if ch == "'" || ch == "\"" {
                inString = ch
            } else if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth -= 1
                if parenDepth <= 0 { break }
            } else if isWordBoundary(in: html, at: idx, limit: start),
                      html[idx...].hasPrefix("data"),
                      let literal = quotedValueAfterColon(in: html, keyEnd: html.index(idx, offsetBy: 4)) {
                return literal
            }
            idx = html.index(after: idx)
        }
        return nil
    }

    private static func isWordBoundary(in html: String, at idx: String.Index, limit: String.Index) -> Bool {
        guard idx > limit else { return true }
        let prev = html[html.index(before: idx)]
        return !prev.isLetter && !prev.isNumber && prev != "_"
    }

    private static func quotedValueAfterColon(in html: String, keyEnd: String.Index) -> String? {
        var colonIdx = keyEnd
        while colonIdx < html.endIndex && html[colonIdx].isWhitespace {
            colonIdx = html.index(after: colonIdx)
        }
        guard colonIdx < html.endIndex && html[colonIdx] == ":" else { return nil }
        var strStart = html.index(after: colonIdx)
        while strStart < html.endIndex && html[strStart].isWhitespace {
            strStart = html.index(after: strStart)
        }
        guard strStart < html.endIndex && (html[strStart] == "'" || html[strStart] == "\"") else { return nil }
        let quoteChar = html[strStart]
        let contentStart = html.index(after: strStart)
        var cur = contentStart
        var esc = false
        while cur < html.endIndex {
            let c = html[cur]
            if esc {
                esc = false
            } else if c == "\\" {
                esc = true
            } else if c == quoteChar {
                return String(html[contentStart..<cur])
            }
            cur = html.index(after: cur)
        }
        return nil
    }

    private static func unescapeJSStringLiteral(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            guard ch == "\\" else {
                out.append(ch)
                i = raw.index(after: i)
                continue
            }
            let next = raw.index(after: i)
            guard next < raw.endIndex else { break }
            let esc = raw[next]
            switch esc {
            case "'", "\"", "/", "\\":
                out.append(esc)
                i = raw.index(after: next)
            case "n":
                out.append("\n")
                i = raw.index(after: next)
            case "r":
                out.append("\r")
                i = raw.index(after: next)
            case "t":
                out.append("\t")
                i = raw.index(after: next)
            case "x":
                (i, out) = appendHexScalar(from: raw, after: next, digits: 2, fallback: esc, into: out)
            case "u":
                (i, out) = appendHexScalar(from: raw, after: next, digits: 4, fallback: esc, into: out)
            default:
                out.append(esc)
                i = raw.index(after: next)
            }
        }
        return out
    }

    private static func appendHexScalar(
        from raw: String,
        after escIdx: String.Index,
        digits: Int,
        fallback: Character,
        into out: String
    ) -> (String.Index, String) {
        var result = out
        let hexStart = raw.index(after: escIdx)
        if let hexEnd = raw.index(hexStart, offsetBy: digits, limitedBy: raw.endIndex),
           let code = UInt32(raw[hexStart..<hexEnd], radix: 16),
           let scalar = UnicodeScalar(code) {
            result.append(Character(scalar))
            return (hexEnd, result)
        }
        result.append(fallback)
        return (raw.index(after: escIdx), result)
    }
}

extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
