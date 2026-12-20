import Foundation

public struct ScriptCommand: Equatable, Sendable {
    public static let prefix = "script:"

    /// An override uses its original catalog key for hotkeys, usage and aliases.
    public static func commandID(_ key: String) -> String {
        LuaPlugin.ids.contains(key) ? key : prefix + key
    }

    public enum Output: String, CaseIterable, Sendable {
        case silent, copy, paste, show, notify, items, search
    }

    public let name: String
    public var description: String? = nil
    public var semanticDescription: String {
        if let description { return "\(name): \(description)" }
        return CommandDescriptions.script(name: name)
    }
    public let run: String
    public let symbol: String?
    public let argument: String?
    public let output: Output
    public let cwd: String?
    public let timeout: TimeInterval
    public let confirm: Bool
    public var isList: Bool { output == .items || output == .search }
    var lua: LuaCommands.Module? = nil

    /// Quotes the expansion as one shell word. The query itself stays out of the shell source.
    var shellCommand: String { run.replacingOccurrences(of: "{query}", with: "\"${RAYMARCH_QUERY}\"") }

    static func parse(_ value: TOMLValue?) throws -> [String: ScriptCommand] {
        guard let value else { return [:] }
        guard let scripts = value.table else { throw ConfigError("'scripts' must be a table") }
        var commands: [String: ScriptCommand] = [:]
        for id in scripts.keys.sorted() {
            let path = "scripts.\(id)"
            guard !id.isEmpty, id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }) else {
                throw ConfigError("'\(path)' has an invalid id. Use letters, digits, '_' or '-'")
            }
            guard let table = scripts[id]?.table else { throw ConfigError("'\(path)' must be a table") }

            let keys: Set<String> = ["name", "description", "run", "symbol", "argument", "output", "cwd", "timeout", "confirm"]
            if let unknown = table.keys.sorted().first(where: { !keys.contains($0) }) {
                throw ConfigError("unknown script setting '\(path).\(unknown)'")
            }

            func read<T>(_ key: String, as field: KeyPath<TOMLValue, T?>, expected: String) throws -> T? {
                guard let value = table[key] else { return nil }
                guard let result = value[keyPath: field] else {
                    throw ConfigError("'\(path).\(key)' must be \(expected)")
                }
                return result
            }

            func string(_ key: String) throws -> String? {
                guard let value = try read(key, as: \.string, expected: "a string") else { return nil }
                guard !value.contains("\0"), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigError("'\(path).\(key)' must be a non-empty string without null characters")
                }
                return value
            }

            guard let run = try string("run") else { throw ConfigError("missing '\(path).run'") }
            let outputName = try string("output") ?? "silent"
            guard let output = Output(rawValue: outputName) else {
                let choices = Output.allCases.map(\.rawValue).joined(separator: ", ")
                throw ConfigError("'\(path).output' must be one of \(choices)")
            }
            let timeout = try read("timeout", as: \.double, expected: "a number of seconds") ?? 30
            guard timeout.isFinite, timeout > 0 else {
                throw ConfigError("'\(path).timeout' must be a finite number greater than zero")
            }

            commands[id] = try ScriptCommand(name: string("name") ?? id, description: string("description"),
                                             run: run, symbol: string("symbol"),
                                             argument: string("argument"), output: output, cwd: string("cwd"),
                                             timeout: timeout, confirm: read("confirm", as: \.bool, expected: "a boolean") ?? false)
        }
        return commands
    }
}

/// A structured result opens a web link, copies text, runs a program, or opens a page of its own.
/// `preview`, `image` and `info` fill the detail pane beside the list. `open` makes Enter show a page:
/// the same command runs again with `open` as its query, and the close key comes back to this list.
public struct ScriptItem: Decodable, Sendable {
    public let title: String
    public let label: String?
    public let detail: String?
    public let url: URL?

    public let symbol: String?
    public let actions: [Action]?
    /// Text for the detail pane, when it should differ from the one-line `detail`.
    public let preview: String?
    /// An image file for the detail pane (PNG, JPEG, PDF, TIFF…), shown above `info`.
    public let image: String?
    /// Label and value rows under "Information" in the detail pane.
    public let info: [Info]?
    /// A page to open with Enter: the command's query for it.
    public let open: String?

    public struct Info: Decodable, Sendable {
        public let label: String
        public let value: String
    }

    public struct Action: Decodable, Sendable {
        public let title: String
        public let url: URL?
        public let copy: String?
        /// A program and its arguments, run without a shell; its output is ignored.
        public let run: [String]?
        /// A page to open: the command's query for it, as for an item's `open`.
        public let open: String?
    }

    public var imageURL: URL? {
        guard let image, image.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: image)
    }

    public static func decode(_ text: String) throws -> [ScriptItem] {
        let items = try JSONDecoder().decode([ScriptItem].self, from: Data(text.utf8))
        for item in items {
            guard !item.title.isEmpty else { throw ConfigError("Missing item title") }
            for action in item.actions ?? [] {
                let kinds = [action.url != nil, action.copy != nil, action.run != nil, action.open != nil].filter { $0 }.count
                guard !action.title.isEmpty, kinds == 1 else {
                    throw ConfigError("Expected an action title and one of url, copy, run or open")
                }
                if let run = action.run {
                    guard let program = run.first, program.hasPrefix("/") else {
                        throw ConfigError("An action's run must start with a program's full path, in \(item.title)")
                    }
                }
            }
            for url in [item.url].compactMap({ $0 }) + (item.actions ?? []).compactMap(\.url) {
                guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                      url.host?.isEmpty == false else { throw ConfigError("Invalid web address for \(item.title)") }
            }
            if let image = item.image, !image.hasPrefix("/") {
                throw ConfigError("An item's image must be a full file path, in \(item.title)")
            }
        }
        return items
    }
}
