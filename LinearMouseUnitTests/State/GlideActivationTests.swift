// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Defaults
@testable import LinearMouse
import XCTest

final class GlideActivationTests: XCTestCase {
    private typealias Glide = Scheme.Scrolling.Glide

    private static let mouse = DeviceMatcher(category: .mouse)
    private static let app = "com.example.editor"

    private var wasEnabled = true

    // A running Debug build shares these defaults, so the tests never turn the
    // main switch off in them.
    override func setUp() {
        super.setUp()
        wasEnabled = Defaults[.glideEnabled]
        Defaults[.glideEnabled] = true
    }

    override func tearDown() {
        Defaults[.glideEnabled] = wasEnabled
        ConfigurationState.shared.configuration = .init()
        super.tearDown()
    }

    private func scheme(app: String? = nil, _ glide: Glide) -> Scheme {
        Scheme(if: [.init(device: Self.mouse, app: app)], scrolling: .init(glide: glide))
    }

    private func use(_ schemes: [Scheme]) {
        ConfigurationState.shared.configuration = .init(schemes: schemes)
    }

    private var configuration: Configuration {
        ConfigurationState.shared.configuration
    }

    /// What `GlideEventTap` asks before it smooths a wheel event.
    private func glides(inApp app: String? = nil) -> Bool {
        configuration.matchScheme(withDeviceMatcher: Self.mouse, withApp: app).scrolling.glide.isEnabled
    }

    // MARK: - What the settings say

    func testSettingsWithoutGlideAreUnset() throws {
        XCTAssertEqual(Configuration().glideActivation, .unset)

        // A LinearMouse file, such as one copied over Glide's.
        let copied = try Configuration.load(from: """
        {"schemes":[{
            "if":{"device":{"vendorID":"0x3434","productID":"0xd031","category":"mouse"}},
            "scrolling":{"reverse":{"vertical":true}}
        }]}
        """)
        XCTAssertEqual(copied.glideActivation, .unset)
    }

    func testGlideSettingsWithoutEnabledAreUnset() {
        XCTAssertEqual(Configuration(schemes: [scheme(.init(speed: 3))]).glideActivation, .unset)
    }

    func testActivationFollowsTheSchemes() {
        let on = scheme(.init(enabled: true))
        let off = scheme(.init(enabled: false))
        let appOn = scheme(app: Self.app, .init(enabled: true))
        let appOff = scheme(app: Self.app, .init(enabled: false))

        XCTAssertEqual(Configuration(schemes: [on]).glideActivation, .everywhere)
        XCTAssertEqual(Configuration(schemes: [on, appOff]).glideActivation, .everywhere)
        XCTAssertEqual(Configuration(schemes: [appOn]).glideActivation, .somewhere)
        XCTAssertEqual(Configuration(schemes: [off, appOn]).glideActivation, .somewhere)
        XCTAssertEqual(Configuration(schemes: [off]).glideActivation, .off)
        XCTAssertEqual(Configuration(schemes: [appOff]).glideActivation, .unset)
        XCTAssertEqual(
            Configuration(schemes: [Scheme(scrolling: .init(glide: .init(enabled: true)))]).glideActivation,
            .everywhere
        )
    }

    // MARK: - Status

    func testStatusIsActiveOnlyWhenSomethingGlides() {
        func status(_ activation: Configuration.GlideActivation, enabled: Bool = true, problem: String? = nil)
            -> GlideHealth.Status {
            GlideHealth.status(enabled: enabled, activation: activation, problem: problem)
        }

        XCTAssertEqual(status(.everywhere), .active)
        XCTAssertEqual(status(.somewhere), .partlyActive)
        XCTAssertEqual(status(.off), .offInSettings)
        XCTAssertEqual(status(.unset), .missingFromSettings)
        XCTAssertEqual(status(.everywhere, enabled: false), .off)
        XCTAssertEqual(status(.unset, enabled: false), .off)
        XCTAssertEqual(status(.everywhere, problem: "Broken."), .degraded("Broken."))
        XCTAssertEqual(status(.somewhere, problem: "Broken."), .degraded("Broken."))
        // Nothing would glide even without the problem.
        XCTAssertEqual(status(.unset, problem: "Broken."), .missingFromSettings)
        XCTAssertEqual(status(.off, problem: "Broken."), .offInSettings)
    }

    // MARK: - The "Enable Glide" switch

    func testSwitchIsOffWhileSettingsDoNotMentionGlide() {
        use([])
        XCTAssertFalse(GlideState.shared.isOn)
        XCTAssertFalse(glides())
    }

    func testTurningOnAddsTheMissingEntry() {
        let device = DeviceMatcher(vendorID: 0x3434, productID: 0xD031, category: [.mouse])
        let reversed = Scheme(
            if: [.init(device: device)],
            scrolling: .init(reverse: .init(vertical: true))
        )
        use([reversed])

        GlideState.shared.isOn = true

        XCTAssertTrue(GlideState.shared.isOn)
        XCTAssertTrue(glides())
        XCTAssertEqual(configuration.glideActivation, .everywhere)
        XCTAssertEqual(configuration.schemes.count, 2)
        XCTAssertEqual(configuration.schemes.last, reversed)
    }

    func testTurningOnKeepsOtherGlideSettings() {
        use([scheme(.init(speed: 3, reverse: true))])

        GlideState.shared.isOn = true

        XCTAssertEqual(configuration.schemes, [scheme(.init(enabled: true, speed: 3, reverse: true))])
    }

    func testTurningOnKeepsAppExclusions() {
        use([scheme(app: Self.app, .init(enabled: false))])

        GlideState.shared.isOn = true

        XCTAssertTrue(glides())
        XCTAssertFalse(glides(inApp: Self.app))
    }

    func testChoosingAFreeSpinModeAddsTheMissingEntry() {
        use([scheme(app: Self.app, .init(enabled: false))])

        GlideState.shared.freeSpin = .automatic

        XCTAssertTrue(GlideState.shared.isOn)
        XCTAssertEqual(configuration.glideActivation, .everywhere)
        XCTAssertEqual(GlideState.shared.freeSpin, .automatic)
        XCTAssertFalse(glides(inApp: Self.app))
    }

    func testTurningOnKeepsAnExplicitOff() {
        for schemes in [
            [scheme(.init(enabled: false))],
            [scheme(.init(enabled: false)), scheme(app: Self.app, .init(enabled: true))],
            [Scheme(scrolling: .init(glide: .init(enabled: false)))]
        ] {
            use(schemes)

            GlideState.shared.isOn = true

            XCTAssertTrue(GlideState.shared.isOn)
            XCTAssertEqual(configuration.schemes, schemes)
        }
    }

    func testSwitchIsOffWhileTheMainSwitchIsOff() {
        use([scheme(.init(enabled: true))])
        XCTAssertTrue(GlideState.shared.isOn)

        // Overrides the stored value in this process only.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain(
            arguments.merging([Defaults.Keys.glideEnabled.name: false]) { $1 },
            forName: UserDefaults.argumentDomain
        )

        XCTAssertFalse(GlideState.shared.isOn)
    }

    func testDeletingAllMiceSettingsTurnsTheSwitchOff() {
        use([scheme(.init(enabled: true, speed: 2, reverse: false))])
        XCTAssertTrue(GlideState.shared.isOn)

        SchemeState.shared.deleteMatchingSchemes(for: Self.mouse, forApp: nil, forDisplay: nil)

        XCTAssertEqual(configuration.glideActivation, .unset)
        XCTAssertFalse(GlideState.shared.isOn)
    }
}
