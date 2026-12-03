import MeshStore
import SwiftUI

/// The last ping to `target` as a "subway line" (see `RouteCanvas`), fed from the Store.
struct RouteDiagram: View {
    let store: MeshStore
    let target: String

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !waiting(at: .now))) { timeline in
            let hops = store.pingProgress(at: timeline.date)
            if hops.count >= 2, hops.count % 2 == 0, matchesTarget(at: timeline.date) {
                RouteCanvas(
                    links: hops.map { hop in
                        let state: RouteCanvas.LinkState = switch hop.state {
                        case .snr(let snr): .snr(snr)
                        case .waiting: .waiting
                        case .notHeard: .notHeard
                        }
                        return RouteCanvas.Link(from: hop.from, to: hop.to, state: state)
                    },
                    weakest: weakestIndex(at: timeline.date),
                    waiting: waiting(at: timeline.date),
                    date: timeline.date)
            }
        }
    }

    private func matchesTarget(at date: Date) -> Bool {
        switch store.pingStatus(at: date) {
        case .waiting(let name), .noAnswer(let name), .answered(let name, _, _): name == target
        default: false
        }
    }

    private func waiting(at date: Date) -> Bool {
        if case .waiting(let name) = store.pingStatus(at: date) { name == target } else { false }
    }

    private func weakestIndex(at date: Date) -> Int? {
        if case .answered(_, _, let hops) = store.pingStatus(at: date) { hops.firstIndex { $0.weakest } } else { nil }
    }
}

/// A ping's route as a "subway line": one station per stop on the way out, the out lane above (→) and the way back
/// below (←). Each link is coloured by its SNR, dashed while unknown, ✕ when not heard. While waiting, a faint dot
/// slides along the first unknown link: an estimate, as the radio only reports hops it has overheard or the answer.
struct RouteCanvas: View {
    enum LinkState: Equatable {
        case snr(Double)
        case waiting
        case notHeard
        var isKnown: Bool { if case .snr = self { true } else { false } }
    }
    struct Link {
        var from: String
        var to: String
        var state: LinkState
    }

    /// Out and back, in order: me → R1 … → target → … R1 → me.
    let links: [Link]
    let weakest: Int?
    let waiting: Bool
    let date: Date

    private static let margin: CGFloat = 12
    private static let height: CGFloat = 124
    private static let (outY, stationY, backY): (CGFloat, CGFloat, CGFloat) = (40, 52, 64)

    private var stations: [String] { [links[0].from] + links.prefix(links.count / 2).map(\.to) }

    /// Room per station: enough for the longest name on two lines (roughly), between 90 and 150 points.
    private var spacing: CGFloat {
        let longest = stations.map(\.count).max() ?? 0
        return min(150, max(90, CGFloat(longest) * 3.6 + 16))
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Canvas { context, _ in draw(&context) }
                .frame(width: Self.margin * 2 + spacing * CGFloat(stations.count), height: Self.height)
        }
        .accessibilityElement()
        .accessibilityLabel(summary)
    }

    private func x(_ station: Int) -> CGFloat { Self.margin + spacing / 2 + CGFloat(station) * spacing }

    /// The stations a link joins, and whether it is on the way out.
    private func ends(_ i: Int) -> (a: Int, b: Int, out: Bool) {
        let k = stations.count - 1
        return i < k ? (i, i + 1, true) : (2 * k - i, 2 * k - i - 1, false)
    }

    private func draw(_ context: inout GraphicsContext) {
        for (i, link) in links.enumerated() {
            let (a, b, out) = ends(i)
            let y = out ? Self.outY : Self.backY
            var path = Path()
            path.move(to: CGPoint(x: x(a), y: y))
            path.addLine(to: CGPoint(x: x(b), y: y))
            let mid = CGPoint(x: (x(a) + x(b)) / 2, y: out ? Self.outY - 14 : Self.backY + 14)
            switch link.state {
            case .snr(let snr):
                context.stroke(path, with: .color(Self.colour(snr)), style: StrokeStyle(lineWidth: Self.width(snr), lineCap: .round))
                let label = (i == weakest ? "⚠ " : "") + String(format: "%.1f", snr)
                context.draw(Text(label).font(.caption2.monospacedDigit().bold()).foregroundStyle(Self.colour(snr)), at: mid)
            case .waiting:
                context.stroke(path, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            case .notHeard:
                context.stroke(path, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 2, dash: [2, 5]))
                context.draw(Text("✕").font(.caption2).foregroundStyle(.red.opacity(0.7)), at: mid)
            }
            // Direction: a small chevron just before the station the link arrives at.
            let tip = CGPoint(x: x(b) + (out ? -16 : 16), y: y)
            var arrow = Path()
            arrow.move(to: CGPoint(x: tip.x + (out ? -4 : 4), y: y - 4))
            arrow.addLine(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x + (out ? -4 : 4), y: y + 4))
            context.stroke(arrow, with: .color(.primary.opacity(0.45)), lineWidth: 1.2)
        }
        if waiting, let next = links.firstIndex(where: { $0.state == .waiting }) {
            let (a, b, out) = ends(next)
            let phase = CGFloat(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6)
            let point = CGPoint(x: x(a) + (x(b) - x(a)) * phase, y: out ? Self.outY : Self.backY)
            context.fill(Path(ellipseIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)),
                         with: .color(.accentColor.opacity(0.45)))
        }
        for (s, name) in stations.enumerated() {
            let rect = CGRect(x: x(s) - 10, y: Self.stationY - 10, width: 20, height: 20)
            let reached = s == 0 || links[s - 1].state.isKnown
            context.fill(Path(ellipseIn: rect), with: .color(reached ? .accentColor : .gray.opacity(0.5)))
            context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 2)
            // The name wraps onto two lines within its station's width (then ends with "…").
            let label = context.resolve(Text(s == 0 ? "Me" : name).font(.caption))
            let box = CGRect(x: x(s) - spacing / 2 + 4, y: Self.stationY + 32, width: spacing - 8, height: 32)
            let size = label.measure(in: box.size)
            context.draw(label, in: CGRect(x: x(s) - size.width / 2, y: box.minY, width: size.width, height: min(size.height, box.height)))
        }
    }

    private var summary: String {
        links.map { link in
            switch link.state {
            case .snr(let snr): "\(link.from) to \(link.to): SNR \(String(format: "%.1f", snr))"
            case .waiting: "\(link.from) to \(link.to): waiting"
            case .notHeard: "\(link.from) to \(link.to): not heard"
            }
        }.joined(separator: ". ")
    }

    /// Green when comfortably above LoRa's decoding limit, orange near it, red at or below it.
    static func colour(_ snr: Double) -> Color { snr >= -5 ? .green : snr >= -10 ? .orange : .red }
    static func width(_ snr: Double) -> CGFloat { snr >= -5 ? 5 : snr >= -10 ? 3.5 : 2.5 }
}
