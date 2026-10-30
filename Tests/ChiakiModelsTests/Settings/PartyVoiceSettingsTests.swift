import ChiakiModels
import Foundation
import Testing

@Test func partyVoiceSettingsShowTheIPAddressByDefaultAndKeepAMissingFlagSafe() throws {
    #expect(!PartyVoiceSettings().hidesIPAddress)
    #expect(SettingKeys.partyVoice.defaultValue == PartyVoiceSettings())
    #expect(SettingKeys.partyVoice.name == "party.voice.v1")
    let hidden = PartyVoiceSettings(hidesIPAddress: true)
    #expect(try JSONDecoder().decode(PartyVoiceSettings.self, from: JSONEncoder().encode(hidden)) == hidden)
    let empty = try JSONDecoder().decode(PartyVoiceSettings.self, from: Data("{}".utf8))
    #expect(empty == PartyVoiceSettings())
}
