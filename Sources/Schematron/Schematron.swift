import Foundation
import XDM
import XPath
import XSLT

/// ISO Schematron, run as the CL engine runs it (`src/schematron/
/// schematron.lisp`): three stage stylesheets — include → expand →
/// compile — turn a schema into an XSLT stylesheet whose output is SVRL,
/// and that stylesheet is run over each instance. Everything Schematron
/// MEANS lives in the stylesheets (Resources/, verbatim from the engine);
/// this file only runs them, and turns any refusal along the way into one
/// `SchematronError` naming the stage.
///
///     let schema = try Schematron.compile(contentsOf: schemaURL)
///     let result = try schema.validate(contentsOf: documentURL)
///     result.report.isValid          // no failed assert, no successful report
///     result.report.findings         // each with its location, role, text
///     result.svrl                    // the SVRL document itself
///
/// A compiled `SchematronSchema` is immutable and may validate many
/// documents, on any thread; `SchematronCache` keeps one per schema.
public enum Schematron {

    /// Where `fn:doc` and `document()` get a document, by absolute URI:
    /// a schema's `sch:include`/`sch:extends`, and a pattern's
    /// `@documents` at validation time. THE ONE SEAM for loading —
    /// `fileLoader` unless the caller supplies their own (a bundle, an
    /// in-memory project).
    public typealias DocumentLoader = @Sendable (String) throws -> String

    /// Reads `file:` URIs: UTF-8, else Latin-1. Anything else is FODC0002.
    public static let fileLoader: DocumentLoader = { uri in
        guard let url = URL(string: uri), url.isFileURL else {
            throw XDMError(.FODC0002, "no document loader for \(uri)")
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            throw XDMError(.FODC0002, "\(uri) is not text")
        }
        return text
    }

    // MARK: compiling

    /// The schema at URL compiled under PHASE — `""` or `"#DEFAULT"` (the
    /// schema's defaultPhase, else #ALL), `"#ALL"`, or a phase id. The
    /// URL is the schema's base URI, which its includes resolve against.
    public static func compile(contentsOf url: URL, phase: String = "",
                               parameters: [String: XDMSequence] = [:],
                               documents: @escaping DocumentLoader = fileLoader) throws -> SchematronSchema {
        let schema = try refusing(as: .include) { try XMLLoader.load(contentsOf: url) }
        return try compile(document: schema, phase: phase, parameters: parameters, documents: documents)
    }

    /// The schema in DATA compiled under PHASE; BASEURI, when given, is
    /// what its includes resolve against.
    public static func compile(data: Data, baseURI: String? = nil, phase: String = "",
                               parameters: [String: XDMSequence] = [:],
                               documents: @escaping DocumentLoader = fileLoader) throws -> SchematronSchema {
        let schema = try refusing(as: .include) { try XMLLoader.load(data: data) }
        schema.documentURI = baseURI
        return try compile(document: schema, phase: phase, parameters: parameters, documents: documents)
    }

    /// A schema already loaded as a document node.
    public static func compile(document schema: TreeNode, phase: String = "",
                               parameters: [String: XDMSequence] = [:],
                               documents: @escaping DocumentLoader = fileLoader) throws -> SchematronSchema {
        let xsl = try stylesheet(for: schema, phase: phase, documents: documents)
        let generated = try refusing(as: .generated) { try StylesheetCompiler.compile(document: xsl) }
        return SchematronSchema(stylesheet: generated, parameters: parameters, documents: documents)
    }

    /// The XSLT stylesheet (a document node) SCHEMA compiles to under
    /// PHASE: the three stages, in order — for a caller who wants to see
    /// or keep the generated stylesheet.
    public static func stylesheet(for schema: TreeNode, phase: String = "",
                                  documents: @escaping DocumentLoader = fileLoader) throws -> TreeNode {
        let included = try run(.include, on: schema, documents: documents)
        let expanded = try run(.expand, on: included, documents: documents)
        return try run(.compile, on: expanded,
                       parameters: ["phase": [.atomic(.string(phase))]], documents: documents)
    }

    // MARK: the pipeline

    /// One carried stage over NODE.
    static func run(_ stage: SchematronStage, on node: any XDMNode,
                    parameters: [String: XDMSequence] = [:],
                    documents: @escaping DocumentLoader) throws -> TreeNode {
        let sheet = try Stages.shared.stylesheet(stage)
        return try refusing(as: stage) {
            try handOff(sheet, node, parameters: parameters, documents: documents)
        }
    }

    /// NODE through SHEET, serialized as its xsl:output says and
    /// reparsed: every stage hands the next an ordinary document, exactly
    /// as the CL driver's RUN-COMPILED does. THE STAGE BOUNDARY, in one
    /// place — passing the result tree on without the round trip is a
    /// change here and nowhere else (and would have to answer for the
    /// namespace fixup and whitespace the round trip now settles).
    static func handOff(_ sheet: Stylesheet, _ node: any XDMNode,
                        parameters: [String: XDMSequence],
                        documents: @escaping DocumentLoader) throws -> TreeNode {
        var transformer = Transformer(sheet)
        transformer.documents = documents
        let result = try transformer.run(on: node, parameters: parameters)
        return try XMLLoader.load(string: try Serializer.serialize(result, parameters: sheet.serialization))
    }

