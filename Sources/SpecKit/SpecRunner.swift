/// What a runner needs from the system under test. The fast runner uses `TwinWorld`
/// (in MeshMacAdapter); the hardware runner will use the real radio over BLE.
@MainActor
public protocol SpecWorld {
    /// Applies the scenario's `GIVEN`s.
    func setUp(radio: RadioSetup?, app: AppGiven?) async throws
    /// `WHEN user …`
    func perform(_ action: UserAction) async throws
    /// `WHEN radio …`
    func trigger(_ event: RadioEvent) async throws
    /// `WHEN time passes …`: advances the clock of both the app and the radio.
    func advanceTime(seconds: Int) async throws
    /// Waits until every effect of the last `WHEN` has been processed; throws if it never settles.
    func settle() async throws
    /// Text projection for a `THEN`.
    func project(_ projection: Projection) async -> [String]
}

/// A failed scenario step, with enough context to find it in the spec file.
public struct ScenarioFailure: Sendable, Equatable, CustomStringConvertible {
    public var file: String
    public var line: Int
    public var scenario: String
    public var message: String

    public init(file: String, line: Int, scenario: String, message: String) {
        self.file = file
        self.line = line
        self.scenario = scenario
        self.message = message
    }

    public var description: String {
        "\(file):\(line): scenario \"\(scenario)\"\n\(message)"
    }
}

/// Raised by a world for vocabulary it does not support yet.
public struct NotImplemented: Error, CustomStringConvertible {
    public var what: String
    public init(_ what: String) { self.what = what }
    public var description: String { "not implemented yet: \(what)" }
}

@MainActor
public enum SpecRunner {
    /// Runs one scenario. Returns every `THEN` mismatch; stops at the first error from the world.
    public static func run(_ scenario: Scenario, in world: some SpecWorld) async -> [ScenarioFailure] {
        func failure(_ line: Int, _ message: String) -> ScenarioFailure {
            ScenarioFailure(file: scenario.file, line: line, scenario: scenario.title, message: message)
        }

        do {
            try await world.setUp(radio: scenario.radio, app: scenario.app)
            try await world.settle()
        } catch {
            return [failure(scenario.line, "GIVEN failed: \(error)")]
        }

        var failures: [ScenarioFailure] = []
        for step in scenario.steps {
            switch step.kind {
            case .user(let action):
                do {
                    try await world.perform(action)
                    try await world.settle()
                } catch {
                    failures.append(failure(step.line, "WHEN user failed: \(error)"))
                    return failures
                }
            case .radio(let event):
                do {
                    try await world.trigger(event)
                    try await world.settle()
                } catch {
                    failures.append(failure(step.line, "WHEN radio failed: \(error)"))
                    return failures
                }
            case .timePasses(let seconds):
                do {
                    try await world.advanceTime(seconds: seconds)
                    try await world.settle()
                } catch {
                    failures.append(failure(step.line, "WHEN time failed: \(error)"))
                    return failures
                }
            case .then(let projection, let expected):
                let actual = await world.project(projection)
                if !Comparator.matches(expected: expected, actual: actual) {
                    failures.append(failure(
                        step.line,
                        "THEN \(projection) does not match (- expected, + actual):\n"
                            + Comparator.diff(expected: expected, actual: actual)
                    ))
                }
            }
        }
        return failures
    }
}
