import Foundation
import XDM
import XDMGenerated

/// The `xs:` constructor functions — `xs:date("2026-01-01")` and
/// friends.
///
/// These are how the corpus builds typed operands, so without them
/// the whole date/time family is untestable against QT3 no matter how
/// correct it is. They are also the first half of `cast as`: a cast
/// is this plus a static type check, so whatever lands here is reused
/// rather than repeated when casting arrives.
///
/// Types with no constructor here raise XPST0017 rather than falling
/// back to something plausible. A constructor that quietly returns a
/// string when asked for an xs:gYear is worse than one that is absent,
/// because the failure surfaces somewhere else entirely.
public enum Constructors {

    public static let namespaceURI = "http://www.w3.org/2001/XMLSchema"

    /// The types `construct` actually handles.
    ///
    /// XPath 3.1 §3.14.4 gives a constructor to every atomic type but
    /// `xs:anyAtomicType` and `xs:NOTATION`; this engine implements all
    /// of those (xs:dateTimeStamp since plan-0019 S2), so the set is
    /// stated as the spec's rule rather than as a second copy of the
    /// switch below. The function space reads it to decide which `xs:`
    /// rows carry an implementation — a row that does not is still a
    /// row, and names the gap instead of an unknown function.
    static let constructible: Set<String> =
        AtomicTypes.all.subtracting(["anyAtomicType", "NOTATION"])
            .union(listTypes.keys)

    /// The three built-in LIST types, each mapped to its item type
    /// (F&O 3.1 §18.3: "Each of the three built-in list types defined
    /// in [XML Schema Part 2] ... has an associated constructor
    /// function", `xs:NMTOKENS($arg as xs:anyAtomicType?) as
    /// xs:NMTOKEN*`).
    ///
    /// Not in `AtomicTypes` — a list VALUE is a sequence, so the atomic
    /// spine has nothing for them. The engine's emitted table had no row
    /// for them either until 2026-09-12, while the engine itself
    /// answered `xs:NMTOKENS('a b')`, so 365 cases of the W3C survey's
    /// streaming sets refused on `DIMENSIONS!xs:NMTOKENS(.)!xs:decimal(.)`.
    static let listTypes: [String: String] = [
        "NMTOKENS": "NMTOKEN", "IDREFS": "IDREF", "ENTITIES": "ENTITY",
    ]

    /// The built-in union types (XPath 3.1 §2.5.1): not on the atomic
    /// spine, so every place that asks "is this a type" or "is this value
    /// one" names them (`SequenceType`), and casting to them is here.
    static let unionTypes = ["numeric", "error"]

    static func isConstructible(_ localName: String) -> Bool {
        constructible.contains(localName)
    }

    /// The value range of each derived integer type (XSD Part 2 §3.3).
    ///
    /// xs:unsignedLong's true maximum exceeds Int64, so it is capped
    /// at Int64.max here — a declared limit of the same kind as
    /// NumericLimits, not an oversight.
    /// The declared range of each integer type, as BigInt bounds.
    ///
    /// A nil bound means UNBOUNDED, which three groups genuinely are
    /// and the previous `ClosedRange<Int64>` version could not say:
    ///
    ///   * xs:integer itself has no bounds at all;
    ///   * nonNegativeInteger / positiveInteger / nonPositiveInteger /
    ///     negativeInteger are constrained only in SIGN;
    ///   * xs:unsignedLong's maximum is 2^64-1, which does not fit in
    ///     an Int64 — it was capped at Int64.max, so
    ///     xs:unsignedLong("18446744073709551615") was rejected as out
    ///     of range for its own type.
    ///
    /// Returns nil for a name that is not an integer type.
    private static func integerBounds(_ typeName: String)
        -> (minimum: BigInt?, maximum: BigInt?)? {
        switch typeName {
        case "integer":             return (nil, nil)
        case "long":                return (BigInt(Int64.min), BigInt(Int64.max))
        case "int":                 return (BigInt(-2_147_483_648), BigInt(2_147_483_647))
        case "short":               return (BigInt(-32_768), BigInt(32_767))
        case "byte":                return (BigInt(-128), BigInt(127))
        case "nonNegativeInteger":  return (BigInt(0), nil)
        case "positiveInteger":     return (BigInt(1), nil)
        case "nonPositiveInteger":  return (nil, BigInt(0))
        case "negativeInteger":     return (nil, BigInt(-1))
        case "unsignedLong":        return (BigInt(0), BigInt(decimal: "18446744073709551615"))
        case "unsignedInt":         return (BigInt(0), BigInt(4_294_967_295))
        case "unsignedShort":       return (BigInt(0), BigInt(65_535))
        case "unsignedByte":        return (BigInt(0), BigInt(255))
        default:                    return nil
        }
    }

