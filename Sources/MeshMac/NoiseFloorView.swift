import Charts
import MeshStore
import SwiftUI

/// The noise floor on a scale from quiet (-125 dBm) to very noisy (-85 dBm), with its rating and the last hour.
struct NoiseFloorView: View {
    let reported: Int
    let reportedHistory: [(date: Date, dBm: Int)]
    /// Board model, to correct for a built-in receive amplifier (Heltec V4).
    let model: String?

    private var reading: NoiseReading { NoiseReading(reported: reported, model: model) }
    /// Values at the antenna when the board has an amplifier, else as reported.
    private var current: Int { reading.atAntenna ?? reported }
    private var history: [(date: Date, dBm: Int)] {
        let gain = NoiseReading.amplifierGain(model: model) ?? 0
        return reportedHistory.map { ($0.date, $0.dBm - gain) }
    }

    private static let range = -125.0 ... -85.0

    var body: some View {
        let rating = reading.rating
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Noise floor")
                Spacer()
                Text("\(current) dBm · \(rating.rawValue)").foregroundStyle(color(rating)).bold().monospacedDigit()
            }
            if reading.atAntenna != nil {
                Text("At the antenna: the radio reports \(reported) dBm, which includes the Heltec V4's built-in amplifier (about +18 dB).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Gauge: green up to -113, yellow up to -103, red above; the marker shows the current value.
            GeometryReader { geo in
                let width = geo.size.width
                let x = { (dBm: Double) in width * (min(max(dBm, Self.range.lowerBound), Self.range.upperBound) - Self.range.lowerBound) / (Self.range.upperBound - Self.range.lowerBound) }
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        Rectangle().fill(.green.opacity(0.6)).frame(width: x(-113))
                        Rectangle().fill(.yellow.opacity(0.6)).frame(width: x(-103) - x(-113))
                        Rectangle().fill(.red.opacity(0.6))
                    }
                    .clipShape(Capsule())
                    Circle().fill(.primary).frame(width: 10, height: 10).offset(x: x(Double(current)) - 5)
                }
            }
            .frame(height: 10)
            HStack {
                Text("quiet").font(.caption2)
                Spacer()
                Text("interference").font(.caption2)
            }
            .foregroundStyle(.secondary)
            if history.count >= 2 {
                Chart(Array(history.enumerated()), id: \.offset) { _, sample in
                    LineMark(x: .value("Time", sample.date), y: .value("dBm", sample.dBm))
                }
                .chartYScale(domain: Self.range)
                .chartYAxis { AxisMarks(values: [-120, -110, -100, -90]) }
                .frame(height: 80)
            }
            if rating == .poor {
                Text("Strong interference nearby: move the radio away from computers, monitors and USB hubs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ rating: NoiseRating) -> Color {
        switch rating {
        case .good: .green
        case .ok: .orange
        case .poor: .red
        }
    }
}
