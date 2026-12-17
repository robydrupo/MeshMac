import AppKit
import Foundation
import MeshMacAdapter
import MeshStore
import SpecKit

/// Demo mode (`MeshMac --demo`): the app runs on the radio twin the scenarios use, with a small fictional mesh, so
/// people can try MeshMac without a radio (and screenshots never show real nodes). No Bluetooth, nothing transmitted,
/// nothing written to disk: history is in memory and preferences go to a separate domain, cleared at launch.
@MainActor
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")

    /// Preferences for this run only, so the demo never replaces the real last radio.
    static let defaults: UserDefaults = {
        guard isOn else { return .standard }
        let name = "io.github.robydrupo.MeshMac.demo"
        UserDefaults.standard.removePersistentDomain(forName: name)
        // Gone again when the demo quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            UserDefaults.standard.removePersistentDomain(forName: name)
        }
        return UserDefaults(suiteName: name) ?? .standard
    }()

    /// The twin's clock follows real time, so ages and timeouts read naturally. It starts 15 minutes back: the script
    /// plays about 13 minutes of readings and messages, ending close to now.
    static let world = TwinWorld(startingAt: UInt32(Date().timeIntervalSince1970) - 15 * 60)

    private static var started = false

    /// `--screenshots <folder>`: after the script, show each screen and save a picture of it there, then quit.
    static let screenshotFolder: URL? = {
        let args = CommandLine.arguments
        guard isOn, let index = args.firstIndex(of: "--screenshots"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1], isDirectory: true)
    }()

    /// What the capture run asks the main window to do: open another window, or select a chat or node.
    enum Command { case open(String), select(ChatID) }
    static let commands = NotificationCenter.default
    static let commandName = Notification.Name("MeshMacDemoCommand")
    private static func send(_ command: Command) { commands.post(name: commandName, object: nil, userInfo: ["command": command]) }

    /// Connects to the twin and plays the script once.
    static func start() {
        guard isOn, !started else { return }
        started = true
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in world.clock.advance(by: 1) }
        Task { @MainActor in
            do {
                guard let scenario = try ScenarioParser.parse(script, file: "demo").first else { return }
                try await world.setUp(radio: scenario.radio, app: scenario.app)
                for step in scenario.steps {
                    switch step.kind {
                    case .user(let action): try await world.perform(action)
                    case .radio(let event): try await world.trigger(event)
                    case .timePasses(let seconds): try await world.advanceTime(seconds: seconds)
                    case .then: continue
                    }
                    try await world.settle()
                }
                if let folder = screenshotFolder { await takeScreenshots(into: folder) }
            } catch {
                NSLog("demo script failed: %@", "\(error)")
            }
        }
    }

    /// The screens for the README, each saved as `<name>.png`; then the app quits.
    private static func takeScreenshots(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .aqua)
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let others = ["Signal", "Mesh Map", "Ping a Route"]
        // The main window's title follows the open chat; the other windows keep theirs.
        func save(_ title: String?, as name: String, size: CGSize) async {
            let window = NSApp.windows.first { w in
                w.isVisible && w.canBecomeMain && (title.map { w.title == $0 } ?? !others.contains(w.title))
            }
            guard let window else {
                NSLog("demo screenshots: no window for %@", name)
                return
            }
            window.setContentSize(size)
            window.center()
            await pause(1.5)
            guard let png = picture(of: window) else { NSLog("demo screenshots: could not capture %@", name); return }
            try? png.write(to: folder.appendingPathComponent(name + ".png"))
        }
        let main: String? = nil
        await pause(2)
        await save(main, as: "chat", size: CGSize(width: 1100, height: 700))
        send(.select(.contact("Faro")))
        await pause(2)
        await save(main, as: "repeater", size: CGSize(width: 1100, height: 760))
        send(.select(.contact("Giulia")))
        await pause(1)
        await save(main, as: "direct-message", size: CGSize(width: 1100, height: 600))
        send(.select(.publicChannel))
        send(.open("signal"))
        await pause(2)
        await save("Signal", as: "signal", size: CGSize(width: 600, height: 760))
        send(.open("map"))
        await pause(6)  // map tiles
        await save("Mesh Map", as: "map", size: CGSize(width: 1000, height: 680))
        NSApp.terminate(nil)
    }

    /// The window as the user sees it, title bar included. An app may capture its own windows without the Screen
    /// Recording permission; if the system refuses, the view hierarchy is drawn instead (maps may come out blank).
    private static func picture(of window: NSWindow) -> Data? {
        if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                               [.boundsIgnoreFraming, .bestResolution]) {
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// A fictional mesh in the scenario language (Specs/README.md); the final THEN only satisfies the parser. Names and places are invented; the positions are
    /// in open countryside far from any real network we know of.
    static let script = """
    SCENARIO Demo
    GIVEN radio
      device name=MeshCore-Demo key=d3e4f5 lat=53.02 lon=5.78 model=Heltec_V4
      contact Rocca type=repeater path=0 key=5a lat=53.06 lon=5.74
      contact Colle type=repeater path=0 key=7c lat=52.98 lon=5.85
      contact Faro type=repeater path=1 key=3e via=Rocca lat=53.12 lon=5.70
      contact Monte type=repeater path=1 key=9b via=Colle lat=53.15 lon=5.95
      contact Ripa type=repeater path=2 key=c4 via=Colle,Monte lat=52.93 lon=5.66
      contact Giulia type=companion path=2 key=e1 via=Rocca,Faro lat=53.17 lon=5.62
      contact Marco type=companion path=1 key=b2 via=Colle lat=53.10 lon=5.90
      contact Sara type=companion path=1 key=46 via=Rocca
      channel 1 #weekend
      airtime tx=93 rx=1225 noise=-100
      packets received=1834 errors=12
    GIVEN app connected
    WHEN radio airtime tx=93 rx=1225 noise=-100
    WHEN time passes 1 min
    WHEN radio airtime tx=97 rx=1259 noise=-99
    WHEN time passes 1 min
    WHEN radio airtime tx=99 rx=1278 noise=-101
    WHEN time passes 1 min
    WHEN radio airtime tx=101 rx=1282 noise=-98
    WHEN time passes 1 min
    WHEN radio airtime tx=103 rx=1301 noise=-100
    WHEN time passes 1 min
    WHEN radio airtime tx=105 rx=1320 noise=-97
    WHEN time passes 1 min
    WHEN radio airtime tx=107 rx=1324 noise=-99
    WHEN time passes 1 min
    WHEN radio airtime tx=109 rx=1343 noise=-100
    WHEN time passes 1 min
    WHEN radio advert Rocca type=repeater path=0 snr=7.5
    WHEN radio advert Colle type=repeater path=0 snr=3.0
    WHEN radio advert Faro type=repeater path=1 via=Rocca snr=6.5
    WHEN radio hears public message from=Marco "Morning all! Anyone out near the north ridge today?" via=Monte,Colle snr=2.5
    WHEN radio hears public message from=Marco "Morning all! Anyone out near the north ridge today?" via=Faro,Rocca snr=6.0
    WHEN time passes 40 s
    WHEN radio hears public message from=Sara "Faro is back up after the battery swap, hearing it loud and clear" via=Rocca snr=7.0
    WHEN time passes 30 s
    WHEN user opens chat public channel
    WHEN user sends "Nice work on Faro! Rocca hears it at 6 dB from here"
    WHEN radio hears my message "Nice work on Faro! Rocca hears it at 6 dB from here" via=Rocca
    WHEN radio hears my message "Nice work on Faro! Rocca hears it at 6 dB from here" via=Colle
    WHEN time passes 20 s
    WHEN radio hears public message from=Giulia "@[MeshCore-Demo] are you bringing the spare antenna on Saturday?" via=Faro,Rocca snr=5.5
    WHEN radio hears public message from=Marco "Trail map for Saturday is pinned in #weekend" via=Colle snr=3.5
    WHEN radio hears public message from=Marco "Meet at the old mill, 10:00" via=Colle snr=3.0 channel=#weekend
    WHEN radio hears public message from=Sara "I'll bring coffee" via=Rocca snr=6.5 channel=#weekend
    WHEN radio message from=Giulia "Can you check if Ripa still answers? It went quiet last night" via=Faro,Rocca snr=5.0
    WHEN user opens chat Giulia
    WHEN user sends "Pinging it now"
    WHEN radio delivery ack Pinging it now
    WHEN user discovers nearby repeaters
    WHEN radio discovery answer from=Rocca heard-me=6.0 snr=7.5
    WHEN radio discovery answer from=Colle heard-me=1.5 snr=3.0
    WHEN user pings Faro
    WHEN time passes 2 s
    WHEN radio ping answer snr=7.5,-4.0,-3.5,6.5
    WHEN user opens chat public channel
    THEN status
    """
}