    /// The prefixes XPath 3.1 §2.1.1 predeclares in every static
    /// context. They are the only ones a runtime constructor can
    /// resolve without seeing the query's namespace declarations.
    static let predeclaredNamespaces: [String: String] = [
        "fn": fnNamespace,
        "xs": Constructors.namespaceURI,
        "math": "http://www.w3.org/2005/xpath-functions/math",
        "map": MapArrayLibrary.mapNamespace,
        "array": MapArrayLibrary.arrayNamespace,
        "err": "http://www.w3.org/2005/xqt-errors",
    ]

    /// The family ATOM casts FROM in the casting table. The table's ROWS
    /// are primitive families — every string-derived type casts from
    /// the `string` row, every duration from `duration` — while
    /// `familyByTypeName` gives a type's TARGET family (NCName → name-f,
    /// dayTimeDuration → dt-duration), so the source is read from the
    /// primitive. The binary types are derived strings here, and are
    /// their own rows. Nil for a value the table has no row for, which
    /// is then not judged here.
    static func castFamily(of atom: AtomicValue) -> CastFamily? {
        switch atom.derivedTypeName {
        case "base64Binary": return .base64Binary
        case "hexBinary": return .hexBinary
        default: break
        }
        switch atom.primitive {
        case .string, .untypedAtomic: return .string
        case .boolean: return .boolean
        case .number: return .numeric
        case .anyURI: return .anyUri
        case .qName: return .qname
        case .dateTime: return .dateTime
        case .date: return .date
        case .time: return .time
        case .gregorian(let g): return CastMatrix.familyByTypeName[g.kind.rawValue]
        case .duration: return .duration
        case .derived: return nil
        }
    }

