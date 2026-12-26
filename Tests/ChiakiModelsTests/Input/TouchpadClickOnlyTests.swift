import ChiakiModels
import Foundation
import Testing

@Test func touchpadClickOnlyMatchesGTAVIByEitherNameButNotGTAV() {
    #expect(TouchpadClickOnlyGame.matches("Grand Theft Auto VI"))
    #expect(TouchpadClickOnlyGame.matches("GTA VI"))
    #expect(TouchpadClickOnlyGame.matches("grand theft auto vi™"))
    #expect(!TouchpadClickOnlyGame.matches("Grand Theft Auto V"))
    #expect(!TouchpadClickOnlyGame.matches("GTA V"))
    #expect(!TouchpadClickOnlyGame.matches("GTA VII"))
}

@Test func touchpadClickOnlyIsOffAndUnofferedUntilSaved() throws {
    var configuration = ControlsConfiguration()
    #expect(!configuration.touchpadClickOnly)
    #expect(!configuration.touchpadClickOnlyOffered)
    configuration.touchpadClickOnly = true
    configuration.touchpadClickOnlyOffered = true
    let saved = try JSONDecoder().decode(
        ControlsConfiguration.self,
        from: JSONEncoder().encode(configuration)
    )
    #expect(saved.touchpadClickOnly)
    #expect(saved.touchpadClickOnlyOffered)
}

@Test func touchpadClickOnlyIsOfferedOnceForGTAVIWhileOff() {
    var configuration = ControlsConfiguration()
    #expect(TouchpadClickOnlyGame.offers(configuration, launched: "Grand Theft Auto VI", mostRecent: nil))
    #expect(TouchpadClickOnlyGame.offers(configuration, launched: nil, mostRecent: "GTA VI"))
    #expect(!TouchpadClickOnlyGame.offers(configuration, launched: "Astro Bot", mostRecent: "GTA VI"))
    #expect(!TouchpadClickOnlyGame.offers(configuration, launched: nil, mostRecent: "Grand Theft Auto V"))
    #expect(!TouchpadClickOnlyGame.offers(configuration, launched: nil, mostRecent: nil))
    configuration.touchpadClickOnlyOffered = true
    #expect(!TouchpadClickOnlyGame.offers(configuration, launched: "GTA VI", mostRecent: nil))
    configuration.touchpadClickOnlyOffered = false
    configuration.touchpadClickOnly = true
    #expect(!TouchpadClickOnlyGame.offers(configuration, launched: "GTA VI", mostRecent: nil))
}

@Test func theScreenClicksAutomaticallyOnlyWithoutAControllerClick() {
    #expect(TouchpadTapClicks.automatic.clicks(controllerClicks: false))
    #expect(!TouchpadTapClicks.automatic.clicks(controllerClicks: true))
    #expect(TouchpadTapClicks.always.clicks(controllerClicks: true))
    #expect(!TouchpadTapClicks.off.clicks(controllerClicks: false))
}

@Test func aControllerHasOnlyTheButtonsItReportsOrAllWhenNotKnown() {
    let backAndStart = ControllerDevice(
        id: 1, preferenceKey: "pad", name: "Pad", transport: "USB", individual: true, rumble: false,
        lights: false, motion: false, touchpad: false, buttons: (1 << 4) | (1 << 6)
    )
    #expect(backAndStart.has(button: 4))
    #expect(!backAndStart.has(button: 15))
    #expect(!backAndStart.has(button: 40))
    let unknown = ControllerDevice(
        id: 2, preferenceKey: "other", name: "Other", transport: "USB", individual: true, rumble: false,
        lights: false, motion: false, touchpad: false
    )
    #expect(unknown.has(button: 15))
}
