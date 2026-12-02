import Foundation
import PackagePlugin

/// Generates one Swift test per scenario in `Specs/scenarios` and per row of `Specs/codec/*.md`,
/// so each appears by its own name in Xcode and can be run on its own. Regenerated on every change.
@main
struct AcceptanceTestsGenerator: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let scenarios = context.package.directoryURL.appending(path: "Specs/scenarios")
        let codec = context.package.directoryURL.appending(path: "Specs/codec")
        func list(_ dir: URL, _ ext: String) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == ext }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "GeneratedScenarios.swift")
        return [
            .buildCommand(
                displayName: "Generate acceptance tests from Specs/scenarios",
                executable: try context.tool(named: "AcceptanceTestGen").url,
                arguments: [scenarios.path, codec.path, output.path],
                // The directories are inputs so that adding or removing a file regenerates.
                inputFiles: [scenarios, codec] + list(scenarios, "scenario") + list(codec, "md"),
                outputFiles: [output]
            )
        ]
    }
}
