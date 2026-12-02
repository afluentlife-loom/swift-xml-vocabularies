# The test suite on iPadOS

The libraries (XDM, XDMGenerated, XPath, XSLT, XQuery, XQueryParser, RelaxNG,
Schematron, CodeDOM and SwiftSyntaxDOM) build for iPadOS unchanged, and the
XCTest suite runs on an iPad: `ios/test-on-ipad.sh` runs it on a real iPad, on
an iPad simulator, or on the simulator with the source tree out of reach (the
*device model*). Measured on an iPad simulator in cl-xml-vocabularies plan-0238.

## Once, on a real iPad

Workers never enter credentials, so these steps are yours.

1. **Xcode signs in.** Xcode > Settings > Accounts: add the Apple ID of the team
   that will sign the test runner. A free personal team works. It can sign a
   development build for your own devices, and its profiles last seven days.
2. **Name the team.** Its Team ID is the ten characters shown beside the team in
   Xcode > Settings > Accounts, or under Membership at developer.apple.com.
   Put it in `ios/local.env`, which git ignores:

   ```sh
   DEVELOPMENT_TEAM=ABCDE12345
   ```

   Or export `IPADOS_TEAM` instead.
3. **Connect the iPad.** Use a cable the first time. Unlock the iPad and answer
   *Trust This Computer*. Xcode then copies its symbols, which takes a few
   minutes the first time (Window > Devices and Simulators shows progress).
4. **Developer Mode.** On the iPad: Settings > Privacy & Security > Developer
   Mode, on. The setting appears only after Xcode has seen the device (step 3).
   The iPad restarts. Unlock it and confirm *Turn On*.
5. **The first run.** If iPadOS refuses to launch the test runner, open
   Settings > General > VPN & Device Management on the iPad and trust your
   developer certificate. Then run the suite again.

## Then, each time

```sh
ios/test-on-ipad.sh device
```

This picks the first connected iPad, or the one whose identifier is in
`IPAD_ID` (see `xcrun xctrace list devices`). xcodebuild then builds and signs
the test host app (see *The host app* below) with `-allowProvisioningUpdates`,
installs it, and runs every test target inside it. The result bundle is in
`.build/ios/`: open it in Xcode, or read it with `xcrun xcresulttool get
test-results tests --path …`. The exit status is xcodebuild's.

The script has four other modes, which need no device and no signing:

```sh
ios/test-on-ipad.sh simulator     # an iPad simulator; created on first use
ios/test-on-ipad.sh model         # the simulator, with Tests/, Sources/ and tools/ moved away
ios/test-on-ipad.sh hosted        # the simulator, through the host app, as device mode builds it
ios/test-on-ipad.sh device-build  # device mode's build for any iPad, signing off
```

`simulator` and `model` run the package's own scheme, as before the host app
existed. `hosted` and `device-build` are the checks on the host app that need no
iPad: `hosted` runs the same tests as `simulator`, by name, with the same
results, and `device-build` builds what device mode installs, without signing.

The simulator is created on the newest installed iOS runtime that lists an iPad
Pro. On this Mac (Xcode 27.1) that is iOS 27.0: the iOS 27.1 runtime lists one
device type, the iPhone Duo. Nothing is downloaded. If no runtime has an iPad,
the script stops and names the step: Xcode > Settings > Components.

## The host app

On a real iPad, xcodebuild will not run the package's own test bundles:

```
Cannot test target "XSLTTests" on "…'s iPad": Tool-hosted testing is
unavailable on device destinations. Select a host application for the test
target, or use a simulator destination instead.
```

A SwiftPM test target has no host app. On macOS and on a simulator, its bundle
runs in the `xctest` tool. A device runs test bundles only inside an app.
Package.swift cannot name one, so device mode uses an Xcode project instead,
`ios/TestHost.xcodeproj` (cl plan-0359). It is written by hand: no generator,
and no new tool or dependency.

- **TestHost** is the app. It has one source file, `TestHost/TestHostApp.swift`,
  and shows an empty window. It exists so the tests have a process to run in.
- **The ten test targets** have the package's names (CodeDOMTests,
  FunctionSpaceTests, RelaxNGTests, SchematronTests, SwiftSyntaxDOMTests,
  XDMGeneratedTests, XDMTests, XPathTests, XQueryParserTests, XSLTTests), so a
  test has the same identifier in either result bundle. `TEST_HOST` and
  `BUNDLE_LOADER` in `TestHost/HostedTests.xcconfig` make each one app-hosted.
- **Their sources** are the package's own `Tests/NAME` folders, as
  file-system-synchronized groups. A test file added to the package is in the
  project without any edit to the project.
- **Their resources** are what Package.swift declares. Files directly under
  `Tests/NAME/Resources` are copied into the bundle. Each folder that
  Package.swift `.copy`s is an *explicit folder* in the project, copied whole.
  Each file that Package.swift `exclude`s is a membership exception in the
  project (the large exports under XPathTests and XQueryParserTests). **When
  Package.swift's test resources change, change the project to match.**
- **The libraries** come from the package, referenced locally (`..`), as its
  library products. XDMGenerated is not a product, but XPath's product carries
  it, and Xcode builds every module of the package into one products
  directory, so `import XDMGenerated` and `@testable import` both work. The
  project resolves packages through `Package.resolved` at the package root.
  `TestHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`
  is a symlink to it.
