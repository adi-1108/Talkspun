import Foundation
import TalkspunModel

// Reads one note per line and prints "microseconds <tab> finished text", with the app's standard settings.

let finisher = TextFinisher()
finisher.warmUp()
var notes: [String] = []
while let line = readLine() { notes.append(line) }
for note in notes {
    let start = DispatchTime.now().uptimeNanoseconds
    let text = finisher.finish(note, language: "en", destination: Destination(), vocabulary: [], preferences: Preferences())
    let time = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
    print("\(time)\t\(text.replacingOccurrences(of: "\n", with: "\\n"))")
}
