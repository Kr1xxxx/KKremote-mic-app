import Foundation
import Testing
@testable import RemoteMic

@Suite("Custom application launch plan")
struct CustomApplicationLaunchPlanTests {
    private static func profile() -> CustomApplicationProfile {
        CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app"
        )
    }

    @Test func installedApplicationResolvesToOpen() {
        let url = URL(fileURLWithPath: "/Applications/Example Agent.app")
        #expect(CustomApplicationLaunchPlan.resolve(
            profile: Self.profile(),
            applicationURL: url
        ) == .open)
    }

    @Test func missingProfileOrApplicationRemainsUnavailable() {
        let url = URL(fileURLWithPath: "/Applications/Example Agent.app")
        #expect(CustomApplicationLaunchPlan.resolve(
            profile: nil,
            applicationURL: url
        ) == .unavailable)
        #expect(CustomApplicationLaunchPlan.resolve(
            profile: Self.profile(),
            applicationURL: nil
        ) == .unavailable)
    }

    @Test func customApplicationOpensThroughKeyboardInjector() {
        let profile = Self.profile()
        var opened = 0

        let handled = KeyboardInjector.send(
            .openCustomApplication,
            applicationProfile: profile,
            frontmostApplication: { ("com.example.frontmost", 99) },
            customApplicationURL: { _ in
                URL(fileURLWithPath: "/Applications/Example Agent.app")
            },
            customApplicationOpener: { _, _, completion in
                opened += 1
                completion(4_242, nil)
            }
        )

        #expect(handled)
        #expect(opened == 1)
    }
}
