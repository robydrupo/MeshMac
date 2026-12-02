import Testing
@testable import SpecKit

@Suite struct MarkdownTableTests {
    let text = """
        # Title

        Some text | not a table.

        | case | hex | meaning |
        |---|---|---|
        | _(placeholder)_ | | |
        | OK | 00 | ok |
        | ERROR | 01 02 | error  code=2 |

        After the table.
        | other | table |
        """

    @Test func rowsOfTheFirstTableWithLineNumbers() {
        let rows = MarkdownTable.rows(text)
        #expect(rows.map(\.line) == [8, 9])
        #expect(rows[0]["case"] == "OK")
        #expect(rows[1]["meaning"] == "error  code=2")
        #expect(rows[1]["missing"] == "")
    }

    @Test func generatorMakesOneTestPerRow() {
        let source = AcceptanceTestSource.generate(files: [], codecFiles: [.init(name: "frames.md", text: text)])
        #expect(source.contains("@Suite(\"codec/frames\")"))
        #expect(source.contains("@Test(\"OK\") @MainActor"))
        #expect(source.contains("await runCodecRow(file: \"frames.md\", line: 9)"))
        #expect(!source.contains("placeholder"))
    }
}
