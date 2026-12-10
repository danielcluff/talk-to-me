import AVFoundation
import XCTest
@testable import TalkBench

final class PreparedPlaybackTests: XCTestCase {
    @MainActor
    private func waitUntil(_ predicate: () -> Bool, seconds: Double = 45) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !predicate() {
            if Date() >= end { throw NSError(domain: "PreparedPlaybackTests.timeout", code: 1) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @MainActor
    func testPartialPlaybackSurvivesReloadAndOnlySuccessfulCompletionDeletesAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PreparedLibrary(root: root)
        let speaker = Speaker(library: library)
        let text = "The ferry crosses the harbor. The passengers watch from the deck."
        func prepare(_ keep: Bool) {
            library.prepare(text: text, title: "Ferry / Chapter 1", minutes: 0, deleteWhenFinished: !keep, mode: .cpu, threads: 2)
        }
        prepare(false)
        try await waitUntil { !library.preparing }
        let record = try XCTUnwrap(library.items.first, library.status)
        let url = try XCTUnwrap(library.store).audioURL(record)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.settings[AVFormatIDKey] as? UInt32, kAudioFormatMPEG4AAC)
        XCTAssertGreaterThan(file.length, 0)
        XCTAssertGreaterThan(record.bytes, 0)
        XCTAssertTrue(record.filename.contains("Ferry-Chapter-1"))
        prepare(false)
        XCTAssertFalse(library.preparing)
        XCTAssertEqual(library.items.count, 1)

        speaker.playPrepared(record)
        try await Task.sleep(for: .milliseconds(600))
        speaker.pause()
        let paused = try XCTUnwrap(library.items.first)
        XCTAssertGreaterThan(paused.position, 0)
        XCTAssertLessThan(paused.position, record.duration)
        speaker.stop()

        let reopened = PreparedLibrary(root: root)
        let resumedSpeaker = Speaker(library: reopened)
        let resumed = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(resumed.position, paused.position, accuracy: 0.1)
        reopened.setRetention(id: resumed.id, deleteWhenFinished: false)
        resumedSpeaker.playPrepared(resumed)
        try await waitUntil { !resumedSpeaker.isRunning }
        XCTAssertNil(resumedSpeaker.playbackError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let kept = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(kept.position, 0)
        reopened.setRetention(id: kept.id, deleteWhenFinished: true)
        resumedSpeaker.playPrepared(kept)
        try await waitUntil { !resumedSpeaker.isRunning }
        XCTAssertNil(resumedSpeaker.playbackError)
        XCTAssertTrue(reopened.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    @MainActor
    func testCancelledPreparationAndAbandonedStagingLeaveNoRecording() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PreparedLibrary(root: root)
        library.prepare(text: "A short passage.", title: "Cancelled section", minutes: 5,
                        deleteWhenFinished: false, mode: .cpu, threads: 2)
        library.cancel()
        try await waitUntil { !library.preparing }
        XCTAssertTrue(library.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        let stage = try XCTUnwrap(library.store).makeStagingDirectory()
        try Data([1]).write(to: stage.appendingPathComponent("audio.m4a"))
        XCTAssertTrue(PreparedLibrary(root: root).items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
    }
}
