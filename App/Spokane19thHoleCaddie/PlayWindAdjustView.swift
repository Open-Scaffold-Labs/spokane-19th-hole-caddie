import SwiftUI
import SpokaneGolfCore

/// Plays Like wind adjustment: drag the compass handle to set wind direction (Reset returns to the default),
/// slide to set wind speed, and read Actual Distance, Plays Like and the Club Recommendation as they change.
/// Never shown in Competition Mode.
struct PlayWindAdjustView: View {
    @Binding var wind: WindCondition
    let actualYards: Int
    let playsLikeYards: Int
    let clubCode: String?
    let onBack: () -> Void

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.height < Self.shortPaneHeight, proxy.size.width >= 200 {
                shortWindLayout(paneHeight: proxy.size.height)
            } else {
                windScroll(compassHeight: Self.compassHeight(forPaneHeight: proxy.size.height))
            }
        }
    }

    /// 250 pt compass when the pane is tall; on short panes (iPhone landscape) shrink it, down to 110 pt,
    /// so the whole direction compass is visible without scrolling.
    static func compassHeight(forPaneHeight height: CGFloat) -> CGFloat {
        min(250, max(110, height - 250))
    }

    /// Below this pane height the stacked layout cannot show the compass, so a side-by-side layout is used.
    static let shortPaneHeight: CGFloat = 520

    private var directionBinding: Binding<Double> {
        Binding(
            get: { wind.directionDegrees },
            set: { wind = WindCondition(speedMph: wind.speedMph, directionDegrees: $0) }
        )
    }

    /// Short panes (iPhone landscape): readouts, speed and conditions on the left, the whole direction
    /// compass on the right. Falls back to a scroll view with a visible indicator if even that is too tall.
    private func shortWindLayout(paneHeight: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Plays Like")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(playsLikeYards)")
                                .font(.system(size: 30, weight: .bold).monospacedDigit())
                                .foregroundStyle(YardageBook.ink)
                            Text("Yds")
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                        }
                        .lineLimit(1)
                        .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("play.wind.playsLike")
                    Spacer(minLength: 2)
                    stat("Actual", "\(actualYards)", suffix: "Yds", id: "play.wind.actual")
                    stat("Club", clubCode ?? "—", suffix: nil, id: "play.wind.club")
                }
                HStack(spacing: 6) {
                    Text("Wind Direction")
                        .font(YardageBook.text(.footnote, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Button { wind = .gentleDefault } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                            .frame(width: 44, height: 44)
                            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reset wind")
                    .accessibilityIdentifier("play.wind.reset")
                }
                WindCompass(directionDegrees: directionBinding)
                    .frame(width: 104, height: 104)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("play.wind.compass")
                speedControls
                conditionsBlock
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.visible)
    }

    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Adjust Wind Speed")
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            HStack(spacing: 10) {
                Slider(value: Binding(
                    get: { Double(wind.speedMph) },
                    set: { wind = WindCondition(speedMph: Int($0.rounded()), directionDegrees: wind.directionDegrees) }
                ), in: 0...30, step: 1)
                .tint(YardageBook.booked)
                .accessibilityLabel("Adjust wind speed")
                .accessibilityValue("\(wind.speedMph) miles per hour")
                .accessibilityIdentifier("play.wind.speed")
                Text("30+")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            .frame(minHeight: 44)
        }
    }

    private var conditionsBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Conditions")
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text("\(wind.speedMph) mph")
                    .font(YardageBook.text(.subheadline, weight: .bold).monospacedDigit())
                let delta = playsLikeYards - actualYards
                Text("\(delta > 0 ? "+" : "")\(delta) yds")
                    .font(YardageBook.text(.subheadline, weight: .bold).monospacedDigit())
            }
            HStack(spacing: 6) {
                Image(systemName: "arrow.up")
                    .rotationEffect(.degrees(wind.directionDegrees))
                    .accessibilityHidden(true)
                Text(wind.directionLabel)
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(YardageBook.ink)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("play.wind.conditions")
    }

    private func windScroll(compassHeight: CGFloat) -> some View {
        // Always show the scroll indicator so it is clear the speed controls below can be reached.
        ScrollView {
            VStack(spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        stat("Actual Distance", "\(actualYards)", suffix: "Yds", id: "play.wind.actual")
                        Spacer(minLength: 4)
                        playsLikeReadout(fontSize: 48)
                        Spacer(minLength: 4)
                        stat("Club Recommendation", clubCode ?? "—", suffix: nil, id: "play.wind.club")
                    }
                    VStack(spacing: 10) {
                        playsLikeReadout(fontSize: 40)
                        HStack(alignment: .top, spacing: 12) {
                            stat("Actual", "\(actualYards)", suffix: "Yds", id: "play.wind.actual")
                            Spacer(minLength: 8)
                            stat("Club", clubCode ?? "—", suffix: nil, id: "play.wind.club")
                        }
                    }
                }
                .padding(.top, 4)

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Adjust Wind Direction")
                            .font(YardageBook.text(.headline, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                        Spacer(minLength: 0)
                        Button("Reset") { wind = .gentleDefault }
                            .buttonStyle(.yardage(.secondary))
                            .accessibilityIdentifier("play.wind.reset")
                    }
                    WindCompass(directionDegrees: Binding(
                        get: { wind.directionDegrees },
                        set: { wind = WindCondition(speedMph: wind.speedMph, directionDegrees: $0) }
                    ))
                    .frame(height: compassHeight)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("play.wind.compass")

                    Text("Adjust Wind Speed")
                        .font(YardageBook.text(.headline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    HStack(spacing: 10) {
                        Slider(value: Binding(
                            get: { Double(wind.speedMph) },
                            set: { wind = WindCondition(speedMph: Int($0.rounded()), directionDegrees: wind.directionDegrees) }
                        ), in: 0...30, step: 1)
                        .tint(YardageBook.booked)
                        .accessibilityLabel("Adjust wind speed")
                        .accessibilityValue("\(wind.speedMph) miles per hour")
                        .accessibilityIdentifier("play.wind.speed")
                        Text("30+")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    .frame(minHeight: 44)

                    Divider().overlay(YardageBook.hairline)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Text("Current Conditions")
                                .font(YardageBook.text(.subheadline, weight: .semibold))
                                .foregroundStyle(YardageBook.ink)
                            Spacer(minLength: 0)
                            Text("\(wind.speedMph) mph")
                                .font(YardageBook.text(.subheadline, weight: .bold).monospacedDigit())
                            let delta = playsLikeYards - actualYards
                            Text("\(delta > 0 ? "+" : "")\(delta) yds")
                                .font(YardageBook.text(.subheadline, weight: .bold).monospacedDigit())
                                .frame(minWidth: 64, alignment: .trailing)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up")
                                .rotationEffect(.degrees(wind.directionDegrees))
                                .accessibilityHidden(true)
                            Text(wind.directionLabel)
                                .font(YardageBook.text(.subheadline, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("play.wind.conditions")
                }
                .sheetCard()

                Button("Back to Hole", action: onBack)
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("play.wind.back")
            }
            .padding(16)
        }
        .scrollIndicators(.visible)
        .background(YardageBook.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.wind.screen")
    }

    private func playsLikeReadout(fontSize: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text("Plays Like")
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.quietInk)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(playsLikeYards)")
                    .font(.system(size: fontSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(YardageBook.ink)
                    .lineLimit(1)
                Text("Yds")
                    .font(YardageBook.text(.headline, weight: .semibold))
                    .foregroundStyle(YardageBook.quietInk)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("play.wind.playsLike")
    }

    private func stat(_ label: String, _ value: String, suffix: String?, id: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(YardageBook.heading(.title2).monospacedDigit())
                    .foregroundStyle(YardageBook.ink)
                    .lineLimit(1)
                    .fixedSize()
                if let suffix {
                    Text(suffix)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
        }
        .frame(minWidth: 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// Compass ring with the hole drawn up the screen (tee at the bottom, green at the top). The handle on the ring
/// sets the direction the wind blows toward; the arrow through the middle points that way.
struct WindCompass: View {
    @Binding var directionDegrees: Double

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 24
            let rad = directionDegrees * .pi / 180
            let handle = CGPoint(x: centre.x + radius * CGFloat(sin(rad)), y: centre.y - radius * CGFloat(cos(rad)))
            ZStack {
                Circle()
                    .stroke(YardageBook.ink.opacity(0.7), lineWidth: 1.5)
                    .frame(width: radius * 2, height: radius * 2)
                    .position(centre)
                ForEach(0..<8, id: \.self) { i in
                    let a = Double(i) * 45 * .pi / 180
                    Path { p in
                        p.move(to: CGPoint(x: centre.x + (radius - 8) * CGFloat(sin(a)), y: centre.y - (radius - 8) * CGFloat(cos(a))))
                        p.addLine(to: CGPoint(x: centre.x + radius * CGFloat(sin(a)), y: centre.y - radius * CGFloat(cos(a))))
                    }
                    .stroke(YardageBook.ink.opacity(0.6), lineWidth: 1.5)
                }
                compassLabel("N", at: CGPoint(x: centre.x, y: centre.y - radius - 13))
                compassLabel("E", at: CGPoint(x: centre.x + radius + 13, y: centre.y))
                compassLabel("S", at: CGPoint(x: centre.x, y: centre.y + radius + 13))
                compassLabel("W", at: CGPoint(x: centre.x - radius - 13, y: centre.y))

                // Hole glyph: green end up top, tee at the bottom.
                Capsule()
                    .fill(YardageBook.arrived.opacity(0.22))
                    .frame(width: radius * 0.62, height: radius * 1.25)
                    .position(centre)
                Circle()
                    .stroke(YardageBook.ink, lineWidth: 1.5)
                    .frame(width: 26, height: 26)
                    .position(x: centre.x, y: centre.y - radius * 0.42)
                Circle()
                    .fill(YardageBook.booked)
                    .frame(width: 22, height: 22)
                    .position(x: centre.x, y: centre.y + radius * 0.42)

                // Wind arrow through the middle, pointing the way the wind blows.
                Path { p in
                    let len = radius * 0.78
                    let tail = CGPoint(x: centre.x - len * CGFloat(sin(rad)), y: centre.y + len * CGFloat(cos(rad)))
                    let tip = CGPoint(x: centre.x + len * CGFloat(sin(rad)), y: centre.y - len * CGFloat(cos(rad)))
                    p.move(to: tail)
                    p.addLine(to: tip)
                    let angle = atan2(tip.y - tail.y, tip.x - tail.x)
                    p.move(to: tip)
                    p.addLine(to: CGPoint(x: tip.x - 14 * cos(angle - 0.45), y: tip.y - 14 * sin(angle - 0.45)))
                    p.move(to: tip)
                    p.addLine(to: CGPoint(x: tip.x - 14 * cos(angle + 0.45), y: tip.y - 14 * sin(angle + 0.45)))
                }
                .stroke(YardageBook.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))

                Circle()
                    .fill(YardageBook.booked)
                    .overlay(Circle().stroke(YardageBook.sheet, lineWidth: 3))
                    .overlay(
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(YardageBook.sheet)
                    )
                    .frame(width: 44, height: 44)
                    .position(handle)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = Double(value.location.x - centre.x)
                        let dy = Double(value.location.y - centre.y)
                        guard hypot(dx, dy) > 4 else { return }
                        var deg = atan2(dx, -dy) * 180 / .pi
                        if deg < 0 { deg += 360 }
                        directionDegrees = (deg / 5).rounded() * 5
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Wind direction compass")
            .accessibilityValue("\(Int(directionDegrees)) degrees")
            .accessibilityIdentifier("play.wind.compass")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: directionDegrees += 15
                case .decrement: directionDegrees += 345
                @unknown default: break
                }
            }
        }
    }

    private func compassLabel(_ text: String, at point: CGPoint) -> some View {
        Text(text)
            .font(YardageBook.text(.caption, weight: .semibold))
            .foregroundStyle(YardageBook.quietInk)
            .position(point)
    }
}
