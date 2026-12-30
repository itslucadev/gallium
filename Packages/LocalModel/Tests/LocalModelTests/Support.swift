import Foundation

@testable import LocalModelLive

/// A folder in which both downloads seem to be complete. The files take no room.
func completeFiles() throws -> LocalModelFiles {
    let files = LocalModelFiles(folder: .temporaryDirectory.appending(path: "local-model-\(UUID().uuidString)"))
    for package in [LocalModelFiles.model, LocalModelFiles.runtime] {
        let folder = files.store.location(of: package)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: package.files[0].path)
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(package.files[0].size))
        try handle.close()
    }
    return files
}
