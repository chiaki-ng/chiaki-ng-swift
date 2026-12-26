import ChiakiModels
import Foundation
import Testing
@testable import ChiakiNG

private func memory(
    _ defaults: UserDefaults,
    device: String = "Mac16,7",
    build: String = "1",
    now: Date = Date(timeIntervalSince1970: 1_000_000)
) -> FrameGenerationMemory {
    FrameGenerationMemory(defaults: defaults, device: device, build: build, now: { now })
}

private let sixtyTo240 = FrameGenerationMemory.Key(
    sourceFPS: 60, rate: 240, height: 1080, outputHeight: 1080, upscaler: nil
)
private let thirtyTo120 = FrameGenerationMemory.Key(
    sourceFPS: 30, rate: 120, height: 1080, outputHeight: 1080, upscaler: nil
)

/// Two streams in a row that step down this far.
private func stepDownTwice(_ stepDown: Int, for key: FrameGenerationMemory.Key, in defaults: UserDefaults) {
    for _ in 0 ..< 2 {
        memory(defaults).streamStarted(for: key)
        memory(defaults).remember(stepDown, for: key)
    }
}

@Test func aStepDownIsRememberedOnlyAfterTwoStreamsInARow() throws {
    let defaults = try #require(UserDefaults(suiteName: "FrameGenerationMemoryTests-\(UUID())"))
    memory(defaults).streamStarted(for: thirtyTo120)
    memory(defaults).remember(1, for: thirtyTo120)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 0)
    // A stream that keeps up in between starts the count again
    memory(defaults).streamStarted(for: thirtyTo120)
    memory(defaults).streamStarted(for: thirtyTo120)
    memory(defaults).remember(1, for: thirtyTo120)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 0)
    memory(defaults).streamStarted(for: thirtyTo120)
    memory(defaults).remember(2, for: thirtyTo120)
    // As far as both streams stepped down
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 1)
    memory(defaults).streamStarted(for: thirtyTo120)
    memory(defaults).remember(1, for: thirtyTo120)
    memory(defaults).remember(2, for: thirtyTo120)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 2)
}

@Test func aStepDownIsRememberedOnlyForItsOwnRatesAndDevice() throws {
    let defaults = try #require(UserDefaults(suiteName: "FrameGenerationMemoryTests-\(UUID())"))
    stepDownTwice(1, for: sixtyTo240, in: defaults)
    #expect(memory(defaults).stepDown(for: sixtyTo240) == 1)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 0)
    #expect(memory(defaults, device: "Mac17,1").stepDown(for: sixtyTo240) == 0)
}

@Test func aStepDownIsForgottenAfterAMonthWithANewBuildOrWhenAskedTo() throws {
    let defaults = try #require(UserDefaults(suiteName: "FrameGenerationMemoryTests-\(UUID())"))
    stepDownTwice(2, for: thirtyTo120, in: defaults)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 2)
    #expect(memory(defaults, build: "2").stepDown(for: thirtyTo120) == 0)
    let later = Date(timeIntervalSince1970: 1_000_000 + 31 * 24 * 60 * 60)
    #expect(memory(defaults, now: later).stepDown(for: thirtyTo120) == 0)
    memory(defaults).forget(thirtyTo120)
    #expect(memory(defaults).stepDown(for: thirtyTo120) == 0)
}

@Test func turningFrameGenerationOnAfterAStepDownTriesItAgain() throws {
    let defaults = try #require(UserDefaults(suiteName: "FrameGenerationMemoryTests-\(UUID())"))
    stepDownTwice(1, for: sixtyTo240, in: defaults)
    defaults.set(Date(timeIntervalSince1970: 1_000_001), forKey: PresentationFrameRate.turnedOnPreference)
    #expect(memory(defaults).stepDown(for: sixtyTo240) == 0)
}

@Test func aStepDownLastsAMonthFromWhenItWasRememberedHoweverOftenStreamsStart() throws {
    let defaults = try #require(UserDefaults(suiteName: "FrameGenerationMemoryTests-\(UUID())"))
    stepDownTwice(1, for: thirtyTo120, in: defaults)
    let day: TimeInterval = 24 * 60 * 60
    let weeksLater = Date(timeIntervalSince1970: 1_000_000 + 20 * day)
    memory(defaults, now: weeksLater).streamStarted(for: thirtyTo120)
    #expect(memory(defaults, now: weeksLater).stepDown(for: thirtyTo120) == 1)
    let monthLater = Date(timeIntervalSince1970: 1_000_000 + 31 * day)
    #expect(memory(defaults, now: monthLater).stepDown(for: thirtyTo120) == 0)
}
