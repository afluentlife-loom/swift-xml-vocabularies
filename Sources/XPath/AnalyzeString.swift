import Foundation
import XDM

/// fn:analyze-string (F&O 3.1 §5.6.6): the input as an
/// fn:analyze-string-result element of fn:match and fn:non-match
/// children, with each participating captured group as an fn:group
/// element nested as the groups nest in the pattern. Declared and not
/// implemented until plan-0019 S3 (35 QT3 cases).
extension FunctionLibrary {

    static let analyzeStringFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "analyze-string", minArity: 2, maxArity: 3) { args, env in
            let input = stringOrEmpty(args[0])
            let compiled = try compileRegex(args, patternIndex: 1, flagsIndex: 2, env)
            if compiled.matchesEmptyString {
                throw XDMError(.FORX0003, "pattern \"\(compiled.source)\" matches a zero-length string")
            }
            let flags = args.count > 2 ? stringOrEmpty(args[2]) : ""
            let parents = AnalyzeString.groupParents(stringOrEmpty(args[1]),
                                                     literal: flags.contains("q"),
                                                     extended: flags.contains("x"))
            return [.node(try AnalyzeString.result(input, try compiled.allMatches(in: input), parents))]
        },
    ]
}

enum AnalyzeString {
    static func name(_ local: String) -> QName {
        QName(namespaceURI: fnNamespace, localName: local, prefix: "fn")
    }

    /// For each capturing group N (index N), the number of the capturing
    /// group it is written inside, 0 for none: read from the pattern's
    /// parentheses, skipping escapes, character classes (nested, for
    /// class subtraction) and the non-capturing `(?:`.
    static func groupParents(_ pattern: String, literal: Bool, extended: Bool) -> [Int] {
        var parents = [0]
        guard !literal else { return parents }
        let s = Array(pattern.unicodeScalars.filter { !extended || !($0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r") })
        var stack: [Int] = []      // the capturing group each open parenthesis is, 0 if none
        var enclosing: Int { stack.last(where: { $0 != 0 }) ?? 0 }
        var classDepth = 0
        var i = 0
        while i < s.count {
            let c = s[i]
            if c == "\\" { i += 2; continue }
            if classDepth > 0 {
                if c == "[" { classDepth += 1 } else if c == "]" { classDepth -= 1 }
            } else if c == "[" {
                classDepth = 1
            } else if c == "(" {
                if i + 1 < s.count, s[i + 1] == "?" {
                    stack.append(0)
                } else {
                    parents.append(enclosing)
                    stack.append(parents.count - 1)
                }
            } else if c == ")" {
                _ = stack.popLast()
            }
            i += 1
        }
        return parents
    }

    static func result(_ input: String, _ matches: [RegexMatch], _ parents: [Int]) throws -> TreeNode {
        let root = TreeNode(kind: .element, name: name("analyze-string-result"))
        // the result element's name binds `fn': an in-scope namespace of
        // it and its descendants (XDM 3.1 §6.2.2; QT3 analyzeString-028)
        root.namespaceDeclarations["fn"] = fnNamespace
        func text(_ into: TreeNode, _ range: Range<String.Index>) {
            if !range.isEmpty { into.appendChild(TreeNode(kind: .text, content: String(input[range]))) }
        }
        /// The content of RANGE, which group PARENT spans, with its child
        /// groups as elements.
        func content(_ into: TreeNode, _ range: Range<String.Index>, parent: Int, _ match: RegexMatch) {
            var cursor = range.lowerBound
            for n in 1..<min(parents.count, match.groups.count) where parents[n] == parent {
                guard let g = match.groups[n], g.lowerBound >= cursor, g.upperBound <= range.upperBound else { continue }
                text(into, cursor..<g.lowerBound)
                let element = into.appendChild(TreeNode(kind: .element, name: name("group")))
                element.addAttribute(TreeNode(kind: .attribute, name: QName(localName: "nr"), content: String(n)))
                content(element, g, parent: n, match)
                cursor = g.upperBound
            }
            text(into, cursor..<range.upperBound)
        }
        var cursor = input.startIndex
        for match in matches {
            if cursor < match.range.lowerBound {
                let gap = root.appendChild(TreeNode(kind: .element, name: name("non-match")))
                text(gap, cursor..<match.range.lowerBound)
            }
            let element = root.appendChild(TreeNode(kind: .element, name: name("match")))
            content(element, match.range, parent: 0, match)
            cursor = match.range.upperBound
        }
        if cursor < input.endIndex {
            let gap = root.appendChild(TreeNode(kind: .element, name: name("non-match")))
            text(gap, cursor..<input.endIndex)
        }
        return root
    }
}
