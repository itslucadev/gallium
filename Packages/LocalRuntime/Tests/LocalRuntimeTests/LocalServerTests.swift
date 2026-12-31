import Foundation
import LocalRuntimeStub
import Testing

@testable import LocalRuntime

@Suite struct LocalServerTests {
    private let note = URL.temporaryDirectory.appending(path: "local-server-\(UUID().uuidString)")

    private func startedProcess() async throws -> pid_t {
        var number: pid_t?
        try await eventually {
            number = (try? String(contentsOf: note, encoding: .utf8)).flatMap { pid_t($0.dropLast()) }
            return number != nil
        }
        return try #require(number)
    }

    @Test func everyRequestCarriesTheSecretKeyOfThisStart() async throws {
        let stub = try await StubServer()
        let (one, two) = (try stub.process(), try stub.process())
        defer {
            one.stop()
            two.stop()
        }
        try await one.waitUntilReady(.seconds(30))
        try await two.waitUntilReady(.seconds(30))
        let keys = Set(
            stub.requests.compactMap { $0.headers.firstMatch(of: /Bearer ([0-9a-f-]+)/).map { String($0.1) } })
        #expect(keys.count == 2)
        #expect(keys.allSatisfy { $0.count > 40 })
    }

    @Test func soundGoesInAndTextComesOut() async throws {
        let stub = try await StubServer { $0.path == "/v1/audio/transcriptions" ? #"{"text":"Hello."}"# : nil }
        let server = try stub.process()
        defer { server.stop() }
        try await server.waitUntilReady(.seconds(30))
        #expect(try await server.transcribe(Data("RIFF".utf8), longest: 7, limit: .seconds(30)) == "Hello.")
        let request = try #require(stub.requests.last)
        #expect(request.headers.contains("multipart/form-data; boundary=gallium-"))
        #expect(
            request.body.contains("name=\"max_tokens\"\r\n\r\n7\r\n") && request.body.contains("\r\n\r\nRIFF\r\n--"))
    }

    @Test func onlyThePortOfTheProgramItselfCounts() async throws {
        let stub = try await StubServer()
        let taken = Int(stub.port)
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        // It is listened to on a port that macOS chooses, whatever the program writes.
        shell.arguments = ["-c", "echo listening on http://127.0.0.1:\(taken); /usr/bin/nc -l 127.0.0.1 0 & wait"]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        try shell.run()
        var port: Int?
        try await eventually {
            port = LocalServer.port(ofChildrenOf: shell.processIdentifier)
            return port != nil
        }
        #expect(port != taken && (1...65_535).contains(port ?? 0))
        // Whoever connects ends it.
        _ = try? await URLSession.shared.data(
            for: URLRequest(url: URL(string: "http://127.0.0.1:\(port ?? 0)")!, timeoutInterval: 1))
        shell.terminate()
    }

    @Test func theProgramEndsWhenItIsToldTo() async throws {
        defer { try? FileManager.default.removeItem(at: note) }
        let server = try await StubServer().process(noting: note)
        let process = try await startedProcess()
        #expect(isRunning(process))
        server.stop()
        await server.waitUntilGone()
        #expect(!isRunning(process))
    }

    /// Nobody can tidy up after a crash. All that happens then is that macOS closes the input.
    @Test func theProgramEndsWithItsOwner() async throws {
        defer { try? FileManager.default.removeItem(at: note) }
        var server: LocalServer? = try await StubServer().process(noting: note)
        let process = try await startedProcess()
        #expect(server?.isGone == false)
        server = nil
        try await eventually { !isRunning(process) }
    }

    @Test func aProgramThatEndsAtOnceIsNotWaitedFor() async throws {
        let server = try LocalServer(URL(filePath: "/usr/bin/false"), arguments: [], service: "local model")
        await #expect(throws: (any Error).self) { try await server.waitUntilReady(.seconds(300)) }
        #expect(server.isGone)
    }
}
