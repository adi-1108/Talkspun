import Foundation
import TalkspunModel
import TalkspunStudent
import Testing
@testable import TalkspunCore

// The cleanup model on its own: it loads, it never loses a negative, and it does no harm when it cannot work.

struct StudentTests {
    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("talkspun-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func theWeightsLoad() throws {
        let weights = try #require(CoreResources.url("student", "bin"))
        #expect(try Data(contentsOf: weights).count < 200_000)
        #expect(CleanupModel().warmUp())
        #expect(CoreResources.url("spoken-emoji", "json") != nil)
    }

    @Test func textStaysAsHeardWithoutWeights() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = try Data(contentsOf: try #require(CoreResources.url("student", "bin")))
        var broken: [URL?] = [nil, folder.appendingPathComponent("missing.bin"), folder]
        for (name, data) in [("empty", Data()), ("half", good.prefix(good.count / 2)), ("noise", Data((0..<good.count).map { UInt8(truncatingIfNeeded: $0 &* 31) }))] {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            broken.append(url)
        }
        for url in broken {
            let model = CleanupModel(weights: url)
            #expect(!model.warmUp())
            #expect(model.clean("we we need this") == "we we need this")
            // The rules in Swift still work.
            let text = TextFinisher(model: model).finish("Um, we we need five euros.", language: nil, destination: Destination(), vocabulary: [], preferences: Preferences())
            #expect(text == "We we need €5.")
        }
    }

    @Test func lineBreaksAndVeryLongTextComeBackUnchanged() {
        let model = CleanupModel()
        #expect(model.clean("we we need\nthis") == "we we need\nthis")
        let long = String(repeating: "we we need this ", count: 5000)
        #expect(model.clean(long) == long)
    }

    @Test(arguments: [
        ("I do not agree", "I do agree", false), ("I do not agree", "I do not agree.", true), ("we have no time", "we have time", false),
        ("I can't go", "I can go", false), ("at four no five", "at 5", true), ("on monday no wait tuesday", "on Tuesday", true),
        ("We use Slack, no Teams", "We use Teams", false), ("Call Quinn, no, Wes", "Call Wes", true),
        ("I asked for tea, no, milk is fine", "I asked for milk is fine", false), ("He said no to it", "He said to it", false),
        ("I don’t know", "I don't know", true), ("I don’t know", "I know", false),
    ])
    func negativesDecide(_ before: String, _ after: String, _ isKept: Bool) {
        #expect(Negation.isKept(from: before, in: after) == isKept)
    }

    /// The scanner in C is a shortcut. It may ask the Swift rules more often than needed, but its yes must always be theirs too.
    @Test func bothNegationChecksAgree() {
        for text in TextTests.sections.flatMap(\.examples).map(\.heard) {
            let words = text.split(separator: " ")
            for index in words.indices {
                var shorter = words
                shorter.remove(at: index)
                let output = shorter.joined(separator: " "), before = Array(text.utf8), after = Array(output.utf8)
                if student_negation_kept(before, before.count, after, after.count) == 1 {
                    #expect(Negation.isKeptUnicode(from: text, in: output), "\(text) => \(output)")
                }
            }
        }
    }

    /// A signed app may only hold its resources in Contents/Resources, where SwiftPM's `Bundle.module` does not look.
    @Test func resourcesAreFoundInsideAnApp() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let resources = folder.appendingPathComponent("Some.app/Contents/Resources")
        let inside = resources.appendingPathComponent("Talkspun_TalkspunCore.bundle")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try #require(CoreResources.url("student", "bin")), to: inside.appendingPathComponent("student.bin"))
        let bundle = try #require(CoreResources.bundle(in: [nil, folder, resources]))
        #expect(CleanupModel(weights: bundle.url(forResource: "student", withExtension: "bin")).warmUp())
        #expect(CoreResources.bundle(in: [folder]) == nil)
    }
}
