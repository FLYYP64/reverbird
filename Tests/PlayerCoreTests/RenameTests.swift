import Foundation
import Testing
@testable import PlayerCore

@Test func dataSavedUnderTheOldNameFollowsTheRenameOnce() throws {
    let support = tempDir()
    let old = support.appendingPathComponent("Odtwarzacz")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data("stare".utf8).write(to: old.appendingPathComponent("library.json"))
    try Data("media".utf8).write(to: old.appendingPathComponent("media.json"))

    let state = Library.stateFile(in: support)
    #expect(state.path.hasSuffix("/Reverbird/library.json"))
    #expect(try String(contentsOf: state, encoding: .utf8) == "stare")
    #expect(FileManager.default.fileExists(atPath: state.deletingLastPathComponent().appendingPathComponent("media.json").path))

    try Data("nowe".utf8).write(to: state)
    #expect(Library.stateFile(in: support) == state)
    #expect(try String(contentsOf: state, encoding: .utf8) == "nowe")
    #expect(try String(contentsOf: old.appendingPathComponent("library.json"), encoding: .utf8) == "stare")
}
