import Foundation

/// Finds the files in TalkspunCore's resource bundle.
///
/// SwiftPM's own `Bundle.module` looks beside the executable and in the build folder of the Mac that compiled it. A signed app
/// may only hold resources in Contents/Resources, so an installed copy would stop at launch. This looks in both places.
enum CoreResources {
    private final class Marker {}

    static func url(_ name: String, _ fileExtension: String) -> URL? {
        self.bundle?.url(forResource: name, withExtension: fileExtension)
    }

    private static let bundle: Bundle? = {
        let code = Bundle(for: Marker.self)
        // The command line tool can be started through a link outside the app.
        let tool = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        let folders = [
            Bundle.main.resourceURL, // the app
            tool?.deletingLastPathComponent().appendingPathComponent("Resources"), // a tool inside the app
            tool, // `swift run`
            code.resourceURL,
            code.bundleURL.deletingLastPathComponent(), // `swift test`
        ]
        return CoreResources.bundle(in: folders)
    }()

    static func bundle(in folders: [URL?]) -> Bundle? {
        folders.lazy.compactMap { $0?.appendingPathComponent("Talkspun_TalkspunCore.bundle") }.compactMap(Bundle.init(url:)).first
    }
}
