import Testing

@testable import VoiceLive

struct VoiceLevelTests {
    @Test func loudnessGoesFromSilenceToFull() {
        #expect(VoiceLevel.level(of: []) == 0)
        #expect(VoiceLevel.level(of: Array(repeating: 0, count: 480)) == 0)
        #expect(VoiceLevel.level(of: Array(repeating: 0.5, count: 480)) == 1)
        let quiet = VoiceLevel.level(of: Array(repeating: 0.01, count: 480))
        #expect(quiet > 0.3 && quiet < 0.5)
    }
}
