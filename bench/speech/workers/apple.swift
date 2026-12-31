// Apple's on-device SpeechTranscriber (macOS 26+), default "transcription" preset.
// usage: apple [locale=en_US]. One WAV path per line in, "ms <tab> peak MB <tab> text" out.
// Reads files only: no microphone and no SFSpeechRecognizer, so macOS shows no permission prompt. It uses a language
// that is already installed and never downloads one unless INSTALL=1. Apple decodes in a system helper process, so the
// peak is this process plus that helper. Work on the Neural Engine may use memory that neither shows.
import AVFoundation
import Darwin
import Speech

func peakMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
    let size = Int(count)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: size) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return (Double(info.ledger_phys_footprint_peak) + helperPeak()) / 1e6
}

/// Lifetime peak of the newest "localspeechrecognition" process of this user, in bytes.
func helperPeak() -> Double {
    var pids = [pid_t](repeating: 0, count: 8192)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    var newest: (start: UInt64, peak: UInt64) = (0, 0)
    for pid in pids.prefix(max(0, count)) {
        var name = [CChar](repeating: 0, count: 64)
        guard proc_name(pid, &name, 64) > 0, String(cString: name).hasPrefix("localspeechrecog") else { continue }
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        if status == 0, usage.ri_proc_start_abstime > newest.start {
            newest = (usage.ri_proc_start_abstime, usage.ri_lifetime_max_phys_footprint)
        }
    }
    return Double(newest.peak)
}

@main enum Main {
    static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let wanted = Locale(identifier: CommandLine.arguments.dropFirst().first ?? "en_US")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { return fail("locale not supported") }
        if await !SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier }) {
            guard ProcessInfo.processInfo.environment["INSTALL"] == "1" else { return fail("\(locale.identifier) is not installed") }
            let module = SpeechTranscriber(locale: locale, preset: .transcription)
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        }
        // One analyzer per clip, with the model kept in memory between them.
        let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
        while let path = readLine() {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
            let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
            try await analyzer.prepareToAnalyze(in: file.processingFormat) // The app would do this on the key press.
            let start = DispatchTime.now().uptimeNanoseconds
            let text = Task {
                var text = ""
                for try await result in transcriber.results { text += String(result.text.characters) }
                return text
            }
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let heard = try await text.value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            print(String(format: "%.3f\t%.1f\t", ms, peakMB()) + heard)
        }
    }

    static func fail(_ reason: String) {
        FileHandle.standardError.write(Data((reason + "\n").utf8))
        exit(1)
    }
}
