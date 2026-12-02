import Testing
@testable import SpecKit

/// Scripted world: records calls, returns canned projections.
@MainActor
final class FakeWorld: SpecWorld {
    var log: [String] = []
    var projections: [Projection: [String]] = [:]
    var failOn: UserAction?

    func setUp(radio: RadioSetup?, app: AppGiven?) async throws { log.append("setUp \(String(describing: app))") }
    func perform(_ action: UserAction) async throws {
        if action == failOn { throw NotImplemented("\(action)") }
        log.append("user \(action)")
    }
    func trigger(_ event: RadioEvent) async throws { log.append("radio \(event)") }
    func advanceTime(seconds: Int) async throws { log.append("time +\(seconds)s") }
    func settle() async throws { log.append("settle") }
    func project(_ projection: Projection) async -> [String] {
        log.append("project \(projection)")
        return projections[projection] ?? []
    }
}

@MainActor
@Suite struct SpecRunnerTests {
    let scenario = try! ScenarioParser.parse("""
        SCENARIO Disconnect
        GIVEN app connected
        WHEN user disconnects
        THEN status
          Disconnected
        WHEN radio visible MeshCore-Base
        THEN status
          Disconnected
        THEN radio receives
        """, file: "Specs/x.scenario")[0]

    @Test func passingScenarioHasNoFailuresAndSettlesAfterEachWhen() async {
        let world = FakeWorld()
        world.projections[.status] = ["Disconnected"]
        let failures = await SpecRunner.run(scenario, in: world)
        #expect(failures.isEmpty)
        #expect(world.log == [
            "setUp Optional(SpecKit.AppGiven.connected)", "settle",
            "user disconnects", "settle",
            "project status",
            "radio visible(\"MeshCore-Base\")", "settle",
            "project status",
            "project radio receives",
        ])
    }

    @Test func mismatchReportsFileLineScenarioAndDiff() async {
        let world = FakeWorld()
        world.projections[.status] = ["Connected to MeshCore-Base"]
        let failures = await SpecRunner.run(scenario, in: world)
        #expect(failures.map(\.line) == [4, 7])
        #expect(failures[0].description == """
            Specs/x.scenario:4: scenario "Disconnect"
            THEN status does not match (- expected, + actual):
            - Disconnected
            + Connected to MeshCore-Base
            """)
    }

    @Test func emptyThenFailsWhenSomethingIsPrinted() async {
        let world = FakeWorld()
        world.projections[.status] = ["Disconnected"]
        world.projections[.radioReceives] = ["send_advert  flood"]
        let failures = await SpecRunner.run(scenario, in: world)
        #expect(failures.map(\.line) == [9])
    }

    @Test func worldErrorStopsTheScenarioAtThatLine() async {
        let world = FakeWorld()
        world.failOn = .disconnects
        let failures = await SpecRunner.run(scenario, in: world)
        #expect(failures.count == 1)
        #expect(failures[0].line == 3)
        #expect(failures[0].message == "WHEN user failed: not implemented yet: disconnects")
        #expect(!world.log.contains("project status"))
    }
}
