import ChiakiModels
import DesignSystem
import Foundation
import Testing
@testable import ChiakiFeatures

@Test func onScreenTouchpadFollowsThePlatformDefaultForSavedSettingsWithoutIt() throws {
    let platformDefault = ControlsConfiguration.onScreenTouchpadDefault
    #expect(platformDefault == ScreenLayout.touchPlatform)
    #expect(ControlsConfiguration().onScreenTouchpad == platformDefault)
    var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ControlsConfiguration()))
        as? [String: Any] ?? [:]
    saved.removeValue(forKey: "onScreenTouchpad")
    let legacy = try JSONDecoder().decode(
        ControlsConfiguration.self,
        from: JSONSerialization.data(withJSONObject: saved)
    )
    #expect(legacy.onScreenTouchpad == platformDefault)
    var chosen = ControlsConfiguration()
    chosen.onScreenTouchpad = !platformDefault
    let decoded = try JSONDecoder().decode(ControlsConfiguration.self, from: JSONEncoder().encode(chosen))
    #expect(decoded.onScreenTouchpad == !platformDefault)
}

@MainActor @Test func aDisabledTouchpadIgnoresEveryWayOfShowingIt() {
    let touchpad = VirtualTouchpadModel(surface: .ps5, logger: .disabled, enabled: false)
    touchpad.toggle()
    touchpad.reveal()
    touchpad.pin()
    #expect(!touchpad.pad.isShown)
}

@MainActor @Test func disablingTheTouchpadHidesItAndEnablingItLetsItShowAgain() {
    let touchpad = VirtualTouchpadModel(surface: .ps5, logger: .disabled)
    touchpad.pin()
    #expect(touchpad.pad.isShown)
    touchpad.enable(false)
    #expect(!touchpad.pad.isShown)
    touchpad.toggle()
    #expect(!touchpad.pad.isShown)
    touchpad.enable(true)
    touchpad.toggle()
    #expect(touchpad.pad.isShown)
}

@Test func tapsClickAutomaticallyByDefaultIncludingSavedSettingsWithoutTheChoice() throws {
    #expect(ControlsConfiguration().touchpadTapClicks == .automatic)
    var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ControlsConfiguration()))
        as? [String: Any] ?? [:]
    saved.removeValue(forKey: "touchpadTapClicks")
    saved.removeValue(forKey: "touchpadTapClicksMode")
    let legacy = try JSONDecoder().decode(
        ControlsConfiguration.self,
        from: JSONSerialization.data(withJSONObject: saved)
    )
    #expect(legacy.touchpadTapClicks == .automatic)
}

@Test func tapToClickKeepsEachChoiceAndTheOnOrOffOlderVersionsRead() throws {
    for choice in TouchpadTapClicks.allCases {
        var chosen = ControlsConfiguration()
        chosen.touchpadTapClicks = choice
        let data = try JSONEncoder().encode(chosen)
        #expect(try JSONDecoder().decode(ControlsConfiguration.self, from: data).touchpadTapClicks == choice)
        let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        #expect(saved["touchpadTapClicks"] as? Bool == (choice != .off))
    }
    var older = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ControlsConfiguration()))
        as? [String: Any] ?? [:]
    older.removeValue(forKey: "touchpadTapClicksMode")
    older["touchpadTapClicks"] = false
    let decoded = try JSONDecoder().decode(
        ControlsConfiguration.self,
        from: JSONSerialization.data(withJSONObject: older)
    )
    #expect(decoded.touchpadTapClicks == .off)
}

@MainActor @Test func aTouchpadWithoutClicksOnlyTouchesOnATap() {
    let touchpad = VirtualTouchpadModel(surface: .ps5, logger: .disabled)
    touchpad.pin()
    touchpad.allowClicks(false)
    touchpad.pointer(x: 0.5, y: 0.5)
    touchpad.release()
    #expect(!touchpad.pad.output.clicked)
    #expect(touchpad.pad.gesture == .idle)
}
