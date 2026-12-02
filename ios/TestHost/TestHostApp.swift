// The test host (cl plan-0359): an iOS app with nothing in it, so the
// package's test bundles can run on a device. xcodebuild refuses
// tool-hosted test bundles on a device destination; each test target in
// ios/TestHost.xcodeproj names this app as its TEST_HOST. ios/README.md.
import SwiftUI

@main
struct TestHostApp: App {
    var body: some Scene {
        WindowGroup { EmptyView() }
    }
}
