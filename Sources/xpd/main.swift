// `xpd`: this port's leg of the canonical piece document parity matrix
// (cl-xml-vocabularies docs/canonical-piece-document.xhtml).
//
//   xpd write IN.xml OUT.xpd    parse IN with the scaffold, write its canonical bytes
//   xpd read  IN.xpd OUT.xml    read canonical bytes, serialise as XML
//   xpd batch JOBS              one job per line: write|read<TAB>IN<TAB>OUT
//
// Each job answers one line on stdout: `ok`, `refused<TAB>REASON<TAB>DETAIL`
// (a reader's refusal, the format's reason words) or `error<TAB>MESSAGE`.

import Foundation
import XDM
import XSLT

func flat(_ s: String) -> String {
    s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
}

func job(_ op: String, _ input: String, _ output: String) -> String {
    guard let data = FileManager.default.contents(atPath: input) else { return "error\tcannot read \(input)" }
    do {
        switch op {
        case "write":
            // External parsed entities are read relative to the document
            // (XML 1.0 §4.2.2: a relative system identifier is relative to
            // the resource holding the declaration).
            let base = URL(fileURLWithPath: input)
            let doc = try ScaffoldLoader.load(bytes: [UInt8](data)) { systemID in
                guard let url = URL(string: systemID, relativeTo: base), url.isFileURL,
                      let octets = FileManager.default.contents(atPath: url.path) else {
                    throw XDMError(.FODC0002, "cannot read \(systemID)")
                }
                return [UInt8](octets)
            }
            let bytes = CanonicalPiece.write(doc.root)
            try Data(bytes).write(to: URL(fileURLWithPath: output))
        case "read":
            let root = try CanonicalPiece.read([UInt8](data))
            let xml = try Serializer.serialize(root, parameters: SerializationParameters(omitXMLDeclaration: true))
            try Data(xml.utf8).write(to: URL(fileURLWithPath: output))
        default:
            return "error\tunknown operation \(op)"
        }
        return "ok"
    } catch let r as CanonicalPiece.Refusal {
        return "refused\t\(r.reason)\t\(flat(r.detail))"
    } catch {
        return "error\t\(flat(String(describing: error)))"
    }
}

let args = CommandLine.arguments
if args.count == 3, args[1] == "batch" {
    let jobs = (try? String(contentsOfFile: args[2], encoding: .utf8)) ?? ""
    for line in jobs.split(separator: "\n", omittingEmptySubsequences: true) {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let answer = parts.count == 3 ? job(parts[0], parts[1], parts[2]) : "error\tbad job line"
        print(answer)
        fflush(stdout)
    }
} else if args.count == 4 {
    let answer = job(args[1], args[2], args[3])
    print(answer)
    exit(answer == "ok" ? 0 : 1)
} else {
    FileHandle.standardError.write(Data("usage: xpd write IN.xml OUT.xpd | xpd read IN.xpd OUT.xml | xpd batch JOBS\n".utf8))
    exit(2)
}
