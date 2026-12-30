import Testing

@testable import VoiceLive

struct SentenceTests {
    /// Splits the text as a whole and character by character; both have to agree.
    private func split(_ text: String) -> [Sentence] {
        var whole = SentenceSplitter()
        let expected = whole.add(text) + whole.finish()
        var streamed = SentenceSplitter()
        #expect(text.flatMap { streamed.add(String($0)) } + streamed.finish() == expected)
        return expected
    }

    @Test(arguments: [
        ("Hello there. How are you? Great!", ["Hello there.", "How are you?", "Great!"]),
        ("Dr. Weber kommt um 15.30 Uhr. Passt das?", ["Dr. Weber kommt um 15.30 Uhr.", "Passt das?"]),
        (
            "Das geht z. B. am 3. Mai oder am 24.12. Abends. Ja.",
            ["Das geht z. B. am 3. Mai oder am 24.12. Abends.", "Ja."]
        ),
        ("Nimm z.B. Obst, d.h. Äpfel usw. Fertig.", ["Nimm z.B. Obst, d.h. Äpfel usw. Fertig."]),
        ("Im 19. Jahrhundert. Danach nicht.", ["Im 19. Jahrhundert.", "Danach nicht."]),
        (
            "Mr. Smith and J. R. Miller met at 5 p.m. on Monday. Fine.",
            ["Mr. Smith and J. R. Miller met at 5 p.m. on Monday.", "Fine."]
        ),
        (
            "It costs 1,250.50 dollars. That was in 2024. Now it is less.",
            ["It costs 1,250.50 dollars.", "That was in 2024.", "Now it is less."]
        ),
        (
            "Er kostet 12,50 €. Soll ich? Es sind 5 %. Gut.",
            ["Er kostet 12,50 €.", "Soll ich?", "Es sind 5 %.", "Gut."]
        ),
        ("Is it open? No. It closed.", ["Is it open?", "No.", "It closed."]),
        ("„Halt!“ rief er. „Warum?“ Keine Antwort.", ["„Halt!“ rief er.", "„Warum?“", "Keine Antwort."]),
        ("Hm... maybe. Wait... Now!", ["Hm... maybe.", "Wait...", "Now!"]),
        ("Really?! Yes.", ["Really?!", "Yes."]),
        ("好的。我来打开！", ["好的。", "我来打开！"]),
        ("No end", ["No end."]),
        ("", []), (" \n\n ", []),
    ])
    func splitsAtTheEndOfSentences(text: String, expected: [String]) {
        #expect(split(text).map(\.spoken) == expected)
    }

    @Test(arguments: [
        ("See https://www.example.com/a/b?c=1. Then go on.", ["See example.com.", "Then go on."]),
        ("Look at [the docs](https://example.com/x) now.", ["Look at the docs now."]),
        ("**Done.** It is *really* `ready`.", ["Done.", "It is really ready."]),
        (
            "## Plan\n\n- First step\n- [x] Second step\n1. Third step\n",
            ["Plan.", "First step.", "Second step.", "1. Third step."]
        ),
        ("Run this:\n```swift\nlet a = 1. Then\nprint(a)\n```\nThat is all.", ["Run this:", "That is all."]),
        ("```\nnever closed. Not read.", []),
        ("Great 🎉👍🏽! 👨‍👩‍👧 Bye 👋", ["Great!", "Bye."]),
        ("🎉", []), ("---\n***\n", []),
        ("Take 3 * 4 and my_file_name.", ["Take 3 * 4 and my file name."]),
        ("[laughs] Sure.", ["laughs Sure."]),
        ("| Day | Time |\n|---|---|\n| Mon. A | 9:00 |\n", ["Day, Time.", "Mon. A, 9:00."]),
        ("Settings → Privacy.", ["Settings, Privacy."]),
        ("20 °C, 50 % and 12 €.", ["20 °C, 50 % and 12 €."]),
    ])
    func readsOnlyWhatCanBeRead(text: String, expected: [String]) {
        #expect(split(text).map(\.spoken) == expected)
    }

    @Test func keepsWhatWasWritten() {
        #expect(
            split("**Done.** See https://example.com/x.").map(\.written) == ["**Done.**", "See https://example.com/x."])
    }

    @Test func cutsEndlessSentences() {
        let text = Array(repeating: "and then something happens, of course", count: 20).joined(separator: ", ")
        let sentences = split(text)
        #expect(sentences.count > 2)
        #expect(sentences.allSatisfy { $0.written.count <= 245 })
        #expect(sentences.map(\.written).joined(separator: " ") == text)
    }

    @Test func aPauseEndsASentence() async {
        let (text, writer) = AsyncStream<String>.makeStream()
        let transcript = Transcript()
        let reading = Task { await transcript.read(text, pause: .milliseconds(30)) }
        writer.yield("Let me check.")
        #expect(await eventually { transcript.count == 1 })
        writer.yield(" Found")
        try? await Task.sleep(for: .milliseconds(60))
        #expect(transcript.count == 1)
        writer.yield(" it.")
        writer.finish()
        await reading.value
        #expect(transcript[1].spoken == "Found it.")
    }
}
