import Foundation

/// Generates Swift Testing source with one suite per `.scenario` file and one test per `SCENARIO`,
/// named with the scenario's own title. Each generated test only names the scenario (file + line);
/// the scenario itself is read from the text file at test time, so the files stay the only source.
public enum AcceptanceTestSource {
    public struct File: Sendable {
        public var name: String
        public var text: String

        public init(name: String, text: String) {
            self.name = name
            self.text = text
        }
    }

    /// `runFunction` is called as `await runFunction(file: "<name>", line: <n>)`; codec tables
    /// (`Specs/codec/*.md`) get one test per row, calling `codecFunction` the same way.
    public static func generate(
        files: [File], codecFiles: [File] = [],
        runFunction: String = "runScenario", codecFunction: String = "runCodecRow"
    ) -> String {
        var out = """
            // Generated from Specs/scenarios by the AcceptanceTestsGenerator plugin. Do not edit.
            import Testing

            """
        for file in files.sorted(by: { $0.name < $1.name }) {
            let suiteName = (file.name as NSString).deletingPathExtension
            out += "\n@Suite(\(literal(suiteName)))\n"
            out += "struct \(identifier(suiteName)) {\n"
            do {
                let scenarios = try ScenarioParser.parse(file.text, file: file.name)
                for (index, scenario) in scenarios.enumerated() {
                    out += """
                            @Test(\(literal(scenario.title))) @MainActor
                            func scenario\(index + 1)() async {
                                await \(runFunction)(file: \(literal(file.name)), line: \(scenario.line))
                            }

                        """
                }
            } catch {
                // A broken file still shows up, as a failing test that reports the parse error.
                out += """
                        @Test("⚠ file does not parse") @MainActor
                        func parseError() async {
                            await \(runFunction)(file: \(literal(file.name)), line: 0)
                        }

                    """
            }
            out += "}\n"
        }
        for file in codecFiles.sorted(by: { $0.name < $1.name }) {
            let base = (file.name as NSString).deletingPathExtension
            out += "\n@Suite(\(literal("codec/" + base)))\n"
            out += "struct \(identifier("codec_" + base)) {\n"
            for (index, row) in MarkdownTable.rows(file.text).enumerated() {
                out += """
                        @Test(\(literal(row["case"]))) @MainActor
                        func row\(index + 1)() async {
                            await \(codecFunction)(file: \(literal(file.name)), line: \(row.line))
                        }

                    """
            }
            out += "}\n"
        }
        return out
    }

    static func literal(_ text: String) -> String {
        var escaped = ""
        for char in text {
            switch char {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            default: escaped.append(char)
            }
        }
        return "\"\(escaped)\""
    }

    static func identifier(_ text: String) -> String {
        "Scenarios_" + String(text.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }
}
