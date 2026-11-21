import ChiakiModels
import Foundation
import Testing

@Test func aConsoleWithoutAChoiceStreamsWithTheAutomaticVersion() throws {
    let console = try #require(HardwareID(hex: "aabbccddeeff"))
    #expect(ConsoleTakionVersions().version(for: console) == ConsoleTakionVersions.automatic)
}

@Test func aChosenVersionIsKeptPerConsoleWhateverTheHexCase() throws {
    let den = try #require(HardwareID(hex: "aabbccddeeff"))
    let lounge = try #require(HardwareID(hex: "112233445566"))
    let versions = ConsoleTakionVersions().setting(15, forHex: "aabbccddeeff")
    #expect(versions.version(for: den) == 15)
    #expect(versions.version(forHex: "AABBCCDDEEFF") == 15)
    #expect(versions.version(for: lounge) == ConsoleTakionVersions.automatic)
}

@Test func automaticOrAnUnofferedVersionRemovesTheConsole() {
    let versions = ConsoleTakionVersions().setting(19, forHex: "aabbccddeeff")
    #expect(versions.setting(ConsoleTakionVersions.automatic, forHex: "AABBCCDDEEFF").versions.isEmpty)
    #expect(versions.setting(23, forHex: "aabbccddeeff").versions.isEmpty)
}

@Test func storedChoicesDropUnofferedVersionsAndFoldKeysToUpperCase() throws {
    let stored = ConsoleTakionVersions(versions: ["aabbccddeeff": 20, "112233445566": 9, "665544332211": 0])
    let saved = try SettingKeys.consoleTakion.validate(stored)
    #expect(saved.versions == ["AABBCCDDEEFF": 20])
}

@Test func theEditorOffersTwelveFifteenNineteenAndTwenty() {
    #expect(ConsoleTakionVersions.choices == [12, 15, 19, 20])
}
