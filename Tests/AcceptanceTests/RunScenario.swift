import Foundation
import MeshMacAdapter
import SpecKit
import Testing

/// Acceptance tests: the executable form of `Specs/scenarios`. The test functions are generated
/// (one per scenario); this file only loads the named scenario from its text file and runs it
/// against the adapter. Failures point at the `.scenario` file and line.
private let scenariosDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // AcceptanceTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repo root
    .appending(path: "Specs/scenarios")

@MainActor
func runScenario(file: String, line: Int) async {
    let url = scenariosDirectory.appending(path: file)
    let scenarios: [Scenario]
    do {
        let text = try String(contentsOf: url, encoding: .utf8)
        scenarios = try ScenarioParser.parse(text, file: url.path)
    } catch let error as ParseError {
        Issue.record("\(error)", sourceLocation: location(url.path, error.line))
        return
    } catch {
        Issue.record("cannot read \(url.path): \(error)", sourceLocation: location(url.path, 1))
        return
    }

    guard let scenario = scenarios.first(where: { $0.line == line }) else {
        Issue.record(
            "no SCENARIO at line \(line) of \(file): the generated tests are stale, rebuild",
            sourceLocation: location(url.path, max(line, 1)))
        return
    }

    for failure in await SpecRunner.run(scenario, in: TwinWorld()) {
        Issue.record("\(failure)", sourceLocation: location(failure.file, failure.line))
    }
}

private func location(_ path: String, _ line: Int) -> SourceLocation {
    SourceLocation(
        fileID: "Specs/\(URL(fileURLWithPath: path).lastPathComponent)",
        filePath: path, line: max(line, 1), column: 1)
}
