// Audio and video files in, text out. Drop anywhere on the page.
import AppKit
import SwiftUI
import TalkspunModel
import UniformTypeIdentifiers

struct FilesView: View {
    @Bindable var model: AppModel
    @Environment(\.page) private var page
    @WrapperState private var targeted = false
    @WrapperState private var choosing = false
    @WrapperState private var heroEnd = HeroEnd()
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    private static let types: [UTType] = [.audio, .movie]

    var body: some View {
        Group { if self.model.files.isEmpty { self.empty } else { self.jobs } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .overlay {
                if self.targeted {
                    RoundedRectangle.soft(14).strokeBorder(Color.ink, lineWidth: 2).padding(12).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                self.model.actions.transcribeFiles(urls)
                return !urls.isEmpty
            } isTargeted: { self.targeted = $0 }
            .fileImporter(isPresented: self.$choosing, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { self.model.actions.transcribeFiles(urls) }
            }
    }

    private var choose: some View {
        Button("Choose files") { self.choosing = true }.keyboardShortcut("o", modifiers: .command)
    }

    private var empty: some View {
        let size = self.page.hero * self.scale
        return Stage(model: self.model, heroEnd: self.heroEnd, belowHeight: self.page.height * 0.42) { _ in
            HeroText(text: self.targeted ? "Let go to transcribe" : "Drop a recording here", size: size) { self.heroEnd = $0 }
        } below: {
            VStack(alignment: .leading, spacing: 18) {
                Text("Audio or video, one file or many. The text is made on this Mac and kept with your transcripts.")
                    .font(.system(size: 15)).lineSpacing(4).foregroundStyle(.quiet).frame(maxWidth: 520, alignment: .leading)
                self.choose.buttonStyle(.app(.primary)).disabled(!self.model.canTranscribe)
            }
        }
    }

    private var jobs: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(self.summary).font(.system(size: 20, weight: .medium)).foregroundStyle(.ink)
                    Spacer()
                    Button("Clear list") { self.model.actions.clearFiles() }.buttonStyle(.app(.ghost))
                    self.choose.buttonStyle(.app(.primary))
                }
                .padding(.bottom, 20)
                ForEach(self.model.files) { JobRow(job: $0, model: self.model) }
            }
            .padding(.horizontal, self.page.margin)
            .padding(.vertical, 20)
        }
    }

    private var summary: String {
        let open = self.model.files.filter { if case .done = $0.state { false } else if case .failed = $0.state { false } else { true } }.count
        if open > 0 { return open == 1 ? "1 file to go" : "\(open) files to go" }
        return self.model.files.count == 1 ? "Your file is ready" : "All files are ready"
    }
}

extension AppModel {
    /// Files need a language pack but no microphone.
    var canTranscribe: Bool { self.packs.contains { self.preferences.packs.contains($0.id) && $0.state == .ready } }
}

private struct JobRow: View {
    let job: AppModel.FileJob
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(self.job.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                Text(self.status).font(.system(size: 13).monospacedDigit()).foregroundStyle(.quiet).fixedSize()
            }
            switch self.job.state {
            case .waiting: ProgressRule(value: 0, label: self.job.name)
            case let .working(value): ProgressRule(value: value, label: self.job.name)
            case let .failed(reason): Text(reason).font(.system(size: 14)).foregroundStyle(Color.danger)
            case let .done(record):
                Text(record.text.prefix(600)).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.ink)
                    .lineLimit(3).textSelection(.enabled).frame(maxWidth: 720, alignment: .leading)
                HStack(spacing: 8) {
                    CopyButton(title: "Copy text", text: record.text, model: self.model, size: .small)
                    Button("Save as text file") { self.save(record) }.buttonStyle(.app(.secondary, .small))
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.job.name)
    }

    private var status: String {
        switch self.job.state {
        case .waiting: "Waiting"
        case let .working(value): value.formatted(.percent.precision(.fractionLength(0)))
        case .failed: "Not transcribed"
        case let .done(record): "\(Phrases.words(record.words)) from \(Phrases.length(record.audioSeconds))"
        }
    }

    private func save(_ record: TranscriptRecord) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = (self.job.name as NSString).deletingPathExtension + ".txt"
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try record.text.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
        }
    }
}
