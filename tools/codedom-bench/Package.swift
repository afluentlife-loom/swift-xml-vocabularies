// swift-tools-version: 5.9
import PackageDescription

/// A SEPARATE package, as Benchmarks/ is: release-mode timings of the
/// CodeDOM reader over a directory of Lisp source, with nothing added to
/// the main package's graph.
///
///   swift run -c release --package-path tools/codedom-bench codedom-bench ROOT [ORACLE-DIR]
let package = Package(
    name: "codedom-bench",
    platforms: [.macOS(.v13)],
    // named, because identity is otherwise the DIRECTORY name, and a
    // worktree is not called swift-xml-vocabularies
    dependencies: [.package(name: "swift-xml-vocabularies", path: "../..")],
    targets: [
        .executableTarget(name: "codedom-bench", dependencies: [
            .product(name: "CodeDOM", package: "swift-xml-vocabularies"),
            .product(name: "XPath", package: "swift-xml-vocabularies"),
        ]),
    ]
)