    static func isDecimalLexicalForm(_ text: String) -> Bool {
        var body = Substring(text)
        if body.first == "+" || body.first == "-" { body = body.dropFirst() }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        let digits = parts.joined()
        return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Is VALUE (whitespace already normalized by the type's facet) in the
    /// lexical space of the string-derived type LOCALNAME? XSD 1.1 Part 2
    /// §3.4: language by its pattern, NMTOKEN / Name / NCName (and ID,
    /// IDREF, ENTITY, which are NCNames) by the XML productions
    /// `XMLNameChars` holds.
    static func inLexicalSpace(_ value: String, _ localName: String) -> Bool {
        let scalars = value.unicodeScalars
        switch localName {
        case "normalizedString", "token":
            return true
        case "language":
            // [a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*
            let parts = value.split(separator: "-", omittingEmptySubsequences: false)
            return parts.enumerated().allSatisfy { i, part in
                (1...8).contains(part.count) && part.unicodeScalars.allSatisfy {
                    $0.isASCII && (i == 0 ? $0.properties.isAlphabetic
                                          : $0.properties.isAlphabetic || ("0"..."9").contains($0))
                }
            }
        case "NMTOKEN":
            return !scalars.isEmpty && scalars.allSatisfy(XMLNameChars.isNameChar)
        case "Name":
            guard let first = scalars.first, XMLNameChars.isNameStart(first) else { return false }
            return scalars.dropFirst().allSatisfy(XMLNameChars.isNameChar)
        default:   // NCName, ID, IDREF, ENTITY
            return XMLNameChars.isNCName(value)
        }
    }

    /// NAMESPACES are the statically known namespaces an xs:QName's
    /// prefix resolves against (XPath 3.1 §3.14.2: a cast to xs:QName
    /// "uses the statically known namespaces"), over the predeclared set.
    /// The binding of "" there, when present, is the default element
    /// namespace, which an unprefixed name takes.
    public static func construct(_ localName: String,
                                 _ argument: XDMSequence,
                                 namespaces: [String: String] = [:]) throws -> XDMSequence {
        // Every constructor is empty-preserving: xs:date(()) is the
        // empty sequence, not an error.
        guard let atom = try argument.singletonAtomic() else { return [] }
        // The union types (F&O 3.1 §19.3.5, casting to a union): a value
        // already of a member type is unchanged; anything else is cast to
        // the first member that accepts it — for xs:numeric that is
        // xs:double, whose lexical space admits every numeric literal, so
        // '12' is 12e0. xs:error has no members: no value casts to it.
        if localName == "numeric" {
            if case .number = atom.primitive { return [.atomic(atom)] }
            return try construct("double", [.atomic(atom)], namespaces: namespaces)
        }
        if localName == "error" {
            throw XDMError(.FORG0001, "xs:error has no values: \(atom.lexicalForm) cannot be cast to it")
        }
        // The casting table first (F&O 3.1 §19.1, Table 7): a cast it
        // does not allow is a TYPE error, XPTY0004, whatever the value's
        // lexical form — `xs:double("1e5") cast as xs:date` asks a
        // question about types, not about "100000". The table is
        // generated from the CL engine (CastMatrix) and was consulted by
        // nothing, so every such cast parsed the text and raised
        // FORG0001 (490 QT3 cases, prod/CastExpr; plan-0014 S4).
        if let source = castFamily(of: atom),
           let target = CastMatrix.familyByTypeName[localName],
           !CastMatrix.isAllowed(from: source, to: target) {
            throw XDMError(.XPTY0004, "a value of type \(atom.xsdTypeName) cannot be cast to xs:\(localName)")
        }
        // BY VALUE where the source is not a string (F&O 3.1 §19.1.2–
        // 19.1.6): a number to a boolean, a dateTime to its date, a
        // duration to one of its halves, hexBinary to base64Binary. Each
        // went through the source's canonical lexical form until
        // plan-0019 S2, which the target then refused — "10" is not a
        // boolean, "1999-05-31T13:20:00" not a time — or, for the
        // durations and the binary types, mis-read: xs:duration("PT10H")
        // cast as xs:yearMonthDuration kept its ten hours.
        if let value = try castByValue(atom, to: localName) {
            return [.atomic(value)]
        }
        let text = atom.lexicalForm

        func parsed<T>(_ value: T?, _ type: String) throws -> T {
            guard let value else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(type)")
            }
            return value
        }
        /// A lexically perfect year past the declared limit is FODT0001
        /// (F&O 3.1 §9.1.1, the implementation's limit), not the FORG0001
        /// of a malformed one: the same text with its year replaced by a
        /// leap year in range parses.
        func temporal<T>(_ value: T?, _ reparse: (String) -> Bool) throws -> T {
            if let value { return value }
            if exceedsYearLimit(text.xmlWhitespaceTrimmed, reparse) {
                throw XDMError(.FODT0001, "the year of \"\(text)\" is past this implementation's limit (\(DateTimeLexer.maximumYearMagnitude))")
            }
            return try parsed(value, localName)
        }

        switch localName {
        case "dateTime":
            return [.atomic(.dateTime(try temporal(DateTimeLexer.parseDateTime(text)) {
                DateTimeLexer.parseDateTime($0) != nil }))]
        case "date":
            return [.atomic(.date(try temporal(DateTimeLexer.parseDate(text)) {
                DateTimeLexer.parseDate($0) != nil }))]
        case "time":
            return [.atomic(.time(try parsed(DateTimeLexer.parseTime(text), localName)))]
        case "dateTimeStamp":
            // XSD 1.1 Part 2 §3.4.28: an xs:dateTime whose timezone is
            // REQUIRED. Cast as a dateTime (by value from a date or a
            // dateTime, else by the lexical form), then the facet.
            guard case .atomic(let cast)? = try construct("dateTime", [.atomic(atom)], namespaces: namespaces).first,
                  case .dateTime(let value) = cast.primitive else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:dateTimeStamp")
            }
            guard value.timezone != nil else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:dateTimeStamp: it has no timezone")
            }
            return [.atomic(.derived(.dateTime(value), type: localName))]

        case "gYear", "gYearMonth", "gMonth", "gMonthDay", "gDay":
            let kind = XSDGregorian.Kind(rawValue: localName)!
            return [.atomic(.gregorian(try temporal(DateTimeLexer.parseGregorian(text, kind: kind)) {
                DateTimeLexer.parseGregorian($0, kind: kind) != nil }))]

        case "duration", "yearMonthDuration", "dayTimeDuration":
            let kind = XSDDuration.Kind(rawValue: localName)!
            if let value = DateTimeLexer.parseDuration(text, kind: kind) {
                return [.atomic(.duration(value))]
            }
            // Past the declared limit (months past Int64, F&O 3.1 §9.7.1)
            // is FODT0002: the same shape with every number made 1 parses.
            let shape = text.xmlWhitespaceTrimmed.replacingOccurrences(
                of: "[0-9]+", with: "1", options: .regularExpression)
            if DateTimeLexer.parseDuration(shape, kind: kind) != nil {
                throw XDMError(.FODT0002, "\"\(text)\" is past this implementation's duration limit")
            }
            return [.atomic(.duration(try parsed(nil as XSDDuration?, localName)))]

        // The trivial ones, included so a test that wraps an operand
        // in xs:string() or xs:integer() is not blocked on the whole
        // casting machinery.
        case "string":
            return [.atomic(.string(text))]
        case "untypedAtomic":
            return [.atomic(.untypedAtomic(text))]
        case "anyURI":
            // anyURI's whiteSpace facet is collapse.
            return [.atomic(.anyURI(text.xmlWhitespaceCollapsed))]
        case "boolean":
            switch text.xmlWhitespaceTrimmed {
            case "true", "1": return [.atomic(.boolean(true))]
            case "false", "0": return [.atomic(.boolean(false))]
            default: throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:boolean")
            }
        case "integer", "long", "int", "short", "byte",
             "nonNegativeInteger", "positiveInteger",
             "nonPositiveInteger", "negativeInteger",
             "unsignedLong", "unsignedInt", "unsignedShort", "unsignedByte":
            // A NUMBER casts by value, truncating toward zero (F&O
            // §19.1.2.3): xs:integer(0.375) is 0, not the FORG0001 of
            // parsing "0.375" as an integer's lexical form, which is
            // what this did until 2026-09-11 (a downstream stylesheet's
            // `xs:integer(map:get($day, .))` over a day number). NaN and the infinities have no integer:
            // FOCA0002. A boolean is 1 or 0 (§19.1.2.4).
            let value: BigInt
            if case .number(let n) = atom.primitive {
                switch n {
                case .integer(let i):
                    value = i
                case .decimal(let d):
                    guard let truncated = BigInt(decimal: (d.wholePartTowardZero as NSDecimalNumber).stringValue) else {
                        throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
                    }
                    value = truncated
                case .double, .float:
                    let d = n.asDoublePublic
                    guard d.isFinite else {
                        throw XDMError(ErrorCode("FOCA0002"),
                                       "\(atom.lexicalForm) cannot be cast to xs:\(localName)")
                    }
                    // The EXACT binary expansion past 2^63 too (David,
                    // 2026-10-28; QT4 xs-double-006/-007, xs-float-005/-006):
                    // 3.4028235E38 is 340282349999999991754788743781432688640,
                    // not the shortest round trip's 3402823500…0. Spelled by
                    // the package's own expansion, not printf's "%.0f",
                    // whose digits are each platform libc's (plan-0026 S3).
                    guard let truncated = BigInt(decimal: XSDNumber.exactDecimalString(d.rounded(.towardZero))) else {
                        throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
                    }
                    value = truncated
                }
            } else if case .boolean(let b) = atom.primitive {
                value = BigInt(b ? 1 : 0)
            } else {
                guard let parsed = BigInt(decimal: text.xmlWhitespaceTrimmed) else {
                    throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
                }
                value = parsed
            }
            // RANGE CHECK. Previously absent, so xs:byte(300) was
            // accepted — a constructor that does not enforce its own
            // type's range is not really constructing that type. Now
            // stated as BigInt bounds, so "unbounded" is expressible
            // and xs:integer is not silently clipped at 2^63.
            guard let bounds = integerBounds(localName) else {
                throw XDMError(.FORG0001, "no range declared for xs:\(localName)")
            }
            if let minimum = bounds.minimum, value < minimum {
                throw XDMError(.FORG0001, "\(value) is out of range for xs:\(localName)")
            }
            if let maximum = bounds.maximum, value > maximum {
                throw XDMError(.FORG0001, "\(value) is out of range for xs:\(localName)")
            }
            // ANNOTATED, so the value remembers what it was
            // constructed as. xs:integer is the base and needs no
            // annotation; everything else does.
            let integer = AtomicValue.number(.integer(value))
            return [.atomic(localName == "integer"
                            ? integer
                            : .derived(integer, type: localName))]

        // Derived string types: the type's whiteSpace facet first (XSD
        // 1.1 Part 2 §4.3.6 — `replace` for normalizedString, `collapse`
        // for the rest), then its lexical space (§3.4). Until 2026-10-18
        // this was a declared limit — annotated but not validated, so
        // `'' castable as xs:NCName` was true, and the RELAX NG port's XSD
        // library (which asks castable) accepted any string as an NCName
        // (spectest case 383). By scalar, not by Character: "\r\n" is one
        // Character, and was kept whole (plan-0019 S2).
        case "normalizedString", "token", "language",
             "NMTOKEN", "Name", "NCName", "ID", "IDREF", "ENTITY":
            let value = localName == "normalizedString"
                ? String(String.UnicodeScalarView(text.unicodeScalars.map {
                    $0 == "\t" || $0 == "\n" || $0 == "\r" ? " " : $0 }))
                : text.xmlWhitespaceCollapsed
            guard Self.inLexicalSpace(value, localName) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
            }
            return [.atomic(.derived(.string(value), type: localName))]

