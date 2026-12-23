import Foundation

/// A file as it must be after the download.
struct ModelFile: Sendable, Equatable {
    let path: String
    let size: Int
    let sha256: String
}

/// The files of one model at one fixed revision. Nothing else is ever downloaded.
struct ModelPackage: Sendable {
    let repository: String
    let revision: String
    let files: [ModelFile]

    func url(of file: ModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)")!.appending(path: file.path)
    }

    /// Where it lies in the model folder.
    var folder: String { repository.replacing("/", with: "--") }
}

extension ModelPart {
    var package: ModelPackage {
        switch self {
        case .detector: .voiceDetection
        case .recognizer: .recognition
        case .canceller: .echoCancelling
        case .embedder: .voiceID
        }
    }
}

extension ModelPackage {
    static let voiceDetection = ModelPackage(
        repository: "FluidInference/silero-vad-coreml", revision: "b419383c55c110e2c9271fa6ee0ea83d03c70d96",
        files: [
            ModelFile(
                path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "8067594eb3126ab8318af507f0c00cabfed40d5fedb8a0ee5075dd02e903d909"),
            ModelFile(
                path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin", size: 625,
                sha256: "7db35a4fd995222a7fb0129713473b15d1462572ab4a2e5e4d56bcaad9e40f41"),
            ModelFile(
                path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/metadata.json", size: 3_335,
                sha256: "2740be542c611e1ba358e1849b4e265c65cdf0b17192767e1e5de86a31ac94d6"),
            ModelFile(
                path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/model.mil", size: 176_918,
                sha256: "c6a9d1bf22d413265da0a07a1d14151c3ea2fad296b3aa5859275b33ef1c3270"),
            ModelFile(
                path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/weights/weight.bin", size: 882_304,
                sha256: "53ecc8b5081146140ab654c89109cf001f2183abddd7a2411c5081feeffff063"),
        ])

