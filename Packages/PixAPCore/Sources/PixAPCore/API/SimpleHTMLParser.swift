import Foundation

/// Lightweight, self-contained HTML5-tolerant DOM tree parser in pure Swift.
///
/// Designed for reliable scraping of Pixivision editorial pages and SauceNAO fallback HTML:
/// - Handles attribute-order independence and adjacent quoted attributes with zero whitespace
///   (e.g. `href="..."data-gtm-action="..."` which appears throughout Pixivision HTML).
/// - Handles HTML5 void elements (`<img>`, `<br>`, `<meta>`, `<link>`, `<hr>`, `<input>`, etc.)
///   and auto-closes unclosed `<p>` / `<li>` elements before block tags.
/// - Skips `<script>`, `<style>`, `<noscript>`, `<template>`, and `<svg>` inner content so
///   embedded scripts and decorative SVG paths never pollute extracted prose.
public final class HTMLNode {
    public let tag: String
    public var attributes: [String: String]
    public var classes: Set<String>
    public var text: String?
    public var children: [HTMLNode] = []
    public weak var parent: HTMLNode?

    public init(tag: String, attributes: [String: String] = [:], text: String? = nil) {
        self.tag = tag
        self.attributes = attributes
        if let cls = attributes["class"], !cls.isEmpty {
            self.classes = Set(cls.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        } else {
            self.classes = []
        }
        self.text = text
    }

    public var isText: Bool { tag == "#text" }

    public var elementChildren: [HTMLNode] {
        children.filter { !$0.isText }
    }

    public var classAttribute: String {
        attributes["class"] ?? ""
    }

    public func attr(_ name: String) -> String? {
        attributes[name.lowercased()]
    }

    public func hasClass(_ name: String) -> Bool {
        classes.contains(name)
    }

    public func classContains(_ substring: String) -> Bool {
        classAttribute.contains(substring)
    }

    /// Concatenated text content of this node and its descendants, turning `<br>` into `\n`.
    public var textContent: String {
        if isText { return text ?? "" }
        if tag == "br" { return "\n" }
        var out = ""
        collectText(into: &out)
        return out
    }

    /// Normalized single-line text with collapsed spaces/tabs and trimmed whitespace.
    public var normalizedText: String {
        textContent
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalized text that preserves explicit `<br>` line breaks while collapsing spaces on each line.
    public var multilineText: String {
        let lines = textContent
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: "\n")
            .map {
                $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        var compact: [String] = []
        for line in lines {
            if line.isEmpty {
                if compact.last?.isEmpty == false {
                    compact.append("")
                }
            } else {
                compact.append(line)
            }
        }
        return compact.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collectText(into out: inout String) {
        for child in children {
            if child.isText {
                out.append(child.text ?? "")
            } else if child.tag == "br" {
                out.append("\n")
            } else {
                child.collectText(into: &out)
            }
        }
    }

    public func firstDescendant(where predicate: (HTMLNode) -> Bool) -> HTMLNode? {
        for child in children where !child.isText {
            if predicate(child) { return child }
            if let hit = child.firstDescendant(where: predicate) { return hit }
        }
        return nil
    }

    public func descendants(where predicate: (HTMLNode) -> Bool) -> [HTMLNode] {
        var result: [HTMLNode] = []
        collectDescendants(where: predicate, into: &result)
        return result
    }

    private func collectDescendants(where predicate: (HTMLNode) -> Bool, into result: inout [HTMLNode]) {
        for child in children where !child.isText {
            if predicate(child) { result.append(child) }
            child.collectDescendants(where: predicate, into: &result)
        }
    }

    public func firstByClass(_ className: String) -> HTMLNode? {
        firstDescendant { $0.hasClass(className) }
    }

    public func allByClass(_ className: String) -> [HTMLNode] {
        descendants { $0.hasClass(className) }
    }

    public func firstByTag(_ tagName: String) -> HTMLNode? {
        let lower = tagName.lowercased()
        return firstDescendant { $0.tag == lower }
    }

    public func allByTag(_ tagName: String) -> [HTMLNode] {
        let lower = tagName.lowercased()
        return descendants { $0.tag == lower }
    }

    public func hasAncestor(where predicate: (HTMLNode) -> Bool) -> Bool {
        var cur = parent
        while let p = cur {
            if predicate(p) { return true }
            cur = p.parent
        }
        return false
    }
}

public enum SimpleHTMLParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]

    private static let rawIgnoreTags: Set<String> = [
        "script", "style", "noscript", "template", "svg",
    ]

    private static let pClosingBlockTags: Set<String> = [
        "address", "article", "aside", "blockquote", "details", "div", "dl",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3",
        "h4", "h5", "h6", "header", "hr", "main", "menu", "nav", "ol", "p",
        "pre", "section", "table", "ul",
    ]

    public static func parse(_ html: String) -> HTMLNode {
        let root = HTMLNode(tag: "#document")
        var stack: [HTMLNode] = [root]

        let bytes = Array(html.utf8)
        let n = bytes.count
        var i = 0

        func sliceString(_ start: Int, _ end: Int) -> String {
            guard start < end else { return "" }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }

        func appendChild(_ node: HTMLNode) {
            guard let parent = stack.last else { return }
            node.parent = parent
            parent.children.append(node)
        }

        func isASCIIWhitespace(_ b: UInt8) -> Bool {
            b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C
        }

        func isTagNameByte(_ b: UInt8) -> Bool {
            (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39)
                || b == 0x2D || b == 0x3A || b == 0x5F
        }

        while i < n {
            // Find next '<'
            let textStart = i
            while i < n && bytes[i] != 0x3C /* '<' */ {
                i += 1
            }
            if i > textStart {
                let rawText = sliceString(textStart, i)
                let decoded = decodeHTMLEntities(rawText)
                if !decoded.isEmpty {
                    appendChild(HTMLNode(tag: "#text", text: decoded))
                }
            }
            guard i < n else { break }

            // Handle HTML comments `<!-- ... -->` (including HTML5 abrupt-closing `<!-->` / `<!--->`)
            if i + 3 < n && bytes[i + 1] == 0x21 /* '!' */ && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
                i += 4
                if i < n && bytes[i] == 0x3E /* '>' */ {
                    i += 1
                    continue
                }
                if i + 1 < n && bytes[i] == 0x2D && bytes[i + 1] == 0x3E {
                    i += 2
                    continue
                }
                var foundEnd = false
                while i + 2 < n {
                    if bytes[i] == 0x2D && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
                        i += 3
                        foundEnd = true
                        break
                    }
                    i += 1
                }
                if !foundEnd {
                    i = n
                }
                continue
            }
            if i + 1 < n && (bytes[i + 1] == 0x21 /* '!' */ || bytes[i + 1] == 0x3F /* '?' */) {
                i += 2
                while i < n && bytes[i] != 0x3E /* '>' */ { i += 1 }
                if i < n { i += 1 }
                continue
            }

            // Closing tag `</tag>`
            if i + 1 < n && bytes[i + 1] == 0x2F /* '/' */ {
                i += 2
                while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                let nameStart = i
                while i < n && isTagNameByte(bytes[i]) { i += 1 }
                let closeName = sliceString(nameStart, i).lowercased()
                while i < n && bytes[i] != 0x3E { i += 1 }
                if i < n { i += 1 }

                if !closeName.isEmpty,
                   let matchIdx = stack.lastIndex(where: { $0.tag == closeName }),
                   matchIdx > 0 {
                    // Guard against popping way past enclosing structural containers on bad markup
                    if stack.count - matchIdx <= 12 {
                        stack.removeSubrange(matchIdx..<stack.count)
                    } else {
                        stack.removeLast()
                    }
                }
                continue
            }

            // Opening tag `<tag attr="val" ...>`
            let tagOpenPos = i
            i += 1
            let nameStart = i
            while i < n && isTagNameByte(bytes[i]) { i += 1 }
            let tagName = sliceString(nameStart, i).lowercased()
            guard !tagName.isEmpty else {
                // Lone '<' in prose text
                appendChild(HTMLNode(tag: "#text", text: "<"))
                i = tagOpenPos + 1
                continue
            }

            var attrs: [String: String] = [:]
            var selfClosing = false

            while i < n {
                while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                guard i < n else { break }
                if bytes[i] == 0x3E /* '>' */ {
                    i += 1
                    break
                }
                if bytes[i] == 0x2F /* '/' */ {
                    selfClosing = true
                    i += 1
                    if i < n && bytes[i] == 0x3E {
                        i += 1
                        break
                    }
                    continue
                }

                // Read attribute name
                let attrNameStart = i
                while i < n && !isASCIIWhitespace(bytes[i]) && bytes[i] != 0x3D /* '=' */ && bytes[i] != 0x3E && bytes[i] != 0x2F {
                    i += 1
                }
                let attrName = sliceString(attrNameStart, i).lowercased()
                while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }

                var attrValue = ""
                if i < n && bytes[i] == 0x3D /* '=' */ {
                    i += 1
                    while i < n && isASCIIWhitespace(bytes[i]) { i += 1 }
                    if i < n && (bytes[i] == 0x22 /* '"' */ || bytes[i] == 0x27 /* '\'' */) {
                        let quote = bytes[i]
                        i += 1
                        let valStart = i
                        while i < n && bytes[i] != quote { i += 1 }
                        attrValue = decodeHTMLEntities(sliceString(valStart, i))
                        if i < n && bytes[i] == quote { i += 1 }
                    } else {
                        let valStart = i
                        while i < n && !isASCIIWhitespace(bytes[i]) && bytes[i] != 0x3E {
                            i += 1
                        }
                        attrValue = decodeHTMLEntities(sliceString(valStart, i))
                    }
                }
                if !attrName.isEmpty {
                    attrs[attrName] = attrValue
                }
            }

