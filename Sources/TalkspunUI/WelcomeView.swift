// The first run: four sentences on the line. The line itself shows how far along the setup is.
import SwiftUI
import TalkspunModel

struct WelcomeView: View {
    @Bindable var model: AppModel
    @WrapperState private var step: Int
    @WrapperState private var heroEnd = HeroEnd()
    @Environment(\.page) private var page
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    private static let steps = 4

    init(model: AppModel, step: Int) {
        self.model = model
        self._step = WrapperState(initialValue: step)
    }

    private var size: CGFloat { self.page.hero * self.scale }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("Step \(self.step + 1) of \(Self.steps)").font(.system(size: 14, weight: .medium)).foregroundStyle(.quiet)
            }
            .padding(.trailing, 28)
            .frame(height: PageMetrics.titlebar)

            Stage(model: self.model, heroEnd: self.heroEnd, progress: self.progress, standing: self.step == 0,
                  belowHeight: self.page.height * 0.52) { _ in
                if self.waitsForFirstWords {
                    KeySentence(model: self.model, ending: "and say hello", size: self.size) { self.heroEnd = $0 }
                } else {
                    HeroText(text: self.sentence, size: self.size, color: self.model.phase == .starting ? .quiet : .ink) { self.heroEnd = $0 }
                }
            } below: {
                self.below.padding(.bottom, 28)
            }
        }
        .onChange(of: self.model.microphone) { _, state in if state == .granted, self.step == 1 { self.advance() } }
        .onChange(of: self.model.typing) { _, state in if state == .granted, self.step == 2 { self.advance() } }
    }

    private var waitsForFirstWords: Bool {
        self.step == 3 && self.model.canDictate && !self.model.phase.isActive && self.model.latest == nil && self.model.typing == .granted
    }

    /// One share per step, so the line reaches the right edge when the first words are written.
    private var progress: CGFloat {
        let done = CGFloat(self.step) / CGFloat(Self.steps)
        guard self.step == 3 else { return done }
        if self.model.latest != nil { return 1 }
        let loading = self.model.packs.compactMap { if case let .downloading(value) = $0.state { CGFloat(value) } else { nil } }.max()
        return done + (self.model.canDictate ? 1 : loading ?? 0) * 0.125
    }

    private var sentence: String {
        switch self.step {
        case 0: return "Talk, and it writes"
        case 1: return self.model.microphone == .granted ? "\(Brand.name) can hear you" : "First, let \(Brand.name) hear you"
        case 2: return self.model.typing == .granted ? "\(Brand.name) can type for you" : "Now let it type for you"
        default:
            guard self.model.canDictate else { return PackChooser.sentence(self.model) }
            switch self.model.phase {
            case .starting: return "Getting ready"
            case .listening, .finishing: return self.model.draft.isEmpty ? "Go ahead" : self.model.draft
            default: return self.model.latest?.text ?? "Say hello"
            }
        }
    }

    @ViewBuilder private var below: some View {
        switch self.step {
        case 0:
            self.block("Press a key in any app, speak, and clean text appears at the cursor. All of it happens on this Mac, with no account and no cloud. The only thing \(Brand.name) downloads is the language you speak.") {
                Button("Set up \(Brand.name)") { self.advance() }.buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
            }
        case 1:
            self.block("The microphone is on only while you dictate. Whenever it is, this line turns orange and moves with your voice.") {
                switch self.model.microphone {
                case .granted: self.next
                case .denied:
                    Button("Open System Settings") { self.model.actions.openMicrophoneSettings() }.buttonStyle(.app(.primary))
                case .undecided:
                    Button("Allow microphone") { self.model.actions.requestMicrophone() }
                        .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
                }
            }
        case 2:
            VStack(alignment: .leading, spacing: 18) {
                self.explanation(TypingAccess.reason)
                if self.model.typing == .granted {
                    self.next
                } else {
                    TypingGuide(problem: self.model.typingProblem)
                    HStack(spacing: 8) {
                        Button("Open System Settings") { self.model.actions.requestTyping() }
                            .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
                        Button("Go on without it") { self.advance() }.buttonStyle(.app(.ghost))
                    }
                    Text(TypingAccess.without).font(.system(size: 13)).foregroundStyle(.quiet)
                }
            }
        default:
            if !self.model.canDictate {
                PackChooser(model: self.model)
            } else if self.model.latest != nil, !self.model.phase.isActive {
                self.block("That is all there is to it. It works the same way in every app.") {
                    Button("Start using \(Brand.name)") { self.model.preferences.welcomed = true }
                        .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
                }
            } else if self.model.phase.isActive {
                self.block(self.model.phase == .starting ? "Wait until the line turns orange." : "Stop when you are done, and watch the line come to rest.") {
                    Button("Stop") { self.model.actions.toggleDictation() }.buttonStyle(.app(.primary)).disabled(self.model.phase != .listening)
                }
            } else {
                self.block("Try it right here. You can pick another key in Settings.") {
                    Button("Start with the mouse") { self.model.actions.toggleDictation() }
                        .buttonStyle(.app(self.model.typing == .granted ? .secondary : .primary))
                    Button("Try later") { self.model.preferences.welcomed = true }.buttonStyle(.app(.ghost))
                }
            }
        }
    }

    private var next: some View {
        Button("Continue") { self.advance() }.buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
    }

    private func explanation(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.quiet)
            .frame(maxWidth: 600, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func block(_ text: String, @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            self.explanation(text)
            HStack(spacing: 8) { actions() }
        }
    }

    /// Steps that are already done are not shown.
    private func advance() {
        var next = self.step + 1
        if next == 1, self.model.microphone == .granted { next = 2 }
        if next == 2, self.model.typing == .granted { next = 3 }
        self.step = min(next, Self.steps - 1)
    }
}
