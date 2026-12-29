import CoreAudio
import Foundation
import Testing
@testable import SegueKit

@Suite struct OutputDeviceTests {
    /// A made up device that only this process can see, so nothing that is playing is disturbed.
    @Test func knowsWhenADeviceHasGone() async throws {
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Segue test",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: 1,
        ]
        var id = AudioDeviceID(kAudioObjectUnknown)
        #expect(AudioHardwareCreateAggregateDevice(description as CFDictionary, &id) == noErr)
        let device = OutputDevice(id: id)
        #expect(device.isConnected)
        #expect(AudioHardwareDestroyAggregateDevice(id) == noErr)
        for _ in 0..<20 where device.isConnected { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!device.isConnected)
    }
}