    static let recognition = ModelPackage(
        repository: "FluidInference/parakeet-tdt-0.6b-v3-coreml", revision: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
        files: [
            ModelFile(
                path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "4238c4e81ecd0dc94bd7dfbb60f7e2cc824107c1ffe0387b8607b72833dba350"),
            ModelFile(
                path: "Decoder.mlmodelc/coremldata.bin", size: 554,
                sha256: "18647af085d87bd8f3121c8a9b4d4564c1ede038dab63d295b4e745cf2d7fb99"),
            ModelFile(
                path: "Decoder.mlmodelc/metadata.json", size: 3_427,
                sha256: "a39e93cd8371b8ded92635c7804fcd0590f0d1dd9415c6d19a0484be073077d9"),
            ModelFile(
                path: "Decoder.mlmodelc/model.mil", size: 13_110,
                sha256: "ef2a0a281695398a62fde86ac269c68f73d5b578d7ed3b31f2ba91a2d1ea1f35"),
            ModelFile(
                path: "Decoder.mlmodelc/weights/weight.bin", size: 23_604_992,
                sha256: "48adf0f0d47c406c8253d4f7fef967436a39da14f5a65e66d5a4b407be355d41"),
            ModelFile(
                path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "42e638870d73f26b332918a3496ce36793fbb413a81cbd3d16ba01328637a105"),
            ModelFile(
                path: "Encoder.mlmodelc/coremldata.bin", size: 485,
                sha256: "d48034a167a82e88fc3df64f60af963ab3983538271175b8319e7d5720a0fb86"),
            ModelFile(
                path: "Encoder.mlmodelc/metadata.json", size: 2_921,
                sha256: "da24da9cca943fb29d7fa8e376d57fca7cb3aa08ca51b956b0b0e56813f087e9"),
            ModelFile(
                path: "Encoder.mlmodelc/model.mil", size: 959_769,
                sha256: "ed7b19156ca29fa7dfd6891deb9fda4b0e8893f68597c985d135736546a43808"),
            ModelFile(
                path: "Encoder.mlmodelc/weights/weight.bin", size: 445_187_200,
                sha256: "e2020f323703477a5b21d7c2d282c403e371afb5962e79877e3033e73ba6f421"),
            ModelFile(
                path: "JointDecisionv3.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "26def4bf73dd56d29dee21c8ef97cb8969e62f6120ed1adc91e46828e2737b6c"),
            ModelFile(
                path: "JointDecisionv3.mlmodelc/coremldata.bin", size: 521,
                sha256: "f5fc08b741400f0088492c9e839418b1e18522f19cba28d361dd030c5f398342"),
            ModelFile(
                path: "JointDecisionv3.mlmodelc/metadata.json", size: 3_453,
                sha256: "d9307211b9a37e0f0ac260c7660b1571a3de25841035cfdf9b58fd40425f890f"),
            ModelFile(
                path: "JointDecisionv3.mlmodelc/model.mil", size: 11_775,
                sha256: "be60732943389a047175111a83f8839f3eb39d4803adafa828a0871b2f39818d"),
            ModelFile(
                path: "JointDecisionv3.mlmodelc/weights/weight.bin", size: 12_642_764,
                sha256: "4e0e63d840032f7f07ddb1d64446051166281e5491bf22da8a945c41f6eedb3e"),
            ModelFile(
                path: "Preprocessor.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d"),
            ModelFile(
                path: "Preprocessor.mlmodelc/coremldata.bin", size: 486,
                sha256: "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d"),
            ModelFile(
                path: "Preprocessor.mlmodelc/metadata.json", size: 2_841,
                sha256: "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf"),
            ModelFile(
                path: "Preprocessor.mlmodelc/model.mil", size: 28_181,
                sha256: "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93"),
            ModelFile(
                path: "Preprocessor.mlmodelc/weights/weight.bin", size: 491_072,
                sha256: "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea"),
            ModelFile(
                path: "parakeet_vocab.json", size: 151_122,
                sha256: "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735"),
        ])

    static let echoCancelling = ModelPackage(
        repository: "FluidInference/localvqe-coreml", revision: "4205430781c240397073d6f7bf676fb4c732fc12",
        files: [
            ModelFile(
                path: "localvqe-v1.3-4.8M-16ms.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "b38b26719f7fdb1d37d0ea66e2a72c0cb2f111105b606636d733b958ea3d7892"),
            ModelFile(
                path: "localvqe-v1.3-4.8M-16ms.mlmodelc/coremldata.bin", size: 3_528,
                sha256: "795709e1ad528f94a7d76226e0e408d1897ee0a6603d32fdfad9ffb5b668fd22"),
            ModelFile(
                path: "localvqe-v1.3-4.8M-16ms.mlmodelc/model.mil", size: 311_978,
                sha256: "8dddf32c801cdb90329e43748a46e9321ef2b14c8d41d6515c541c81a43cbbf4"),
            ModelFile(
                path: "localvqe-v1.3-4.8M-16ms.mlmodelc/weights/weight.bin", size: 19_281_728,
                sha256: "fc5f290cbfb497718d9d9568ee965c352bfe4663bab49b30a10e91f8fcfff826"),
        ])

    static let voiceID = ModelPackage(
        repository: "FluidInference/speaker-diarization-coreml", revision: "7eab74f3463c736418d0eb10296261ae581146c9",
        files: [
            ModelFile(
                path: "wespeaker_v2.mlmodelc/analytics/coremldata.bin", size: 243,
                sha256: "d2b1fcde6121aea3ff0e14c1dc50d09dacb0314a2e89156353c31804230a422f"),
            ModelFile(
                path: "wespeaker_v2.mlmodelc/coremldata.bin", size: 359,
                sha256: "6feb2472a71fa9d8a84020c85206138a4f6261c565c9884bf518d59dd5838da7"),
            ModelFile(
                path: "wespeaker_v2.mlmodelc/metadata.json", size: 2_738,
                sha256: "ddc4858b4051254098015cd0b97080149839d697faf7b036f933190e70b26758"),
            ModelFile(
                path: "wespeaker_v2.mlmodelc/model.mil", size: 706_900,
                sha256: "2850f775d6ba659f01f616fed77ce6a45a25de3eb7e4bf3a4b07b658be4e13dd"),
            ModelFile(
                path: "wespeaker_v2.mlmodelc/weights/weight.bin", size: 7_243_904,
                sha256: "34004f6798d35cad7071e2fdc67e63faaa782f53697e1cb49bcb452cf81ae151"),
        ])
}
