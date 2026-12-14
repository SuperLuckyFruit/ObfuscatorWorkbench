import CryptoKit
import Foundation
import JavaScriptCore
import WorkbenchModels

/// The distributed browser build runs in JavaScriptCore, with no shell,
/// npm installation or Node.js runtime. A repair never changes the signed app.
package enum ScriptComponent {
    package enum Location: Sendable, Equatable { case bundled, installed }
    package static let version = "5.12.0"
    static let sha256 = "388383bef0c29149a3801f8f88aca50a3dfa8bab4985d02ed211ba19f8e6ad82"
    static let relativePath = "ThirdParty/JavaScriptObfuscator/index.browser.js"
    static var installedURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ObfuscatorWorkbench/Components/javascript-obfuscator/\(version)/index.browser.js")
    }

    static func validate(_ data: Data) -> Bool {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    static func component(bundled: URL? = try? ResourceLocator.url(forRelativePath: relativePath),
                          installed: URL = installedURL) -> (Location, Data)? {
        for (location, url) in [(Location.bundled, bundled), (.installed, installed)] {
            guard let url, let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, (info.fileSize ?? Int.max) <= 4_000_000,
                  let data = try? Data(contentsOf: url), validate(data) else { continue }
            return (location, data)
        }
        return nil
    }

    package static var location: Location? { component()?.0 }

    package static func repair() async throws {
        let address = URL(string: "https://cdn.jsdelivr.net/npm/javascript-obfuscator@\(version)/dist/index.browser.js")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (url, response) = try await session.download(from: address)
        defer { try? FileManager.default.removeItem(at: url) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              let (_, data) = component(bundled: nil, installed: url) else { throw URLError(.cannotDecodeContentData) }
        try install(data, at: installedURL)
    }

    static func install(_ data: Data, at url: URL) throws {
        guard validate(data) else { throw URLError(.cannotDecodeContentData) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }

    static func run(source: String) -> String? {
        guard let (_, data) = component(), let context = JSContext() else { return nil }
        // The project source crosses the bridge as a string, never as program text.
        context.evaluateScript("var window = this, self = this;")
        context.evaluateScript(String(decoding: data, as: UTF8.self))
        guard context.exception == nil else { return nil }
        context.setObject(source, forKeyedSubscript: "workbenchInput" as NSString)
        let value = context.evaluateScript("JavaScriptObfuscator.obfuscate(workbenchInput).getObfuscatedCode()")
        guard context.exception == nil, let value, value.isString else { return nil }
        return value.toString()
    }
}
