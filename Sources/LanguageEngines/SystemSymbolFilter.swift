import Foundation
import WorkbenchModels

public struct SystemSymbolFilter: Sendable, Equatable {
    public let objcClasses: Set<String>
    public let objcSelectors: Set<String>
    public let objcSelectorFirstSegments: Set<String>
    public let objcSelectorLabels: Set<String>
    public let swiftSymbols: Set<String>
    public let thirdPartySDKPrefixes: [String]

    public init(
        objcClasses: Set<String>,
        objcSelectors: Set<String>,
        swiftSymbols: Set<String>,
        thirdPartySDKPrefixes: [String]
    ) {
        self.objcClasses = objcClasses
        self.objcSelectors = objcSelectors
        self.swiftSymbols = swiftSymbols
        self.thirdPartySDKPrefixes = thirdPartySDKPrefixes

        var firstSegments = Set<String>()
        var allLabels = Set<String>()
        for selector in objcSelectors {
            let parts = selector.split(separator: ":", omittingEmptySubsequences: false)
            if let first = parts.first, !first.isEmpty {
                firstSegments.insert(String(first))
            }
            for part in parts where !part.isEmpty {
                allLabels.insert(String(part))
            }
        }
        self.objcSelectorFirstSegments = firstSegments
        self.objcSelectorLabels = allLabels
    }

    public static func loadDefault() throws -> SystemSymbolFilter {
        let classes = try loadLineSet(fileName: "apple_objc_classes.txt")
        let selectors = try loadLineSet(fileName: "apple_objc_selectors.txt")
        let swiftSyms = try loadLineSet(fileName: "apple_swift_symbols.txt")
        let sdkPrefixes = try loadLineArray(fileName: "third_party_sdk_prefixes.txt")

        return SystemSymbolFilter(
            objcClasses: classes,
            objcSelectors: selectors,
            swiftSymbols: swiftSyms,
            thirdPartySDKPrefixes: sdkPrefixes
        )
    }

    public static let shared: SystemSymbolFilter = {
        (try? loadDefault()) ?? SystemSymbolFilter(
            objcClasses: fallbackObjCClasses,
            objcSelectors: fallbackObjCSelectors,
            swiftSymbols: fallbackSwiftSymbols,
            thirdPartySDKPrefixes: []
        )
    }()

    public func isSystemSymbol(_ name: String, language: SymbolLanguage) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        if Self.universalReservedNames.contains(trimmed) {
            return true
        }

        // Apple system prefixes (NS*, UI*, CG*, CF*, CA*, CI*, SK*, WK*, AV*, CL*, MK*, UN*, CN*, EK*, CK*, MTL*, PH*, LA*, OS_*)
        if hasAppleSystemTypePrefix(trimmed) {
            return true
        }