    /// BODY with any error it throws turned into a `SchematronError` of
    /// STAGE — one already naming a stage passes through.
    static func refusing<T>(as stage: SchematronStage, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as SchematronError {
            throw error
        } catch {
            throw SchematronError(stage: stage, message: String(describing: error))
        }
    }

    /// The three stage stylesheets, each compiled on first use and kept
    /// for the life of the process. A compiled stylesheet holds no
    /// per-run state (the run owns its caches), so one may serve any
    /// number of transforms at once.
    final class Stages: @unchecked Sendable {
        static let shared = Stages()
        private let lock = NSLock()
        private var compiled: [SchematronStage: Stylesheet] = [:]

        func stylesheet(_ stage: SchematronStage) throws -> Stylesheet {
            lock.lock(); defer { lock.unlock() }
            if let sheet = compiled[stage] { return sheet }
            let sheet = try Schematron.refusing(as: stage) { () -> Stylesheet in
                guard let url = SchematronStage.url(of: stage) else {
                    throw SchematronError(stage: stage, message: "no stylesheet resource for this stage")
                }
                return try StylesheetCompiler.compile(document: try XMLLoader.load(contentsOf: url),
                                                      baseURI: url.absoluteString)
            }
            compiled[stage] = sheet
            return sheet
        }
    }
}

/// A schema compiled: the generated stylesheet, ready to validate any
/// number of documents. Immutable — the stylesheet is never changed after
/// compilation and every run keeps its own state — hence Sendable.
public final class SchematronSchema: @unchecked Sendable {
    let stylesheet: Stylesheet
    /// Values for the schema's `sch:param`s given at compile time; a value
    /// passed to `validate` overrides one of the same name (2025, #34).
    public let parameters: [String: XDMSequence]
    let documents: Schematron.DocumentLoader

    init(stylesheet: Stylesheet, parameters: [String: XDMSequence],
         documents: @escaping Schematron.DocumentLoader) {
        self.stylesheet = stylesheet
        self.parameters = parameters
        self.documents = documents
    }

    /// The document at URL validated; the URL is its document URI, which
    /// SVRL's fired-rule/@document reports.
    public func validate(contentsOf url: URL,
                         parameters: [String: XDMSequence] = [:]) throws -> SchematronValidation {
        let document = try Schematron.refusing(as: .run) { try XMLLoader.load(contentsOf: url) }
        return try validate(document, parameters: parameters)
    }

    /// The document in DATA validated, with BASEURI as its document URI.
    public func validate(data: Data, baseURI: String? = nil,
                         parameters: [String: XDMSequence] = [:]) throws -> SchematronValidation {
        let document = try Schematron.refusing(as: .run) { try XMLLoader.load(data: data) }
        document.documentURI = baseURI
        return try validate(document, parameters: parameters)
    }

    /// A document (or any node) already loaded.
    public func validate(_ instance: any XDMNode,
                         parameters: [String: XDMSequence] = [:]) throws -> SchematronValidation {
        let supplied = self.parameters.merging(parameters) { _, given in given }
        let svrl = try Schematron.refusing(as: .run) {
            try Schematron.handOff(stylesheet, instance, parameters: supplied, documents: documents)
        }
        return SchematronValidation(svrl: svrl, report: SchematronReport(svrl: svrl))
    }
}

/// What one validation answers: the SVRL document, and the typed report
/// read from it.
public struct SchematronValidation {
    /// The SVRL report (ISO/IEC 19757-3 Annex D), as a document node.
    public let svrl: TreeNode
    public let report: SchematronReport
}

/// Compiled schemas kept by schema and phase, so a document validated
/// again does not compile its schema again. Thread-safe.
public final class SchematronCache: @unchecked Sendable {
    private struct Key: Hashable {
        let url: String
        let content: Data
        let phase: String
    }
    private let lock = NSLock()
    private var schemas: [Key: SchematronSchema] = [:]
    private let documents: Schematron.DocumentLoader

    public init(documents: @escaping Schematron.DocumentLoader = Schematron.fileLoader) {
        self.documents = documents
    }

    /// The schema at URL under PHASE, compiled on first request. The
    /// file's content is part of the key, so an edited schema compiles
    /// again (what it includes is not: `removeAll()` for that).
    public func schema(contentsOf url: URL, phase: String = "") throws -> SchematronSchema {
        let data = try Schematron.refusing(as: .include) { try Data(contentsOf: url) }
        let key = Key(url: url.absoluteString, content: data, phase: phase)
        lock.lock()
        if let schema = schemas[key] { lock.unlock(); return schema }
        lock.unlock()
        let schema = try Schematron.compile(data: data, baseURI: url.absoluteString, phase: phase,
                                            documents: documents)
        lock.lock(); defer { lock.unlock() }
        schemas[key] = schema
        return schema
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        schemas.removeAll()
    }
}
