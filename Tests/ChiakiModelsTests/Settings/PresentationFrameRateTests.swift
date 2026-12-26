import Foundation
import Testing
@testable import ChiakiModels

@Test func generatedFramesAreOfferedAtWholeMultiplesTheScreenShowsEvenly() {
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 120) == [60, 120])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 120) == [120])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 60) == [60])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 60).isEmpty)
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 90) == [90])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 180) == [60, 90])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 240) == [120, 240])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 180) == [180])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 240) == [60, 120])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 144).isEmpty)
}

@Test func aScreenThatReportsARefreshShortStillShowsItsRates() {
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 60, displayMaximum: 119) == [120])
    #expect(PresentationFrameRate.generatedRates(sourceFPS: 30, displayMaximum: 59) == [60])
}

@Test func theChosenRateFallsBackToTheFastestTheScreenShowsBelowIt() {
    #expect(PresentationFrameRate.generatedRate(choice: nil, sourceFPS: 30, displayMaximum: 120) == 120)
    #expect(PresentationFrameRate.generatedRate(choice: 60, sourceFPS: 30, displayMaximum: 120) == 60)
    #expect(PresentationFrameRate.generatedRate(choice: 240, sourceFPS: 60, displayMaximum: 120) == 120)
    #expect(PresentationFrameRate.generatedRate(choice: 120, sourceFPS: 30, displayMaximum: 90) == 90)
    #expect(PresentationFrameRate.generatedRate(choice: 60, sourceFPS: 30, displayMaximum: 90) == 90)
    #expect(PresentationFrameRate.generatedRate(choice: 120, sourceFPS: 60, displayMaximum: 60) == nil)
    #expect(PresentationFrameRate.generatedRate(choice: nil, sourceFPS: 60, displayMaximum: 240) == 240)
    #expect(PresentationFrameRate.generatedRate(choice: nil, sourceFPS: 30, displayMaximum: 240) == 120)
}

@Test func theChosenRateIsSavedAndOlderSettingsUseTheFastest() throws {
    var settings = PictureSettings()
    settings.presentationFrameRate = .generated120
    settings.generatedFrameRate = 60
    let decoded = try JSONDecoder().decode(PictureSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded.generatedFrameRate == 60)
    #expect(decoded.presentationFrameRate == .generated120)
    let older = try JSONDecoder().decode(
        PictureSettings.self,
        from: Data(#"{"presentationFrameRate":"generated120"}"#.utf8)
    )
    #expect(older.generatedFrameRate == nil)
}
