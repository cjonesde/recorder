import AVFoundation
import XCTest
@testable import Recorder

final class MicLeadTests: XCTestCase {
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    private func feed(_ inbox: StreamingAudioInput, _ source: StreamingAudioInput.Source, frames: Int) {
        let samples = [Float](repeating: 0.1, count: frames)
        samples.withUnsafeBufferPointer { inbox.ingest(source, $0.baseAddress!, count: frames, rate: 16000) }
    }

    func testDesktopAudioSubmittedBeforeTheFirstMicSampleCountsAsMicLead() throws {
        let inbox = StreamingAudioInput()
        inbox.begin(format: Self.format)
        XCTAssertEqual(inbox.micLeadSeconds, 0)
        feed(inbox, .desktop, frames: 1600)
        XCTAssertNotNil(try inbox.drain(flush: true))
        XCTAssertEqual(inbox.micLeadSeconds, 0.1, accuracy: 0.002)
        feed(inbox, .desktop, frames: 1600)
        feed(inbox, .mic, frames: 1600)
        XCTAssertNotNil(try inbox.drain())
        XCTAssertEqual(inbox.micLeadSeconds, 0.1, accuracy: 0.002)
        inbox.discard()
        XCTAssertEqual(inbox.micLeadSeconds, 0)
    }
}
