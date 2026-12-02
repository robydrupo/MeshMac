import Testing
@testable import SpecKit

@Suite struct AcceptanceTestSourceTests {
    @Test func oneSuitePerFileOneTestPerScenario() {
        let source = AcceptanceTestSource.generate(files: [
            .init(name: "02-b.scenario", text: "SCENARIO Second \"quoted\"\nTHEN status\n"),
            .init(name: "01-a.scenario", text: "SCENARIO First\nTHEN status\n\nSCENARIO Back\\slash\nTHEN status\n"),
        ])
        #expect(source == """
            // Generated from Specs/scenarios by the AcceptanceTestsGenerator plugin. Do not edit.
            import Testing

            @Suite("01-a")
            struct Scenarios_01_a {
                @Test("First") @MainActor
                func scenario1() async {
                    await runScenario(file: "01-a.scenario", line: 1)
                }
                @Test("Back\\\\slash") @MainActor
                func scenario2() async {
                    await runScenario(file: "01-a.scenario", line: 4)
                }
            }

            @Suite("02-b")
            struct Scenarios_02_b {
                @Test("Second \\"quoted\\"") @MainActor
                func scenario1() async {
                    await runScenario(file: "02-b.scenario", line: 1)
                }
            }

            """)
    }

    @Test func brokenFileBecomesAFailingTest() {
        let source = AcceptanceTestSource.generate(files: [.init(name: "03-x.scenario", text: "WHEN user dances\n")])
        #expect(source.contains("@Test(\"⚠ file does not parse\")"))
        #expect(source.contains("await runScenario(file: \"03-x.scenario\", line: 0)"))
    }
}
