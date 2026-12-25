import Foundation
import Testing
@testable import ChiakiModels

@Test func frameTimingDefaultsToNoVSyncAndNoPacing() throws {
    let settings = PictureSettings()
    #expect(!settings.vsync)
    #expect(!settings.framePacing)
    let decoded = try JSONDecoder().decode(PictureSettings.self, from: Data("{}".utf8))
    #expect(!decoded.vsync)
    #expect(!decoded.framePacing)
}

@Test func frameTimingSettingsSurviveSaving() throws {
    var settings = PictureSettings()
    settings.vsync = true
    settings.framePacing = true
    let decoded = try JSONDecoder().decode(PictureSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded.vsync)
    #expect(decoded.framePacing)
}

@Test func framesAreShownOnArrivalUnlessPaced() {
    var settings = PictureSettings()
    #if os(macOS)
        #expect(settings.presentationTiming == .immediate)
        settings.framePacing = true
        #expect(settings.presentationTiming == .immediate)
        settings.vsync = true
        #expect(settings.presentationTiming == .paced)
        settings.framePacing = false
        #expect(settings.presentationTiming == .synced)
    #else
        #expect(settings.presentationTiming == .synced)
        settings.framePacing = true
        #expect(settings.presentationTiming == .paced)
    #endif
}

@Test func cloudFrameTimingDefaultsAndSurvivesSaving() throws {
    let decoded = try JSONDecoder().decode(CloudPictureSettings.self, from: Data("{}".utf8))
    #expect(!decoded.vsync)
    #expect(!decoded.framePacing)
    var settings = CloudPictureSettings()
    settings.vsync = true
    settings.framePacing = true
    let saved = try JSONDecoder().decode(CloudPictureSettings.self, from: JSONEncoder().encode(settings))
    #expect(saved.vsync)
    #expect(saved.framePacing)
    #expect(saved.presentationTiming == .paced)
}
