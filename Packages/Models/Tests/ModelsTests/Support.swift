import Core
import Darwin
import Foundation
import Models
import Synchronization
import Testing

@testable import ModelsLive

let pixel = ScreenImage(data: Data([1, 2, 3]), format: .png, size: CGSize(width: 100, height: 50))
let screen = ScreenView(
    frontApp: "com.apple.Notes",
    elements: [
        ScreenElement(
            id: "e1", role: "AXButton", label: "Save\nNow", frame: CGRect(x: 10, y: 20, width: 30, height: 10))
    ], image: pixel)

func turn(_ text: String, in conversation: UUID = UUID(), earlier: [Message] = [], model: String? = nil) -> Turn {
    Turn(
        conversation: conversation, instructions: "You are Gallium.", messages: earlier + [Message(.user, text)],
        model: model)
}

/// A program that plays an agent. It notes how it was started and what it was told.
struct ScriptedAgent {
    let folder: URL
    private let driver: any AgentDriver

    /// `script` is shell code; `$out` is the folder for notes.
    init(_ driver: any AgentDriver, _ script: String) throws {
        self.driver = driver
        folder = FileManager.default.temporaryDirectory.appending(path: "models-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: driver.executableNames[0])
        let notes = """
            #!/bin/sh
            out='\(folder.path(percentEncoded: false))'
            printf '%s\\n' "$@" > "$out/arguments"; env > "$out/environment"; pwd > "$out/folder"; echo $$ >> "$out/pid"
            say() { printf '%s\\n' "$1"; }
            hear() { read -r line && printf '%s\\n' "$line" >> "$out/heard"; }

            """
        try (notes + script).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: file.path(percentEncoded: false))
    }

    /// Runs the script once without input. macOS examines every new program before its first start, one after the other,
    /// so with many tests at once that alone can take seconds. For tests in which time counts.
    func warmUp() async throws {
        let process = Process()
        process.executableURL = folder.appending(path: driver.executableNames[0])
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let (ends, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }
        try process.run()
        for await _ in ends {}
    }

    func agent(_ limits: AgentHost.Limits = .init(), isOnline: Bool = true) -> LiveAgent {
        LiveAgent(
            host: AgentHost(
                driver, installation: AgentInstallation(folders: [folder]), limits: limits, isOnline: { isOnline }))
    }

    func note(_ name: String) -> String {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
    }

    var processes: [pid_t] { note("pid").split(separator: "\n").compactMap { pid_t($0) } }

    /// No process of the agent is left, and neither is its folder.
    func leftNothing() async -> Bool {
        let work = note("folder").trimmingCharacters(in: .whitespacesAndNewlines)
        // Ended before it could even note where it runs.
        if work.isEmpty { return processes.allSatisfy { kill($0, 0) != 0 } }
        return await eventually {
            processes.allSatisfy { kill($0, 0) != 0 && kill(-$0, 0) != 0 }
                && !FileManager.default.fileExists(atPath: work)
                && !FileManager.default.fileExists(
                    atPath: URL(filePath: work).deletingLastPathComponent().path(percentEncoded: false))
        }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// Waits up to 30 seconds for something that happens in another process: macOS examines every new program before its
/// first start, one after the other.
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<1_500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

func events(_ stream: AsyncThrowingStream<AgentEvent, any Error>) async throws -> [AgentEvent] {
    var events: [AgentEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

func text(_ events: [AgentEvent]) -> String {
    events.map { if case .text(let text) = $0 { text } else { "" } }.joined()
}

/// The problem a stream ends with; nil if it ends normally.
func problem<Event>(_ stream: AsyncThrowingStream<Event, any Error>) async -> Problem? {
    do {
        for try await _ in stream {}
        return nil
    } catch {
        return error as? Problem
    }
}

func isUnexpected(_ problem: Problem?, _ part: String) -> Bool {
    if case .unexpected(let detail) = problem { detail.contains(part) } else { false }
}

/// A tool that never finishes by itself, like a question nobody answers.
final class WaitingToolbox: Toolbox {
    private let state = Mutex((started: 0, cancelled: 0))
    var started: Int { state.withLock { $0.started } }
    var cancelled: Int { state.withLock { $0.cancelled } }

    func run(_ call: ToolCall) async -> ToolResult {
        state.withLock { $0.started += 1 }
        try? await Task.sleep(for: .seconds(60))
        if Task.isCancelled { state.withLock { $0.cancelled += 1 } }
        return ToolResult(.done)
    }
}
