import Foundation

/// Turns copied web content into Markdown. It reads the markup only: nothing is
/// loaded or run, so pasting never contacts a website.
enum HTMLMarkdown {
    /// Nil when the content has no formatting worth keeping.
    static func convert(_ html: String) -> String? {
        // Scripts and styles would otherwise be read as text, and the parser
        // drops `mark`, which is newer than it is.
        let source = html.replacingOccurrences(of: #"(?is)<(script|style|title|template)\b.*?</\1\s*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<mark\b[^>]*>"#, with: "<span class='\(markClass)'>", options: .regularExpression)
            .replacingOccurrences(of: "</mark>", with: "</span>", options: .caseInsensitive)
        guard let document = try? XMLDocument(xmlString: source, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let body = (try? document.nodes(forXPath: "//*[local-name()='body']"))?.first ?? document.rootElement() else { return nil }
        var writer = Writer()
        writer.blocks(body, indent: "")
        guard writer.formatted else { return nil }
        let text = writer.lines.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .newlines)
    }

    private static let markClass = "foglio-mark"

    private struct Writer {
        var lines: [String] = []
        var formatted = false
        private var pending = ""

        private static let containers: Set = ["p", "div", "section", "article", "main", "header", "footer", "ul", "ol", "li", "blockquote", "pre", "hr",
                                              "table", "h1", "h2", "h3", "h4", "h5", "h6", "body", "figure", "dl", "dt", "dd"]

        mutating func blocks(_ node: XMLNode, indent: String) {
            for child in node.children ?? [] {
                let name = child.localName?.lowercased() ?? ""
                guard child.kind == .element, Self.containers.contains(name) || contains(child) else { pending += inline(child); continue }
                flush(indent)
                switch name {
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    formatted = true
                    paragraph(String(repeating: "#", count: min(4, Int(name.dropFirst())!)) + " " + trimmed(inline(child, plainBold: true)), indent)
                case "ul", "ol": list(child, ordered: name == "ol", indent: indent); if indent.isEmpty { gap() }
                case "blockquote":
                    formatted = true
                    var inner = Writer(); inner.blocks(child, indent: "")
                    inner.flush("")
                    gap(); lines += inner.lines.filter { !$0.isEmpty }.map { "> " + $0 }; gap()
                case "pre":
                    formatted = true
                    let code = (child.stringValue ?? "").trimmingCharacters(in: .newlines)
                    gap(); lines += ["```"] + code.components(separatedBy: "\n") + ["```"]; gap()
                case "hr": formatted = true; gap(); lines.append("---"); gap()
                case "table": table(child)
                default:
                    blocks(child, indent: indent); flush(indent)
                    if name == "p" || name == "dl" { gap() }
                }
            }
            flush(indent)
        }

        /// Google Docs and others wrap whole paragraphs in an inline element.
        private func contains(_ node: XMLNode) -> Bool {
            (node.children ?? []).contains { $0.kind == .element && (Self.containers.contains($0.localName?.lowercased() ?? "") || contains($0)) }
        }

        private mutating func list(_ node: XMLNode, ordered: Bool, indent: String) {
            formatted = true
            var number = (node as? XMLElement)?.attribute(forName: "start")?.stringValue.flatMap(Int.init).map { max(0, $0) } ?? 1
            for item in node.children ?? [] where item.kind == .element {
                let name = item.localName?.lowercased()
                if name == "ul" || name == "ol" { list(item, ordered: name == "ol", indent: indent + "    "); continue }
                var text = "", nested: [XMLNode] = []
                func collect(_ node: XMLNode) {
                    for child in node.children ?? [] {
                        let name = child.localName?.lowercased() ?? ""
                        if name == "ul" || name == "ol" { nested.append(child) }
                        else if child.kind == .element, contains(child) || ["p", "div"].contains(name) { collect(child); text += " " }
                        else { text += inline(child) }
                    }
                }
                collect(item)
                let box = ((try? item.nodes(forXPath: ".//*[local-name()='input'][@type='checkbox']"))?.first as? XMLElement)
                let marker = box.map { $0.attribute(forName: "checked") != nil ? "- [x] " : "- [ ] " } ?? (ordered ? "\(number). " : "- ")
                lines.append(indent + marker + trimmed(text).replacingOccurrences(of: "\n", with: " "))
                number += 1
                for child in nested { list(child, ordered: child.localName?.lowercased() == "ol", indent: indent + "    ") }
            }
        }

        private mutating func table(_ node: XMLNode) {
            let rows = ((try? node.nodes(forXPath: ".//*[local-name()='tr']")) ?? []).map { row in
                (row.children ?? []).filter { ["td", "th"].contains($0.localName?.lowercased() ?? "") }.map { cell in
                    trimmed(inline(cell, plainBold: cell.localName?.lowercased() == "th")).replacingOccurrences(of: "\n", with: "<br>").replacingOccurrences(of: "|", with: "\\|")
                }
            }.filter { !$0.isEmpty }
            guard let columns = rows.map(\.count).max() else { return }
            formatted = true
            gap()
            for (index, row) in rows.enumerated() {
                lines.append("| " + (row + Array(repeating: "", count: columns - row.count)).joined(separator: " | ") + " |")
                if index == 0 { lines.append("| " + Array(repeating: "---", count: columns).joined(separator: " | ") + " |") }
            }
            gap()
        }

        private mutating func inline(_ node: XMLNode, plainBold: Bool = false) -> String {
            guard let element = node as? XMLElement else {
                guard node.kind == .text else { return "" }
                return InlineMarkdown.escape((node.stringValue ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
            }
            let name = element.localName?.lowercased() ?? ""
            if name == "br" { return "\n" }
            if ["img", "input", "svg", "button"].contains(name) { return "" }
            if name == "code" || name == "kbd" || name == "tt" {
                let text = element.stringValue ?? ""
                guard !text.isEmpty, !text.contains("`"), !text.contains("\n") else { return InlineMarkdown.escape(text) }
                formatted = true
                return "`" + text + "`"
            }
            var text = ""
            for child in element.children ?? [] { text += inline(child, plainBold: plainBold) }
            guard !trimmed(text).isEmpty else { return text }
            let style = element.attribute(forName: "style")?.stringValue?.lowercased().replacingOccurrences(of: " ", with: "") ?? ""
            func styled(_ pattern: String) -> Bool { style.range(of: pattern, options: .regularExpression) != nil }
            let normal = styled("font-weight:(normal|400)")
            if !plainBold, (["strong", "b"].contains(name) && !normal) || styled("font-weight:(bold|[6-9]00)") { text = wrap(text, "**", "**") }
            if (["em", "i"].contains(name) && !styled("font-style:normal")) || styled("font-style:italic") { text = wrap(text, "_", "_") }
            if ["s", "del", "strike"].contains(name) || styled("text-decoration[a-z-]*:line-through") { text = wrap(text, "~~", "~~") }
            if element.attribute(forName: "class")?.stringValue == HTMLMarkdown.markClass { text = wrap(text, "<mark>", "</mark>") }
            if name == "u" { text = wrap(text, "<u>", "</u>") }
            if name == "a", let target = element.attribute(forName: "href")?.stringValue, InlineMarkdown.safeURL(target) != nil, !target.contains(")") {
                text = wrap(text, "[", "](" + target + ")")
            }
            return text
        }

        /// Marks touch the letters, because "** bold**" is not bold in Markdown.
        private mutating func wrap(_ text: String, _ open: String, _ close: String) -> String {
            formatted = true
            return text.components(separatedBy: "\n").map { line in
                let core = trimmed(line)
                guard !core.isEmpty, !(core.hasPrefix(open) && open != "[") else { return line }
                return (line.first == " " ? " " : "") + open + core + close + (line.last == " " ? " " : "")
            }.joined(separator: "\n")
        }

        private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        private mutating func gap() { if lines.last?.isEmpty == false { lines.append("") } }
        private mutating func paragraph(_ text: String, _ indent: String) { gap(); lines.append(indent + text); gap() }
        mutating func flush(_ indent: String) {
            let text = trimmed(pending)
            pending = ""
            if !text.isEmpty { lines += text.components(separatedBy: "\n").map { indent + trimmed($0) } }
        }
    }
}
