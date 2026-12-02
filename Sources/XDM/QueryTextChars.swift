/// What query text may hold RAW: the CL engine's one owner,
/// FN::QUERY-TEXT-CHAR-P (cl plan-0246, decision 435), taken by this
/// port's XQuery reader (cl plan-0335, decision 532) and by both its XPath
/// readers (cl plan-0338, decision 540). It lives here, below XQueryParser
/// and XPath alike, so the generated reader and the hand-written
/// XPathParser ask the one rule (until cl plan-0338 it was XQueryParser's
/// `Notes`, out of XPath's reach).
public enum QueryTextChars {
    /// XML 1.0 [2] Char.
    public static func isXMLChar(_ c: UInt32) -> Bool {
        c == 9 || c == 10 || c == 13 || (0x20...0xD7FF).contains(c) || (0xE000...0xFFFD).contains(c)
            || (0x10000...0x10FFFF).contains(c)
    }

    /// XML 1.1 [2a] RestrictedChar (FN::RESTRICTED-CHAR-P): the C0 and C1
    /// controls but U+0085, which an XML 1.1 document may hold only as
    /// references.
    public static func isRestrictedChar(_ c: UInt32) -> Bool {
        (0x1...0x8).contains(c) || (0xB...0xC).contains(c) || (0xE...0x1F).contains(c)
            || (0x7F...0x84).contains(c) || (0x86...0x9F).contains(c)
    }

    /// May C stand RAW in query text? A raw character is a permitted
    /// character of the version in use — XML 1.0's Char under 3.1 with the
    /// 1.0 binding or none, XML 1.1's under the 1.1 binding and under 4.0 —
    /// and, where REFERENCES (XQuery, which can write a character as a
    /// reference) and the XML 1.1 rules apply (4.0, or the 1.1 binding),
    /// not a RestrictedChar: XQuery 4.0 Extra-grammatical Constraints, `It
    /// is RECOMMENDED that implementations should follow the XML 1.1 rules
    /// in this respect' (taken; its `MAY allow C1 control characters to be
    /// used directly' is not). XPath has no references, so a control its
    /// version's Char admits stands raw there (decision 497), and only a
    /// non-Char is refused (FN::REFUSE-RAW-XPATH-NON-CHAR).
    public static func isQueryTextChar(_ c: UInt32, references: Bool, xml11: Bool, v40: Bool) -> Bool {
        let rules11 = xml11 || v40
        let permitted = isXMLChar(c) || (rules11 && (0x1...0x1F).contains(c))
        return permitted && !(references && rules11 && isRestrictedChar(c))
    }

    /// The index of the first character of TEXT that `isQueryTextChar`
    /// refuses (FN::QUERY-TEXT-REFUSAL), or nil. Printable ASCII, the bulk
    /// of any query, is answered without asking.
    public static func queryTextRefusal(_ text: [UInt32], references: Bool, xml11: Bool, v40: Bool) -> Int? {
        text.firstIndex { !((0x20...0x7E).contains($0) || isQueryTextChar($0, references: references, xml11: xml11, v40: v40)) }
    }
}