        // The built-in list types (F&O 3.1 §18.3). "The semantics are
        // equivalent to casting to the corresponding types from
        // xs:string": the lexical form is split as XSD's list variety
        // splits it (XSD 1.1 Part 2 §2.4.1.2 — space, tab, CR, LF; an empty token is
        // not an item), and each item is one atom of the item type.
        //
        // "All three of these types have the facet minLength = 1
        // meaning that there must always be at least one item in the
        // list" — so `xs:NMTOKENS('')` and `xs:NMTOKENS('  ')` are
        // FORG0001, while an empty SEQUENCE argument is still the empty
        // sequence (the guard above, shared with every constructor).
        case "NMTOKENS", "IDREFS", "ENTITIES":
            guard let itemType = listTypes[localName] else {
                throw XDMError(.XPST0017, "no constructor for xs:\(localName)")
            }
            let collapsed = text.xmlWhitespaceCollapsed
            let tokens = collapsed.isEmpty ? [] : collapsed.split(separator: " ")
            guard !tokens.isEmpty else {
                throw XDMError(.FORG0001,
                               "\"\(text)\" is not a valid xs:\(localName): the type has "
                               + "minLength 1, so the list needs at least one item")
            }
            guard tokens.allSatisfy({ Self.inLexicalSpace(String($0), itemType) }) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
            }
            return tokens.map { .atomic(.derived(.string(String($0)), type: itemType)) }
        case "decimal":
            // XSD 1.1 Part 2 §3.3.3: sign, digits, at most one point — and that
            // is ALL. INF, -INF and NaN are lexical forms of double
            // and float, never of decimal, but `Decimal(string:)`
            // accepts a good deal more than the type does and quietly
            // produced a value for xs:decimal("-INF").
            let trimmed = text.xmlWhitespaceTrimmed
            guard isDecimalLexicalForm(trimmed),
                  let value = Decimal(string: trimmed) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:decimal")
            }
            return [.atomic(.number(.decimal(value)))]
        case "double", "float":
            let trimmed = text.xmlWhitespaceTrimmed
            let value: Double
            switch trimmed {
            case "INF", "+INF": value = .infinity
            case "-INF": value = -.infinity
            case "NaN": value = .nan
            default:
                // XSD's floating-point lexical space is decimal digits
                // with an optional exponent; `Double(_:)` also takes
                // "inf", "nan", "infinity" and hexadecimal floats.
                guard isFloatingLexicalForm(trimmed), let parsed = Double(trimmed) else {
                    throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:\(localName)")
                }
                value = parsed
            }
            return [.atomic(.number(localName == "float" ? .float(Float(value)) : .double(value)))]

        case "hexBinary":
            guard let octets = XSDBinary.hexOctets(text) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:hexBinary")
            }
            return [.atomic(.derived(.string(XSDBinary.hexCanonical(octets)), type: localName))]
        case "base64Binary":
            guard let octets = XSDBinary.base64Octets(text) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:base64Binary")
            }
            return [.atomic(.derived(.string(XSDBinary.base64Canonical(octets)), type: localName))]

        case "QName":
            // A bare NCName takes the default element namespace (XPath
            // 3.1 §3.14.2: "using the statically known namespaces and
            // the default element/type namespace"). A PREFIXED name
            // needs the static namespace bindings — and §2.1.1
            // PREDECLARES fn, xs, math, map and array in every static
            // context, so those are resolvable without any in-scope
            // declaration. Refusing them wholesale (the previous
            // behaviour) turned xs:QName("fn:abs") into FORG0001, which
            // is wrong for precisely the prefixes the spec guarantees.
            //
            // Any OTHER prefix still cannot be resolved here, and that
            // remains an error rather than a guess. Each part must be an
            // NCName (FORG0001, as `xs:QName("an arbitrary string")`).
            let trimmed = text.xmlWhitespaceTrimmed
            guard !trimmed.isEmpty else {
                throw XDMError(.FORG0001, "an xs:QName cannot be empty")
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                guard XMLNameChars.isNCName(trimmed) else {
                    throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:QName")
                }
                return [.atomic(.qName(QName(namespaceURI: namespaces[""] ?? "",
                                             localName: trimmed)))]
            }
            let prefix = String(trimmed[trimmed.startIndex..<colon])
            let local = String(trimmed[trimmed.index(after: colon)...])
            guard XMLNameChars.isNCName(prefix), XMLNameChars.isNCName(local) else {
                throw XDMError(.FORG0001, "\"\(text)\" is not a valid xs:QName")
            }
            guard let namespaceURI = prefix.isEmpty ? nil : namespaces[prefix] ?? predeclaredNamespaces[prefix] else {
                throw XDMError(ErrorCode("FONS0004"),
                               "\"\(text)\" uses a prefix with no in-scope binding")
            }
            return [.atomic(.qName(QName(namespaceURI: namespaceURI,
                                         localName: local, prefix: prefix)))]

        default:
            throw XDMError(.XPST0017, "no constructor for xs:\(localName)")
        }
    }

    /// XSD 1.1 Part 2 §3.3.4–5, the finite lexical forms of double and
    /// float: `(\+|-)?([0-9]+(\.[0-9]*)?|\.[0-9]+)([Ee](\+|-)?[0-9]+)?`.
    static func isFloatingLexicalForm(_ text: String) -> Bool {
        var s = Substring(text)
        if s.first == "+" || s.first == "-" { s = s.dropFirst() }
        let mantissa = s.prefix(while: { $0 != "e" && $0 != "E" })
        let exponent = s.dropFirst(mantissa.count)
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, !parts.joined().isEmpty,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return false }
        if exponent.isEmpty { return true }
        var digits = exponent.dropFirst()
        if digits.first == "+" || digits.first == "-" { digits = digits.dropFirst() }
        return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Is TEXT a lexically valid form whose only fault is a year past
    /// the declared limit? Its year is replaced by 2000 (a leap year, so
    /// a 29 February survives) and REPARSE asked.
    static func exceedsYearLimit(_ text: String, _ reparse: (String) -> Bool) -> Bool {
        var body = Substring(text)
        let negative = body.first == "-"
        if negative { body = body.dropFirst() }
        let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
        guard digits.count > 9, digits.first != "0" else { return false }
        if digits.count == 10, let year = Int(digits), year <= DateTimeLexer.maximumYearMagnitude {
            return false
        }
        return reparse((negative ? "-" : "") + "2000" + body.dropFirst(digits.count))
    }

    /// The casts F&O 3.1 §19.1 decides by the source VALUE, or nil when
    /// the source is a string (or untypedAtomic) and the target's
    /// lexical rules apply, or the pair is not one of these.
    static func castByValue(_ atom: AtomicValue, to localName: String) throws -> AtomicValue? {
        let source = atom.primitive
        switch (source, localName) {
        // F&O 3.1 §19.1.5: a number is true unless it is zero or NaN.
        case (.number(let n), "boolean"):
            return .boolean(!(n.isZero || n.isNaN))
        // F&O 3.1 §19.1.2.2-4: true is 1, false 0.
        case (.boolean(let b), "double"): return .number(.double(b ? 1 : 0))
        case (.boolean(let b), "float"): return .number(.float(b ? 1 : 0))
        case (.boolean(let b), "decimal"): return .number(.decimal(b ? 1 : 0))
        // F&O 3.1 §19.1.2.3: to decimal by value. NaN and the infinities have no
        // decimal (FOCA0002); a double beyond Decimal's range is FOCA0001.
        case (.number(let n), "decimal"):
            switch n {
            case .decimal: return .number(n)
            case .integer(let i):
                guard let value = Decimal(string: i.description) else {
                    throw XDMError(ErrorCode("FOCA0001"), "\(i) is out of range for xs:decimal")
                }
                return .number(.decimal(value))
            case .double, .float:
                let d = n.asDoublePublic
                guard d.isFinite else {
                    throw XDMError(ErrorCode("FOCA0002"), "\(atom.lexicalForm) cannot be cast to xs:decimal")
                }
                // The decimal "numerically closest" to the value (F&O 3.1 §19.1.2.3)
                // within Decimal's 38 digits: the EXACT expansion, as the
                // CL engine's FLOAT-TO-EXACT-DECIMAL gives it (and Saxon),
                // cut to the digits Decimal holds. A float's fits whole,
                // so `$f cast as xs:decimal` is the same map key as $f.
                guard d.magnitude < 1e38 * 1e127,
                      let value = Decimal(string: XSDNumber.exactDecimalString(d)), value.isFinite else {
                    throw XDMError(ErrorCode("FOCA0001"), "\(atom.lexicalForm) is out of range for xs:decimal")
                }
                return .number(.decimal(value))
            }
        // F&O 3.1 §19.1.4: the date/time family by component.
        case (.dateTime(let v), "dateTime"): return .dateTime(v)
        case (.dateTime(let v), "date"): return .date(v.asDate)
        case (.dateTime(let v), "time"): return .time(v.asTime)
        case (.dateTime(let v), _) where XSDGregorian.Kind(rawValue: localName) != nil:
            return .gregorian(gregorian(localName, year: v.year, month: v.month, day: v.day, timezone: v.timezone))
        case (.date(let d), "dateTime"):
            return .dateTime(XSDDateTime(year: d.year, month: d.month, day: d.day,
                                         hour: 0, minute: 0, second: 0, timezone: d.timezone))
        case (.date(let d), _) where XSDGregorian.Kind(rawValue: localName) != nil:
            return .gregorian(gregorian(localName, year: d.year, month: d.month, day: d.day, timezone: d.timezone))
        // F&O 3.1 §19.1.3: a duration to either half keeps that half.
        case (.duration(let v), "duration"):
            return .duration(XSDDuration(kind: .duration, months: v.months, seconds: v.seconds))
        case (.duration(let v), "yearMonthDuration"):
            return .duration(XSDDuration(kind: .yearMonthDuration, months: v.months))
        case (.duration(let v), "dayTimeDuration"):
            return .duration(XSDDuration(kind: .dayTimeDuration, seconds: v.seconds))
        default:
            break
        }
        // F&O 3.1 §19.1.6: between the binary types, through the octets.
        if let octets = XSDBinary.octets(of: atom) {
            switch localName {
            case "hexBinary": return .derived(.string(XSDBinary.hexCanonical(octets)), type: localName)
            case "base64Binary": return .derived(.string(XSDBinary.base64Canonical(octets)), type: localName)
            default: break
            }
        }
        return nil
    }

    static func gregorian(_ localName: String, year: Int, month: Int, day: Int,
                          timezone: TimezoneOffset?) -> XSDGregorian {
        let kind = XSDGregorian.Kind(rawValue: localName)!
        switch kind {
        case .gYear: return XSDGregorian(kind: kind, year: year, timezone: timezone)
        case .gYearMonth: return XSDGregorian(kind: kind, year: year, month: month, timezone: timezone)
        case .gMonth: return XSDGregorian(kind: kind, month: month, timezone: timezone)
        case .gMonthDay: return XSDGregorian(kind: kind, month: month, day: day, timezone: timezone)
        case .gDay: return XSDGregorian(kind: kind, day: day, timezone: timezone)
        }
    }
}

extension Decimal {
    /// The integer part, truncated toward zero.
    var wholePartTowardZero: Decimal {
        self < 0 ? -((-self).wholePart) : wholePart
    }
}