        switch language {
        case .objc:
            if Self.objcKeywords.contains(trimmed)
                || Self.cKeywords.contains(trimmed)
                || objcClasses.contains(trimmed)
                || isSystemSelector(trimmed)
                || swiftSymbols.contains(trimmed) {
                return true
            }
            // Also check property setter form `setFoo:` -> `foo`
            if trimmed.hasPrefix("set"), trimmed.hasSuffix(":"), trimmed.count > 4 {
                let start = trimmed.index(trimmed.startIndex, offsetBy: 3)
                let end = trimmed.index(before: trimmed.endIndex)
                let body = String(trimmed[start..<end])
                if let first = body.first {
                    let propName = first.lowercased() + body.dropFirst()
                    if objcSelectors.contains(propName) || Self.commonSystemParameterLabels.contains(propName) {
                        return true
                    }
                }
            }
            return false

        case .swift:
            if Self.swiftKeywords.contains(trimmed)
                || swiftSymbols.contains(trimmed)
                || objcClasses.contains(trimmed)
                || Self.commonSystemParameterLabels.contains(trimmed) {
                return true
            }
            let base = trimmed.split(separator: "(").first.map(String.init) ?? trimmed
            if Self.swiftKeywords.contains(base) || swiftSymbols.contains(base) {
                return true
            }
            return false

        case .cCpp:
            return Self.cKeywords.contains(trimmed)
                || Self.cppKeywords.contains(trimmed)
                || Self.cStandardFunctions.contains(trimmed)
                || Self.reactNativeBridgeMacros.contains(trimmed)
                || objcClasses.contains(trimmed)

        case .dart:
            return Self.dartKeywords.contains(trimmed)
                || Self.dartStandardTypesAndHooks.contains(trimmed)

        case .jsTs:
            return Self.jsTsKeywords.contains(trimmed)
                || Self.jsTsGlobals.contains(trimmed)

        case .csharp:
            return Self.csharpKeywords.contains(trimmed)
                || Self.unityLifecycleAndRuntimeSymbols.contains(trimmed)

        case .lua:
            return Self.luaKeywords.contains(trimmed)
                || Self.luaGlobals.contains(trimmed)
        }
    }

    public func isSystemSelector(_ selector: String) -> Bool {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        if objcSelectors.contains(trimmed) || Self.commonSystemParameterLabels.contains(trimmed) {
            return true
        }
        // Check stripped colon form or individual selector parts for single-part system labels like `attributes:`
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
        if parts.count == 1, let only = parts.first {
            if objcSelectors.contains(only) || objcSelectors.contains(only + ":") || Self.commonSystemParameterLabels.contains(only) {
                return true
            }
        }
        // Multi-part selector: if ALL parts are standard Apple parameter labels (or starts with UIKit/Foundation delegate prefixes)
        if let first = parts.first {
            if Self.objcSystemSelectorPrefixes.contains(where: { first.hasPrefix($0) }) {
                return true
            }
            if objcSelectors.contains(trimmed) {
                return true
            }
        }
        if !parts.isEmpty && parts.allSatisfy({ Self.commonSystemParameterLabels.contains($0) || objcSelectorLabels.contains($0) }) {
            // Only treat multi-part as system if the full selector is known or starts with a system prefix/setter.
            if parts.count == 1 {
                return true
            }
        }
        return false
    }

    public func isSystemSelectorLabel(_ label: String) -> Bool {
        let clean = label.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        return Self.commonSystemParameterLabels.contains(clean)
            || objcSelectors.contains(clean)
            || objcSelectors.contains(clean + ":")
    }

    public func detectThirdPartySDKPrefix(for symbolOrName: String) -> String? {
        for prefix in thirdPartySDKPrefixes {
            if symbolOrName == prefix || symbolOrName.hasPrefix(prefix) {
                return prefix
            }
        }
        return nil
    }

    public func detectThirdPartySDKs(in sourceText: String) -> [String] {
        var found = Set<String>()
        let sdkSet = Set(thirdPartySDKPrefixes.filter { !$0.isEmpty })
        guard !sdkSet.isEmpty else { return [] }
        let pattern = #"(?:^|\n)\s*(?:@testable\s+)?(?:import|@import)\s+([A-Za-z0-9_]+)|#import\s*<([A-Za-z0-9_]+)/"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = sourceText as NSString
            for match in regex.matches(in: sourceText, range: NSRange(location: 0, length: ns.length)) {
                let moduleName: String
                if match.range(at: 1).location != NSNotFound {
                    moduleName = ns.substring(with: match.range(at: 1))
                } else if match.range(at: 2).location != NSNotFound {
                    moduleName = ns.substring(with: match.range(at: 2))
                } else {
                    continue
                }
                if sdkSet.contains(moduleName) {
                    found.insert(moduleName)
                }
            }
        }
        return found.sorted()
    }

    // MARK: - Private Loaders & Sets

    private func hasAppleSystemTypePrefix(_ name: String) -> Bool {
        guard name.count >= 3 else { return false }
        let prefixes = [
            "NS", "UI", "CG", "CF", "CA", "CI", "SK", "WK", "AV", "CL", "MK",
            "UN", "CN", "EK", "CK", "MTL", "PH", "LA", "SC", "SEC", "OS_",
            "CLL", "CM", "CT", "CV", "GLK", "HK", "PK", "SL", "TW", "VN", "AR"
        ]
        for p in prefixes where name.hasPrefix(p) {
            if objcClasses.contains(name) || swiftSymbols.contains(name) {
                return true
            }
            // Common C/ObjC Apple types like CGRect, CGFloat, CFTypeRef, NSInteger, UIEdgeInsets, etc.
            if name.hasPrefix("CG") || name.hasPrefix("CF") || name.hasPrefix("NS") || name.hasPrefix("UI") {
                if Self.appleCorePrimitives.contains(name) {
                    return true
                }
            }
        }
        return false
    }

    private static func loadLineSet(fileName: String) throws -> Set<String> {
        Set(try loadLineArray(fileName: fileName))
    }

    private static func loadLineArray(fileName: String) throws -> [String] {
        let url = try ResourceLocator.systemSymbolListURL(named: fileName)
        let content = try String(contentsOf: url, encoding: .utf8)
        return content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    static let universalReservedNames: Set<String> = [
        "main", "self", "Self", "super", "nil", "null", "NULL", "true", "false",
        "YES", "NO", "id", "Class", "SEL", "IMP", "BOOL", "void", "char", "int",
        "short", "long", "float", "double", "bool", "size_t", "ssize_t",
        "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t",
        "instancetype", "NSInteger", "NSUInteger", "CGFloat", "NSTimeInterval",
        "CodingKeys", "CodingKey", "from", "to", "in", "of", "at", "by", "with", "for", "and", "or",
        "_"
    ]

    static let appleCorePrimitives: Set<String> = [
        "CGRect", "CGPoint", "CGSize", "CGVector", "CGAffineTransform", "CGFloat",
        "UIEdgeInsets", "NSDirectionalEdgeInsets", "UIOffset", "NSRange", "NSInteger",
        "NSUInteger", "NSTimeInterval", "NSComparisonResult", "NSZone", "CFIndex",
        "CFStringRef", "CFDataRef", "CFDictionaryRef", "CFArrayRef", "CFTypeRef",
        "UIApplicationMain", "NSStringFromClass", "NSClassFromString",
        "NSStringFromSelector", "NSSelectorFromString", "NSLog"
    ]

    static let commonSystemParameterLabels: Set<String> = [
        "init", "dealloc", "new", "copy", "mutableCopy", "attributes", "forKey", "forKeyPath",
        "withObject", "withFrame", "withCoder", "coder", "nibName", "bundle", "options",
        "error", "completion", "completionHandler", "animated", "sender", "indexPath",
        "reuseIdentifier", "identifier", "encoding", "atomically", "userInfo", "object",
        "name", "selector", "target", "action", "forControlEvents", "forState",
        "from", "to", "into", "using", "with", "of", "by", "at", "in", "on", "toFile", "toURL",
        "contentsOfFile", "contentsOfURL", "withFormat", "withString", "withData",
        "description", "debugDescription", "hash", "isEqual", "superclass", "class",
        "respondsToSelector", "conformsToProtocol", "isKindOfClass", "isMemberOfClass",
        "performSelector", "valueForKey", "setValue", "valueForKeyPath",
        "didFinishLaunchingWithOptions", "viewDidLoad", "viewWillAppear", "viewDidAppear",
        "viewWillDisappear", "viewDidDisappear", "awakeFromNib", "prepareForSegue",
        "window", "rootViewController", "delegate", "dataSource", "frame", "bounds",
        "title", "text", "image", "mainScreen", "makeKeyAndVisible", "shared", "main", "default"
    ]

    static let objcSystemSelectorPrefixes: [String] = [
        "initWith", "application:", "scene:", "tableView:", "collectionView:",
        "webView:", "userContentController:", "locationManager:", "scrollView",
        "textField", "textView", "pickerView", "gestureRecognizer", "navigationController:"
    ]

    static let objcKeywords: Set<String> = [
        "interface", "implementation", "protocol", "end", "property", "synthesize",
        "dynamic", "class", "selector", "encode", "defs", "synchronized", "try",
        "catch", "finally", "throw", "autoreleasepool", "available", "compatibility_alias",
        "optional", "required", "public", "private", "protected", "package",
        "nonatomic", "atomic", "strong", "weak", "copy", "assign", "retain",
        "unsafe_unretained", "readonly", "readwrite", "getter", "setter",
        "nullable", "nonnull", "null_resettable", "null_unspecified",
        "NS_ASSUME_NONNULL_BEGIN", "NS_ASSUME_NONNULL_END",
        "IBOutlet", "IBAction", "IBInspectable", "IB_DESIGNABLE",
        "NS_ENUM", "NS_OPTIONS", "NS_CLOSED_ENUM", "NS_SWIFT_NAME", "NS_UNAVAILABLE",
        "__weak", "__strong", "__unsafe_unretained", "__autoreleasing", "__block", "__bridge",
        "__bridge_retained", "__bridge_transfer", "oneway", "inout", "bycopy", "byref",
        "RCT_EXPORT_MODULE", "RCT_EXPORT_METHOD", "RCT_EXTERN_MODULE",
        "RCT_EXTERN_METHOD", "RCT_EXPORT_VIEW_PROPERTY", "RCT_REMAP_METHOD",
        "RCT_CUSTOM_VIEW_PROPERTY", "RCT_EXPORT_BLOCKING_SYNCHRONOUS_METHOD",
        "RCT_REMAP_BLOCKING_SYNCHRONOUS_METHOD", "RCT_EXTERN_REMAP_METHOD"
    ]

    public static let reactNativeBridgeMacros: Set<String> = [
        "RCT_EXPORT_MODULE", "RCT_EXPORT_METHOD", "RCT_EXTERN_MODULE",
        "RCT_EXTERN_METHOD", "RCT_EXPORT_VIEW_PROPERTY", "RCT_REMAP_METHOD",
        "RCT_CUSTOM_VIEW_PROPERTY", "RCT_EXPORT_BLOCKING_SYNCHRONOUS_METHOD",
        "RCT_REMAP_BLOCKING_SYNCHRONOUS_METHOD", "RCT_EXTERN_REMAP_METHOD"
    ]

    static let cKeywords: Set<String> = [
        "auto", "break", "case", "char", "const", "continue", "default", "do",
        "double", "else", "enum", "extern", "float", "for", "goto", "if",
        "inline", "int", "long", "register", "restrict", "return", "short",
        "signed", "sizeof", "static", "struct", "switch", "typedef", "union",
        "unsigned", "void", "volatile", "while", "_Bool", "_Complex", "_Imaginary",
        "define", "undef", "include", "import", "ifdef", "ifndef", "elif", "endif",
        "pragma", "defined", "FILE", "LINE", "FUNC", "PRETTY_FUNCTION"
    ]

    static let cppKeywords: Set<String> = [
        "alignas", "alignof", "and", "and_eq", "asm", "bitand", "bitor", "bool",
        "catch", "char8_t", "char16_t", "char32_t", "class", "compl", "concept",
        "consteval", "constexpr", "constinit", "const_cast", "co_await", "co_return",
        "co_yield", "decltype", "delete", "dynamic_cast", "explicit", "export",
        "false", "friend", "mutable", "namespace", "new", "noexcept", "not", "not_eq",
        "nullptr", "operator", "or", "or_eq", "private", "protected", "public",
        "reinterpret_cast", "requires", "static_assert", "static_cast", "template",
        "this", "thread_local", "throw", "true", "try", "typeid", "typename",
        "using", "virtual", "wchar_t", "xor", "xor_eq", "override", "final",
        "std", "string", "vector", "map", "unordered_map", "set", "shared_ptr", "unique_ptr"
    ]

    static let cStandardFunctions: Set<String> = [
        "printf", "fprintf", "sprintf", "snprintf", "malloc", "calloc", "realloc",
        "free", "memcpy", "memmove", "memset", "memcmp", "strlen", "strcmp",
        "strncmp", "strcpy", "strncpy", "strcat", "strncat", "abort", "exit",
        "atoi", "atol", "strtol", "strtod", "fopen", "fclose", "fread", "fwrite",
        "dispatch_async", "dispatch_sync", "dispatch_once", "dispatch_get_main_queue",
        "dispatch_get_global_queue", "dispatch_after", "objc_msgSend",
        "objc_getAssociatedObject", "objc_setAssociatedObject"
    ]

    static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
        "func", "import", "init", "inout", "internal", "let", "open", "operator",
        "private", "precedencegroup", "protocol", "public", "rethrows", "static",
        "struct", "subscript", "typealias", "var", "break", "case", "catch",
        "continue", "default", "defer", "do", "else", "fallthrough", "for", "guard",
        "if", "in", "repeat", "return", "throw", "switch", "where", "while",
        "Any", "as", "false", "is", "nil", "self", "Self", "super", "throws",
        "true", "try", "async", "await", "actor", "some", "any", "consuming",
        "borrowing", "nonisolated", "isolated", "sending", "package", "macro",
        "override", "final", "mutating", "nonmutating", "convenience", "required",
        "dynamic", "weak", "unowned", "lazy", "indirect", "optional", "infix",
        "prefix", "postfix", "didSet", "willSet", "get", "set", "objc", "objcMembers",
        "MainActor", "Sendable", "Codable", "Decodable", "Encodable", "CodingKey", "CodingKeys",
        "encode", "init", "from", "to", "container", "decode", "decodeIfPresent",
        "encodeIfPresent", "singleValueContainer", "unkeyedContainer", "nestedContainer"
    ]

    static let dartKeywords: Set<String> = [
        "abstract", "as", "assert", "async", "await", "base", "break", "case",
        "catch", "class", "const", "continue", "covariant", "default", "deferred",
        "do", "dynamic", "else", "enum", "export", "extends", "extension",
        "external", "factory", "false", "final", "finally", "for", "Function",
        "get", "hide", "if", "implements", "import", "in", "interface", "is",
        "late", "library", "mixin", "new", "null", "of", "on", "operator", "part",
        "required", "rethrow", "return", "sealed", "set", "show", "static", "super",
        "switch", "sync", "this", "throw", "true", "try", "type", "typedef", "var",
        "void", "when", "with", "while", "yield", "override", "pragma", "vm"
    ]

    static let dartStandardTypesAndHooks: Set<String> = [
        "Object", "String", "int", "double", "num", "bool", "List", "Map", "Set",
        "Iterable", "Future", "Stream", "Duration", "DateTime", "Uri", "RegExp",
        "Exception", "Error", "StackTrace", "Type", "Symbol", "Function", "Never",
        "Widget", "StatelessWidget", "StatefulWidget", "State", "BuildContext",
        "Key", "GlobalKey", "UniqueKey", "ValueKey", "Container", "Scaffold",
        "AppBar", "Text", "Column", "Row", "Stack", "ListView", "MaterialApp",
        "CupertinoApp", "MethodChannel", "EventChannel", "BasicMessageChannel",
        "invokeMethod", "setMethodCallHandler", "runApp", "build", "initState",
        "dispose", "didChangeDependencies", "didUpdateWidget", "setState",
        "toString", "hashCode", "runtimeType", "print",
        "debugPrint", "utf8", "decode", "encode", "jsonDecode", "jsonEncode"
    ]

    static let jsTsKeywords: Set<String> = [
        "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "enum", "export", "extends", "false",
        "finally", "for", "function", "if", "implements", "import", "in",
        "instanceof", "interface", "let", "new", "null", "package", "private",
        "protected", "public", "return", "static", "super", "switch", "this",
        "throw", "true", "try", "typeof", "var", "void", "while", "with", "yield",
        "async", "as", "from", "of", "type", "namespace", "declare", "readonly",
        "abstract", "keyof", "infer", "never", "unknown", "any", "string",
        "number", "boolean", "symbol", "bigint", "object", "undefined"
    ]

    static let jsTsGlobals: Set<String> = [
        "window", "document", "navigator", "location", "history", "screen",
        "console", "log", "warn", "error", "info", "debug",
        "JSON", "parse", "stringify", "Math", "Array", "Object", "String",
        "Number", "Boolean", "Symbol", "BigInt", "Date", "RegExp", "Error",
        "TypeError", "RangeError", "SyntaxError", "Map", "Set", "WeakMap", "WeakSet",
        "Promise", "resolve", "reject", "then", "catch", "finally", "all",
        "Proxy", "Reflect", "Intl", "Uint8Array", "Int32Array", "ArrayBuffer",
        "DataView", "TextDecoder", "TextEncoder", "setTimeout", "clearTimeout",
        "setInterval", "clearInterval", "requestAnimationFrame", "fetch", "Headers",
        "Request", "Response", "URL", "URLSearchParams", "FormData", "Blob",
        "eval", "parseInt", "parseFloat", "isNaN", "isFinite", "encodeURIComponent",
        "decodeURIComponent", "encodeURI", "decodeURI", "atob", "btoa",
        "globalThis", "self", "module", "exports", "require", "process", "Buffer",
        "webkit", "messageHandlers", "postMessage", "NativeModules", "JSExport",
        "uni", "plus", "wx", "getApp", "getCurrentPages", "Page", "App", "Component",
        "length", "push", "pop", "shift", "unshift", "slice", "splice", "join",
        "split", "replace", "match", "indexOf", "includes", "map", "filter",
        "reduce", "forEach", "find", "some", "every", "keys", "values", "entries",
        "assign", "create", "defineProperty", "prototype", "constructor", "toString",
        "valueOf", "hasOwnProperty", "fromCharCode", "charCodeAt", "charAt", "trim",
        "default", "data", "methods", "computed", "watch", "props", "mounted", "created"
    ]

    static let csharpKeywords: Set<String> = [
        "abstract", "as", "base", "bool", "break", "byte", "case", "catch", "char",
        "checked", "class", "const", "continue", "decimal", "default", "delegate",
        "do", "double", "else", "enum", "event", "explicit", "extern", "false",
        "finally", "fixed", "float", "for", "foreach", "goto", "if", "implicit",
        "in", "int", "interface", "internal", "is", "lock", "long", "namespace",
        "new", "null", "object", "operator", "out", "override", "params", "private",
        "protected", "public", "readonly", "ref", "return", "sbyte", "sealed",
        "short", "sizeof", "stackalloc", "static", "string", "struct", "switch",
        "this", "throw", "true", "try", "typeof", "uint", "ulong", "unchecked",
        "unsafe", "ushort", "using", "virtual", "void", "volatile", "while",
        "var", "dynamic", "async", "await", "get", "set", "value", "yield", "partial"
    ]

    static let unityLifecycleAndRuntimeSymbols: Set<String> = [
        "UnityEngine", "UnityEditor", "System", "Collections", "Generic", "Text",
        "MonoBehaviour", "ScriptableObject", "GameObject", "Transform", "Component",
        "Vector2", "Vector3", "Vector4", "Quaternion", "Color", "Rect", "Mathf",
        "Debug", "Log", "LogWarning", "LogError", "Time", "Input", "PlayerPrefs",
        "Application", "SceneManager", "Resources", "AssetBundle", "Coroutine",
        "IEnumerator", "List", "Dictionary", "Action", "Func", "Task",
        "DllImport", "MonoPInvokeCallback", "SerializeField", "NonSerialized",
        "Header", "Range", "Tooltip", "RequireComponent", "Preserve",
        "UnitySendMessage", "Marshal", "IntPtr", "Encoding", "UTF8", "GetString",
        "ToString", "Equals", "GetHashCode", "GetType", "Main"
    ]

    static let luaKeywords: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
        "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return",
        "then", "true", "until", "while"
    ]

    static let luaGlobals: Set<String> = [
        "_G", "_VERSION", "assert", "collectgarbage", "dofile", "error", "getmetatable",
        "ipairs", "load", "loadfile", "next", "pairs", "pcall", "print", "rawequal",
        "rawget", "rawlen", "rawset", "require", "select", "setmetatable", "tonumber",
        "tostring", "type", "xpcall", "string", "table", "math", "io", "os", "debug",
        "coroutine", "utf8", "package", "self", "cc", "tolua", "jsb", "xlua", "CS",
        "slua"
    ]

    private static let fallbackObjCClasses: Set<String> = [
        "NSObject", "NSString", "NSArray", "NSDictionary", "NSData", "NSNumber",
        "UIApplication", "UIResponder", "UIWindow", "UIViewController", "UIView",
        "UIScreen", "WKWebView"
    ]

    private static let fallbackObjCSelectors: Set<String> = [
        "init", "initWithFrame:", "dealloc", "new", "copy", "attributes",
        "application:didFinishLaunchingWithOptions:", "viewDidLoad", "mainScreen",
        "makeKeyAndVisible"
    ]

    private static let fallbackSwiftSymbols: Set<String> = [
        "String", "Int", "Bool", "Double", "Float", "Array", "Dictionary", "Set",
        "Optional", "Result", "Codable", "Decodable", "Encodable", "CodingKey",
        "CodingKeys", "NSObject", "Foundation", "UIKit", "SwiftUI"
    ]
}