            // Skip raw-content / decorative tags (`<script>`, `<style>`, `<svg>`, etc.)
            if rawIgnoreTags.contains(tagName) {
                if !selfClosing {
                    skipUntilClosingTag(tagName, bytes: bytes, index: &i)
                }
                continue
            }

            // HTML5 implicit closures for unclosed `<p>` and `<li>`
            if let top = stack.last {
                if top.tag == "p" && pClosingBlockTags.contains(tagName) {
                    stack.removeLast()
                } else if top.tag == "li" && tagName == "li" {
                    stack.removeLast()
                }
            }

            let element = HTMLNode(tag: tagName, attributes: attrs)
            appendChild(element)
            if !selfClosing && !voidTags.contains(tagName) {
                stack.append(element)
            }
        }

        return root
    }

    private static func skipUntilClosingTag(_ tagName: String, bytes: [UInt8], index i: inout Int) {
        let target = Array("</\(tagName)".utf8)
        let tLen = target.count
        let n = bytes.count
        var depth = 1
        let openTarget = Array("<\(tagName)".utf8)
        let oLen = openTarget.count

        while i < n && depth > 0 {
            if bytes[i] == 0x3C /* '<' */ {
                // Check closing `</tagName`
                if i + tLen <= n && matchesCaseInsensitive(bytes: bytes, at: i, pattern: target) {
                    let after = i + tLen
                    if after >= n || bytes[after] == 0x3E || bytes[after] == 0x20 || bytes[after] == 0x09 || bytes[after] == 0x0A || bytes[after] == 0x0D {
                        depth -= 1
                        i = after
                        while i < n && bytes[i] != 0x3E { i += 1 }
                        if i < n { i += 1 }
                        continue
                    }
                }
                // Check nested `<svg ...>` — scan complete opening tag and ignore self-closing `<svg ... />`
                if tagName == "svg", i + oLen <= n && matchesCaseInsensitive(bytes: bytes, at: i, pattern: openTarget) {
                    let after = i + oLen
                    let isBoundary = after >= n
                        || bytes[after] == 0x3E
                        || bytes[after] == 0x20
                        || bytes[after] == 0x09
                        || bytes[after] == 0x0A
                        || bytes[after] == 0x0D
                        || bytes[after] == 0x2F
                    if isBoundary {
                        var cursor = after
                        var quote: UInt8 = 0
                        var lastNonSpaceBeforeGT: UInt8 = 0
                        while cursor < n {
                            let b = bytes[cursor]
                            if quote != 0 {
                                if b == quote {
                                    quote = 0
                                    lastNonSpaceBeforeGT = b
                                }
                            } else {
                                if b == 0x22 /* '"' */ || b == 0x27 /* '\'' */ {
                                    quote = b
                                    lastNonSpaceBeforeGT = b
                                } else if b == 0x3E /* '>' */ {
                                    cursor += 1
                                    break
                                } else if b != 0x20 && b != 0x09 && b != 0x0A && b != 0x0D && b != 0x0C {
                                    lastNonSpaceBeforeGT = b
                                }
                            }
                            cursor += 1
                        }
                        let isSelfClosing = (lastNonSpaceBeforeGT == 0x2F /* '/' */)
                        if !isSelfClosing {
                            depth += 1
                        }
                        i = cursor
                        continue
                    }
                }
            }
            i += 1
        }
    }

    private static func matchesCaseInsensitive(bytes: [UInt8], at start: Int, pattern: [UInt8]) -> Bool {
        for j in 0..<pattern.count {
            var b = bytes[start + j]
            if b >= 0x41 && b <= 0x5A { b += 32 }
            if b != pattern[j] { return false }
        }
        return true
    }
}
