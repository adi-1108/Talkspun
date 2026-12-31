// Settings links, sounds, sleep and the second copy. Nothing here shows a prompt, plays a sound or changes a setting.
import AVFoundation
import Foundation
import IOKit.pwr_mgt
import TalkspunModel
import Testing
@testable import TalkspunCore

@Suite struct SystemHelperTests {
    @Test(arguments: [
        (15, 0, "Accessibility"), (26, 4, "Accessibility"), (27, 0, "Device Control and Data Access"),
        (27, 2, "Device Control and Data Access"), (27, 3, "System & App Protection Override"),
        (28, 0, "System & App Protection Override"),
    ]) func theTypingListIsNamedAsOnThisMac(_ major: Int, _ minor: Int, _ name: String) {
        let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 1)
        #expect(SettingsPane.typing.name(on: version) == name)
        #expect(SettingsPane.microphone.name(on: version) == "Microphone")
    }

    @Test func settingsLinksOpenThePrivacyLists() {
        let start = "x-apple.systempreferences:com.apple.preference.security?"
        #expect(SettingsPane.typing.url.absoluteString == start + "Privacy_Accessibility")
        #expect(SettingsPane.microphone.url.absoluteString == start + "Privacy_Microphone")
    }

    /// Since 27.3 macOS may show no prompt at all, so the first press must open the list as well.
    @MainActor @Test(arguments: [(15, 0, false), (26, 4, false), (27, 2, false), (27, 3, true), (28, 0, true)])
    func theFirstPressNeverLooksDead(_ major: Int, _ minor: Int, _ opensAtOnce: Bool) throws {
        let name = "talkspun.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var calls: [String] = []
        let permissions = Permissions(
            defaults: defaults, version: .init(majorVersion: major, minorVersion: minor, patchVersion: 0),
            prompt: { calls.append("prompt") }, open: { calls.append($0.query ?? "") }
        )
        permissions.askForTyping()
        #expect(calls == (opensAtOnce ? ["prompt", "Privacy_Accessibility"] : ["prompt"]))
        calls = []
        permissions.askForTyping()
        #expect(calls == ["Privacy_Accessibility"])
    }

    @Test func limitedAccessIsExplainedAndFullAccessIsNot() {
        #expect((Permissions().typingProblem == nil) == !TypingAccess.isPartial)
        #expect(Permissions.partialAccess.contains(SettingsPane.typing.name(
            on: .init(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )))
        #expect(!Permissions.partialAccess.contains("\n"))
    }

    @Test func accessToEveryAppIncludesEachApp() {
        // Holds with and without access, and never asks for it.
        #expect(TypingAccess.allows("com.apple.TextEdit") || !TypingAccess.isGranted)
        #expect(!(TypingAccess.isGranted && TypingAccess.isPartial))
    }

    @Test(arguments: Cues.Cue.allCases) func cuesAreShortQuietAndDoNotClick(_ cue: Cues.Cue) throws {
        let samples = Cues.samples(cue)
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.03 && peak < 0.18)
        #expect(abs(samples[0]) < 0.001 && abs(samples[samples.count - 1]) < 0.001)
        let player = try AVAudioPlayer(data: Cues.wave(samples))
        #expect(abs(player.duration - Cues.seconds) < 0.001 && player.duration < 0.2)
    }

    @Test func sleepIsOnlyHeldWhileTheGuardExists() {
        let reason = "Talkspun test \(UUID().uuidString)"
        var sleepGuard: SleepGuard? = SleepGuard(reason)
        #expect(sleepGuard != nil && Self.assertions().contains(reason))
        sleepGuard = nil
        #expect(!Self.assertions().contains(reason))
    }

    private static func assertions() -> [String] {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let all = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return all[NSNumber(value: getpid())]?.compactMap { $0[kIOPMAssertionNameKey] as? String } ?? []
    }

    @Test func theOldestCopyStaysAndBothCopiesAgree() {
        let old = InstanceGuard.Copy(process: 900, launched: Date(timeIntervalSince1970: 10))
        let new = InstanceGuard.Copy(process: 100, launched: Date(timeIntervalSince1970: 20))
        #expect(InstanceGuard.first(of: [new, old], before: 100) == 900)
        #expect(InstanceGuard.first(of: [new, old], before: 900) == nil)
        let twin = InstanceGuard.Copy(process: 901, launched: old.launched)
        #expect(InstanceGuard.first(of: [twin, old], before: 901) == 900)
        #expect(InstanceGuard.first(of: [twin, old], before: 900) == nil)
        let quitting = InstanceGuard.Copy(process: 900, launched: old.launched, isFinished: true)
        #expect(InstanceGuard.first(of: [quitting, new], before: 100) == nil)
        #expect(InstanceGuard.first(of: [], before: 100) == nil)
    }

    @MainActor @Test func theFirstCopyHearsAboutTheSecond() async {
        var isShown = false
        InstanceGuard.onHandOver { isShown = true }
        InstanceGuard.announce()
        for _ in 0..<200 where !isShown { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isShown)
    }
}
