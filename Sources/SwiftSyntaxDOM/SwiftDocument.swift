import Foundation
import XDM
import XPath
import SwiftParser
import SwiftSyntax

/// The code DOM of a Swift source file, read through swift-syntax's
/// lossless parser — the Swift twin of `CodeDocument`.
///
///     let code = try SwiftDocument.read(swift: text, path: "Sources/Foo.swift")
///     let names = try code.document.query("//func/@name")
///
/// `document` is the navigator (XPath walks swift-syntax's tree directly);
/// `xml` is the same tree as canonical XML — the differential's unit and
/// what the CL side's swift-dom reads, via the `swift-syntax-xml` tool.
/// A SwiftDocument is one revision, read-only; to change a file, open it in
/// a `SwiftSyntaxEditor`.
public struct SwiftDocument {
    let tree: SyntaxTree
    /// The XPath document over the navigator.
    public let document: XPathDocument

    init(tree: SyntaxTree) {
        self.tree = tree
        document = XPathDocument(root: tree.document)
    }

    /// Parse Swift source TEXT. PATH, when given, becomes the file element's
    /// @path, and its last component its @name — as written, never resolved.
    public static func read(swift text: String, path: String? = nil) -> SwiftDocument {
        SwiftDocument(tree: SyntaxTree(text: text, source: Parser.parse(source: text), path: path))
    }

    /// Read the file at URL (UTF-8).
    public static func read(contentsOf url: URL, path: String? = nil) throws -> SwiftDocument {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw XDMError(.FODC0006, "swift-dom: \(url.path) is not UTF-8")
        }
        return read(swift: text, path: path ?? url.lastPathComponent)
    }

    /// The source text.
    public var text: String { tree.text }
    /// The `file` element.
    public var root: SyntaxDOMNode { tree.root }
    /// Missing tokens the parser supplied to recover: 0 for a file that parses.
    public var missingTokens: Int { tree.missing }
    /// Unexpected-node collections (text the parser could not place).
    public var unexpectedNodes: Int { tree.unexpected }
    /// True when the source parses without recovery.
    public var parsesCleanly: Bool { tree.missing == 0 && tree.unexpected == 0 }

    /// The canonical XML: the `file` element with the parse's damage counts
    /// as @missing / @unexpected, attributes in declared order, text escaped
    /// so that CR and every other character survive an XML parser.
    public var xml: String { SyntaxXML.render(tree) }
}

enum SyntaxXML {
    static func render(_ tree: SyntaxTree) -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        func write(_ n: SyntaxDOMNode, top: Bool) {
            switch n.nodeKind {
            case .text:
                escape(n.value, attribute: false, into: &out)
            case .element:
                out += "<" + n.tag
                for a in n.attributeNodes {
                    out += " " + (a.nodeName?.localName ?? "") + "=\""
                    escape(a.value, attribute: true, into: &out)
                    out += "\""
                }
                if top {
                    out += " missing=\"\(tree.missing)\" unexpected=\"\(tree.unexpected)\""
                }
                if n.childNodes.isEmpty {
                    out += "/>"
                } else {
                    out += ">"
                    for c in n.childNodes { write(c, top: false) }
                    out += "</" + n.tag + ">"
                }
            default:
                break
            }
        }
        for c in tree.document.childNodes { write(c, top: true) }
        out += "\n"
        return out
    }

    /// XML-escape: markup characters always; CR always (an XML parser turns
    /// a literal one into LF); TAB and LF in attributes (or attribute-value
    /// normalisation turns them into spaces); other C0 controls and the
    /// noncharacters as character references.
    static func escape(_ s: String, attribute: Bool, into out: inout String) {
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where attribute: out += "&quot;"
            case "\r": out += "&#13;"
            case "\n" where attribute: out += "&#10;"
            case "\t" where attribute: out += "&#9;"
            default:
                if u.value < 0x20 && u != "\n" && u != "\t" || u.value == 0xFFFE || u.value == 0xFFFF {
                    out += "&#x" + String(u.value, radix: 16, uppercase: true) + ";"
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
    }
}