- **`TestHost/BundleModule.swift`** is compiled into every test target. SwiftPM
  generates `Bundle.module` for a package test target, but Xcode does not
  generate it for a project target. Here, `Bundle.module` is the test bundle
  itself, which holds the copied resources.

The test bundles target iOS 17, the minimum for XCTest itself. The libraries
keep the package's iOS 16.

The app's bundle identifier is `org.swift-xml-vocabularies.TestHost`, and the
test bundles' identifiers follow the same pattern. A free personal team must
register an identifier that is unique to it. If Xcode reports that the
identifier is taken, put another prefix in `ios/local.env`:

```sh
TEST_HOST_BUNDLE_PREFIX=com.example.yourname
```

On the simulator, after an app-hosted run, xcodebuild tried to collect
diagnostics. It waited 600 s and timed out, in both runs of cl plan-0359. The
package's own runs never did this. `hosted` mode passes
`-collect-test-diagnostics never`. Device mode does not, because this has not
been measured on a device. If a device run stalls for ten minutes after its
last test, pass the option yourself:

```sh
ios/test-on-ipad.sh device -collect-test-diagnostics never
```

## What does not run on an iPad, and why

A simulator test process reads the Mac's disk, but an iPad cannot. So a green
simulator run says nothing about a test that reads the package's source tree by
`#filePath`. The `model` mode is the check on that: the test bundle is built
from a copy of the package, and the copy's `Tests/`, `Sources/` and `tools/` are
moved away before the run. Only what is inside the bundle is left.

Every test that cannot run on iPadOS is skipped under `#if os(iOS)` with its
reason. The skip text starts `iPadOS:`, so the skips can be listed from any
result bundle. There are three kinds:

- **A host process.** Foundation has no `Process` on iOS. These are the
  coupling check (`tools/coupling-check.sh`), the Unicode table generator
  (`tools/unicode-tables.py`) and the Unicode dependency extractor
  (`tools/unicode-dependencies.py`).
- **A source check.** These tests scan the package's own `Sources/` or
  `tools/`: generated files against their generators, door and ownership scans,
  and the Swift reader's round trip over the package's sources. They check
  source, not behaviour, so a source check gives the same answer on every
  platform, and the macOS run is the one that counts.
- **A corpus outside the bundle.** These are the exports read from the source
  tree by path: `Tests/qt4-universe.json`, the 21 MB QT3 XQuery export, the
  XQueryParser oracles, and the frozen-export manifest. They are too large to
  copy into a bundle, or they live outside every test target's directory. The
  macOS run reads them. On the simulator, `simulator` mode reads them too,
  because there the host's disk is reachable.

Everything else runs on the iPad, from the test bundles' own resources. Small
fixtures that a device needs are bundled through a symlink, so a fixture is never
a second copy that someone has to keep up to date. These are
`tools/unicode-dependencies.tsv` (the W3C survey reads it on every case),
FunctionSpace's corpora and baseline, and the XQuery sample. The scene frame
cells (`XSLTTests/SceneFrameTests`) also run on the iPad. They take the golden
frames of the ui-scene contract, parse them with XDM and serialize them back,
and the result must match byte for byte.

A helper in each affected test target does the skipping:
`SourceTree.require(url, what)`. In FunctionSpaceTests the helper lives in
`Manifest.swift`, because every other `.swift` file in that target is a law
file and must carry a `LAW-STATUS` line.

### Measured (cl plan-0238, the development Mac, Xcode 27.1, an iPad Pro 13-inch simulator on iOS 27.0)

| | macOS (`swift test`) | iPad simulator | device model |
|---|---|---|---|
| tests | 1589 | 1589 | 1589 |
| passed | 1493 | 1485 + 1 expected failure | 1463 + 1 expected failure |
| skipped | 96 | 103 (96 + 7 `iPadOS:`) | 125 (96 + 29 `iPadOS:`) |
| failed | 0 | 0 | 0 |
| cold build for testing | 53 s (`swift build` 36 s, then the tests 18 s) | 29–33 s | 30–33 s |
| the suite | 758 s | 721 s | about 390 s |

macOS counts the expected failure (`LifetimeProbe`) as passed. The three
conformance bands are the QT3 XPath universe, the QT3 XQuery cases and the QT4
universe. Their per-case records (`QT3_OUTCOMES`, which reaches the simulator as
`TEST_RUNNER_QT3_OUTCOMES`) are byte-identical on macOS and the simulator.

### Measured through the host app (cl plan-0359, the same Mac and simulator)

The package had 1613 tests at the time. The `hosted` run and the `simulator`
run gave the same 1613 tests, by name, with the same result for each: 1509
passed, 1 expected failure, 103 skipped, 0 failed. They wrote the same three
band records, byte for byte. Test time was 697 s for `hosted` and 720 s for
`simulator`. Each build for testing took 22–24 s. `device-build` builds all
ten bundles, hosted, with no warnings, in 24–27 s.

## Concurrency

The concurrent tests (`ConcurrentReadTests`, `ConcurrentTransformTests`) run on
iPadOS unchanged and pass.
