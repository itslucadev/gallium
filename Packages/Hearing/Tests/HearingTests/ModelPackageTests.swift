import Foundation
import Testing

@testable import Downloads
@testable import HearingLive

@Suite struct ModelPackageTests {
    @Test func theRealPackagesAreFixed() {
        let packages = ModelPart.allCases.map(\.package)
        #expect(packages.allSatisfy { $0.revision.count == 40 && !$0.files.isEmpty })
        let files = packages.flatMap(\.files)
        #expect(files.allSatisfy { $0.checksum.isPlausible && $0.size > 0 })
        #expect(files.reduce(0) { $0 + $1.size } < 520_000_000)
        #expect(
            ModelPackage.voiceDetection.url(of: ModelPackage.voiceDetection.files[0]).absoluteString.hasPrefix(
                "https://huggingface.co/FluidInference/silero-vad-coreml/resolve/"))
    }

    @Test func everyModelHasANotice() {
        // The standard recognizer is one of the parts.
        #expect(ModelNotice.all.count == ModelPart.allCases.count + SpeechEngine.all.count - 1)
        for engine in SpeechEngine.all where engine.id != SpeechEngine.standard.id {
            let notice = ModelNotice.all.first { $0.name == engine.model.name }
            #expect(notice?.text.contains(engine.package.repository) == true)
        }
        #expect(ModelNotice.all.filter { $0.license == "CC-BY-4.0" }.allSatisfy { $0.text.contains("Changed:") })
        #expect(ModelNotice.all[0].text.contains("END OF TERMS AND CONDITIONS"))
        #expect(ModelNotice.all[3].text.contains("Silero Team"))
    }
}
