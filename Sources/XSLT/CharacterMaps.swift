import XDM

/// The stylesheet's xsl:character-map declarations across its modules,
/// merged by import precedence (XSLT 3.0 §26.1) — THE ONE place a
/// use-character-maps list becomes the serializer's character → string map.
///
/// "When a character map is used by an output definition or another
/// character map, the character map with the highest import precedence is
/// used." [ERR XTSE1580] two maps of one name at one precedence, unless one
/// of higher precedence exists; [ERR XTSE1590] a name in use-character-maps
/// that no xsl:character-map declares; [ERR XTSE1600] a map that uses
/// itself, directly or indirectly.
///
/// Collected as LAYERS, lowest precedence first, with OutputDefinition's
/// splice: an imported module's layers sit wholly below this module's own,
/// an included module's own layer joins it. Names are EXPANDED where they
/// are written (`StylesheetCompiler.expandName`), so two prefixes for one
/// URI name one map. Resolved once, when the principal module is complete.
struct CharacterMaps {
    /// One xsl:character-map: its own entries, and the maps it uses.
    struct Declaration {
        let name: String
        let own: [Character: String]
        let uses: [String]
    }

    /// Lowest precedence first; never empty — the last is the module's own.
    private(set) var layers: [[Declaration]] = [[]]

    /// An xsl:character-map in THIS module.
    mutating func declare(_ declaration: Declaration) {
        layers[layers.count - 1].append(declaration)
    }

    /// Splice a compiled sub-module's declarations (see OutputDefinition.splice).
    mutating func splice(_ other: CharacterMaps, imported: Bool) {
        let own = layers.removeLast()
        if imported {
            layers += other.layers
            layers.append(own)
        } else {
            layers += other.layers.dropLast()
            layers.append(own + (other.layers.last ?? []))
        }
    }

    /// The declaration NAME resolves to: the one in the highest layer
    /// that declares it, and only one there.
    func declaration(_ name: String) throws -> Declaration {
        for layer in layers.reversed() {
            let here = layer.filter { $0.name == name }
            if here.count > 1 {
                throw XSLTError.staticError(.XTSE1580,
                    "two xsl:character-map declarations named \(name) at the same import "
                    + "precedence, and none of higher precedence")
            }
            if let only = here.first { return only }
        }
        throw XSLTError.staticError(.XTSE1590,
            "use-character-maps names \(name), which no xsl:character-map declares")
    }

    /// The combined map for USED, an output definition's use-character-maps
    /// in order: a later map wins a character over an earlier one, and a
    /// map's own entries over those of the maps it uses.
    func resolve(_ used: [String]) throws -> [Character: String] {
        var resolved: [String: [Character: String]] = [:]
        func entries(_ name: String, _ resolving: [String]) throws -> [Character: String] {
            if let known = resolved[name] { return known }
            guard !resolving.contains(name) else {
                throw XSLTError.staticError(.XTSE1600,
                    "xsl:character-map \(name) uses itself: "
                    + (resolving + [name]).joined(separator: " → "))
            }
            let declared = try declaration(name)
            var map: [Character: String] = [:]
            for inner in declared.uses {
                map.merge(try entries(inner, resolving + [name])) { _, theirs in theirs }
            }
            map.merge(declared.own) { _, own in own }
            resolved[name] = map
            return map
        }
        // Every declaration is checked, used or not: the three errors
        // are static, about the stylesheet rather than this output.
        for name in Set(layers.joined().map(\.name)).sorted() { _ = try entries(name, []) }
        var combined: [Character: String] = [:]
        for name in used {
            combined.merge(try entries(name, [])) { _, theirs in theirs }
        }
        return combined
    }
}
