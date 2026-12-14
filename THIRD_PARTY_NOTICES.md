# Third-party notices

The [MIT license](LICENSE) applies to the original work in this repository. The following components retain their own licenses.

## javascript-obfuscator 5.12.0

The desktop app includes the upstream browser distribution from [javascript-obfuscator on npm](https://www.npmjs.com/package/javascript-obfuscator/v/5.12.0). It runs locally in JavaScriptCore.

| File | Purpose |
| --- | --- |
| [index.browser.js](Resources/ThirdParty/JavaScriptObfuscator/index.browser.js) | Unmodified browser distribution |
| [LICENSE.txt](Resources/ThirdParty/JavaScriptObfuscator/LICENSE.txt) | BSD 2-Clause license and copyright notice |
| [THIRD_PARTY_NOTICES.txt](Resources/ThirdParty/JavaScriptObfuscator/THIRD_PARTY_NOTICES.txt) | Upstream tarball URL, SHA-256 and dependency notices |

The SHA-256 of the browser bundle is `388383bef0c29149a3801f8f88aca50a3dfa8bab4985d02ed211ba19f8e6ad82`. Keep this distribution and its notices together. The macOS application includes them under `Contents/Resources/Resources/ThirdParty/JavaScriptObfuscator/`. When updating, review transitive licenses, refresh the notices and update the checksum in [ScriptComponent.swift](Sources/LanguageEngines/ScriptComponent.swift).

## Other resources

- [generate_visual_assets.swift](Scripts/generate_visual_assets.swift) draws the app icon and illustrations with Core Graphics and AppKit. The screenshots in the documentation use demonstration data.
- The vocabulary, HTML report template and symbol lists are under [Resources](Resources). API identifiers, product names and SDK names identify the respective platforms and libraries. The local rules are heuristics and can become outdated.
- The test iOS project in [Tests/Fixtures](Tests/Fixtures) builds locally. No customer IPA or developer signing material is provided.
- Apple SDKs, Xcode, system frameworks and optional command-line tools remain separate installations. Their respective terms apply. No endorsement by Apple or any other named vendor is implied.
