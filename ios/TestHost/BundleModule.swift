// `Bundle.module' for a test target of ios/TestHost.xcodeproj (cl
// plan-0359). SwiftPM synthesises it for a package test target, naming the
// target's resource bundle; Xcode does not for a project target. Here the
// resources Package.swift declares are copied into the test bundle itself,
// so the test bundle is the module's bundle. Compiled into every test
// target of the project, never into the package.
import Foundation

private final class TestBundleMarker {}

extension Bundle {
    static var module: Bundle { Bundle(for: TestBundleMarker.self) }
}
