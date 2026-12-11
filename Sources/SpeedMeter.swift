import SwiftUI

struct SpeedMeter: View {
    let title: String
    let icon: String
    let color: Color
    let value: Double?
    let samples: [Double]
    let maximum: Double

    var body: some View {
        VStack(spacing: 5) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
            ZStack(alignment: .bottom) {
                DialArc(fraction: value.map { Self.position($0, maximum: maximum) } ?? 0)
                    .foregroundStyle(color)
                    .frame(width: 188, height: 126)
                    .accessibilityHidden(true)
                VStack(spacing: 1) {
                    Text(value.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("Mbps").font(.caption).foregroundStyle(.secondary)
                }.padding(.bottom, 22)
            }
            HStack {
                Text("0")
                Spacer()
                Text(maximum.formatted())
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 167)
            if samples.count > 1 {
                Sparkline(values: samples)
                    .stroke(color.opacity(0.8), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 167, height: 20)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    static func position(_ value: Double, maximum: Double) -> Double {
        min(1, max(0, log1p(value / 10) / log1p(maximum / 10)))
    }
}

private struct DialArc: View, Animatable {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width * 0.4, size.height * 0.62)
            let center = CGPoint(x: size.width / 2, y: radius + 8)
            func point(_ degrees: Double, radius: Double) -> CGPoint {
                let angle = degrees * .pi / 180
                return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            }
            func arc(to degrees: Double) -> Path {
                Path { $0.addArc(center: center, radius: radius, startAngle: .degrees(153),
                                  endAngle: .degrees(degrees), clockwise: false) }
            }
            for tick in 0...8 {
                let angle = 153 + Double(tick) * 29.25
                let marks = Path {
                    $0.move(to: point(angle, radius: radius + 7))
                    $0.addLine(to: point(angle, radius: radius + (tick.isMultiple(of: 2) ? 11 : 9)))
                }
                context.stroke(marks, with: .color(.secondary.opacity(0.7)), lineWidth: 1)
            }
            let stroke = StrokeStyle(lineWidth: 8, lineCap: .round)
            context.stroke(arc(to: 387), with: .color(.primary.opacity(0.12)), style: stroke)
            guard fraction > 0 else { return }
            let end = 153 + min(1, fraction) * 234
            context.stroke(arc(to: end), with: .foreground, style: stroke)
            let tip = point(end, radius: radius)
            context.fill(Path(ellipseIn: CGRect(x: tip.x - 4.5, y: tip.y - 4.5, width: 9, height: 9)), with: .color(.white))
        }
    }
}

private struct Sparkline: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        let scale = max(values.max() ?? 1, 1)
        return Path { path in
            for (index, value) in values.enumerated() {
                let x = rect.width * Double(index) / Double(max(1, values.count - 1))
                let y = rect.height * (1 - value / scale)
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
    }
}
