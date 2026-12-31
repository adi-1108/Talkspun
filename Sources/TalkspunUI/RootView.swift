// The window: five words in the title bar, one page below, and the welcome steps on the first run.
import AppKit
import SwiftUI
import TalkspunModel

public struct RootView: View {
    @Bindable private var model: AppModel
    @WrapperState private var opened: UUID?
    @WrapperState private var searchRequest = 0
    private let welcomeStep: Int

    /// `welcomeStep` lets the preview open the first run at any step.
    public init(model: AppModel, welcomeStep: Int = 0) {
        self.model = model
        self.welcomeStep = welcomeStep
    }

    public static let minimumSize = CGSize(width: 760, height: 520)

    public var body: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                if self.model.preferences.welcomed {
                    // In front, because scroll views reach up under the title bar and would take the clicks.
                    TitleWords(model: self.model).frame(height: PageMetrics.titlebar).zIndex(1)
                    self.page
                } else {
                    WelcomeView(model: self.model, step: self.welcomeStep)
                }
            }
            .environment(\.page, PageMetrics(width: area.size.width, height: area.size.height))
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .ignoresSafeArea()
        .background(Color.paper.ignoresSafeArea())
        .background(WindowSetup(appearance: self.model.preferences.appearance))
        .background { if self.model.preferences.welcomed { self.shortcuts } }
        .tint(.ink)
        .modifier(CalmMotion())
    }

    @ViewBuilder private var page: some View {
        switch self.model.page {
        case .dictate:
            DictateView(model: self.model) { id in
                self.opened = id
                self.model.page = .transcripts
            }
        case .transcripts: TranscriptsView(model: self.model, opened: self.$opened, searchRequest: self.searchRequest)
        case .vocabulary: VocabularyView(model: self.model)
        case .files: FilesView(model: self.model)
        case .settings: SettingsView(model: self.model)
        }
    }

    /// Command keys work in any host, whether or not the app also lists them in its menus.
    private var shortcuts: some View {
        Group {
            ForEach(Array(AppModel.Page.allCases.enumerated()), id: \.element) { index, page in
                Button(page.title) { self.model.page = page }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button("Settings") { self.model.page = .settings }.keyboardShortcut(",", modifiers: .command)
            Button("Search transcripts") {
                self.model.page = .transcripts
                self.searchRequest += 1
            }
            .keyboardShortcut("f", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

extension AppModel.Page {
    var title: String {
        switch self {
        case .dictate: "Dictate"
        case .transcripts: "Transcripts"
        case .vocabulary: "Vocabulary"
        case .files: "Files"
        case .settings: "Settings"
        }
    }
}

private struct TitleWords: View {
    @Bindable var model: AppModel
    @Namespace private var line

    var body: some View {
        HStack(spacing: 22) {
            ForEach(AppModel.Page.allCases, id: \.self) { page in
                if page == .settings { Spacer() }
                self.word(page)
            }
        }
        // Clear of the window buttons.
        .padding(.leading, 96)
        .padding(.trailing, 28)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pages")
    }

    private func word(_ page: AppModel.Page) -> some View {
        let chosen = self.model.page == page
        // The microphone can be live while another page is open, so its word carries the colour.
        let live = page == .dictate && self.model.phase == .listening
        return Button {
            withAnimation(.settle) { self.model.page = page }
        } label: {
            Text(page.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(live ? .ember : chosen ? .ink : .quiet)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    if chosen {
                        Rectangle().fill(live ? Color.ember : .ink).frame(height: 2)
                            .matchedGeometryEffect(id: "line", in: self.line)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Lets the page run under a clear title bar that is tall enough for the words, and applies the chosen appearance.
private struct WindowSetup: NSViewRepresentable {
    var appearance: Preferences.Appearance

    func makeNSView(context: Context) -> SetupView { SetupView() }
    func updateNSView(_ view: SetupView, context: Context) {
        view.appearanceChoice = self.appearance
        view.schedule()
    }

    final class SetupView: NSView {
        var appearanceChoice = Preferences.Appearance.system

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            self.schedule()
        }

        /// Style changes must not happen inside SwiftUI's layout pass.
        func schedule() {
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        private func apply() {
            guard let window = self.window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = Palette.paper
            if window.toolbar == nil {
                // An empty toolbar gives the title bar its height and centers the window buttons in it.
                window.toolbar = NSToolbar()
                window.toolbarStyle = .unified
            }
            let wanted = self.appearanceChoice.native
            if window.appearance?.name != wanted?.name { window.appearance = wanted }
        }
    }
}

extension Preferences.Appearance {
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
