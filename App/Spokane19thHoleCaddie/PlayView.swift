import SpokaneGolfCore
import SwiftUI

/// Full-bleed satellite Play-hole HUD for both iPhone portrait and iPhone Duo open landscape.
/// Matches the on-course HUD: top hole-stats bar, draggable target crosshair with Tee→Target and Target→Green
/// Plays Like & club callouts, right-side Green Maps / Wind / Quick-action rail (or matte-paper Yardage Book
/// trailing pane on Duo open), and bottom Hole N switcher. Location stays strictly OFF.
struct PlayView: View {
    enum Layout: Equatable {
        case compact
        case twoPane(leadingWidth: CGFloat, bandWidth: CGFloat, trailingWidth: CGFloat)
    }

    var layout: Layout = .compact

    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    @Environment(CourseSurveyModel.self) private var surveys
    @Environment(SharedOutingModel.self) private var shared
    @Environment(SurveyFullScreenPresenter.self) private var fullScreen

    @State private var selectedTee: Tee = .blue
    @State private var wind = WindCondition.gentleDefault
    @State private var targetPoint: NormalizedHolePoint = HoleShotPlanner.defaultTarget(holeLengthYards: 350)
    @State private var targetHoleKey = ""
    /// False until the golfer drags the crosshair; until then it sits at the planned layup on the real tee-green line.
    @State private var targetMoved = false
    /// Pin on the green as grid fractions, set with Edit Pin Location. Nil means the middle of the green.
    @State private var greenPin: CGPoint?
    @State private var greenStartsInHeatmap = false
    @State private var showDistanceArcs = true
    @State private var showGreenMapsButton = true
    @State private var useSketchMap = false

    @State private var showHolePicker = false
    @State private var showGreenMap = false
    @State private var showWindSheet = false
    @State private var showScoreSheet = false
    @State private var showToolsSheet = false
    @State private var showVoiceNotes = false
    @State private var shotNoteDraft = ""
    private var twoPaneLayout: Bool {
        if case .twoPane = layout { return true }
        return false
    }

    private var course: SpokaneCourse { model.selectedCourse }
    private var hole: HoleInfo { course.hole(model.selectedHole) ?? course.holes[0] }

    private var effectiveTee: Tee {
        if hole.yards[selectedTee] != nil { return selectedTee }
        return Tee.allCases.first { hole.yards[$0] != nil } ?? .blue
    }

    private var holeLengthYards: Int {
        if let teeYards = hole.yards[effectiveTee] { return teeYards }
        if let center = session.displayedDistances?.center { return center }
        return 350
    }

    private var driverCarryYards: Int? {
        session.tendencies.bagCarries[.driver] ?? session.tendencies.stats[.driver]?.averageYards
    }

    private var currentHoleKey: String {
        "\(course.rawValue)-\(hole.number)-\(effectiveTee.rawValue)"
    }

    private var surveyState: CourseSurveyModel.State {
        surveys.state(course: course, hole: hole.number)
    }

    private var loadedSurvey: (map: SyncSurveyHoleMap, green: SyncSurveyGreen?)? {
        if case let .loaded(map, green) = surveyState { return (map, green) }
        return nil
    }

    private var shotPlan: HoleShotPlan {
        shotPlan(tee: .defaultTee, green: .defaultGreen, size: .zero)
    }

    /// The surveyed satellite layer currently drawn under the HUD, if any.
    private var liveSatelliteLayer: SatelliteHoleLayer? {
        guard let loaded = loadedSurvey, !useSketchMap, !session.competitionMode else { return nil }
        guard var layer = SatelliteHoleLayer(map: loaded.map, elevation: surveys.elevation(course: course, hole: hole.number)) else { return nil }
        // Same full-bleed framing as the map underneath, so tee, green and target land where they are drawn.
        layer.playHUDBottomBand = satelliteBottomBand
        return layer
    }

    private var satelliteBottomBand: Double {
        twoPaneLayout ? SurveySatelliteHoleView.playHUDTwoPaneBottomBand : SurveySatelliteHoleView.playHUDBottomBand
    }

    /// Shot plan anchored on the real tee and green when the live satellite map is showing, otherwise on the
    /// stylized canvas anchors. The size is the map view size, used so sideways offsets measure true distances.
    private func shotPlan(tee: NormalizedHolePoint, green: NormalizedHolePoint, size: CGSize) -> HoleShotPlan {
        let aligned = size.width > 1 && size.height > 1
        var target = targetMoved || !aligned
            ? targetPoint
            : HoleShotPlanner.defaultTarget(holeLengthYards: holeLengthYards, driverCarryYards: driverCarryYards,
                                            tee: tee, green: green)
        if aligned, !targetMoved, let onLine = centerlineDefaultTarget(size: size) {
            // On the live satellite map the line of play is the surveyed centreline, which bends on doglegs;
            // the straight tee-to-green line can run off the fairway.
            target = onLine
        }
        return HoleShotPlanner.plan(
            holeLengthYards: holeLengthYards,
            elevationDeltaFeet: hole.elevationDeltaFeet,
            wind: wind,
            target: target,
            tee: tee,
            green: green,
            competitionMode: session.competitionMode,
            tendencies: session.tendencies,
            horizontalScale: aligned ? Double(size.width / size.height) : 1,
            clampTarget: !aligned
        )
    }

    /// Target overlay that follows the live satellite map: tee, green and the crosshair are placed where the
    /// surveyed tee and green actually appear, and dragging updates both distances live.
    private var targetOverlay: some View {
        GeometryReader { proxy in
            let anchors = satelliteAnchors(size: proxy.size)
            let tee = anchors?.tee ?? .defaultTee
            let green = anchors?.green ?? .defaultGreen
            HoleTargetOverlayView(plan: shotPlan(tee: tee, green: green, size: anchors == nil ? .zero : proxy.size),
                                  looseClamp: anchors != nil) { moved in
                targetMoved = true
                targetPoint = moved
            }
        }
    }

    /// Default target on the surveyed centreline at the planned tee-shot fraction, in screen fractions.
    private func centerlineDefaultTarget(size: CGSize) -> NormalizedHolePoint? {
        guard let layer = liveSatelliteLayer else { return nil }
        let fraction = HoleShotPlanner.defaultTargetFraction(holeLengthYards: holeLengthYards, driverCarryYards: driverCarryYards)
        guard let point = layer.centerlinePoint(fraction: fraction) else { return nil }
        return layer.normalizedScreenPoint(of: point, size: size)
    }

    private func satelliteAnchors(size: CGSize) -> (tee: NormalizedHolePoint, green: NormalizedHolePoint)? {
        guard let layer = liveSatelliteLayer,
              let tee = layer.normalizedScreenPoint(of: layer.teePoint, size: size),
              let green = layer.normalizedScreenPoint(of: layer.greenPoint, size: size) else { return nil }
        return (tee, green)
    }

    var body: some View {
        Group {
            switch layout {
            case .compact:
                compactHUD
            case let .twoPane(leadingWidth, bandWidth, trailingWidth):
                twoPaneHUD(leadingWidth: leadingWidth, bandWidth: bandWidth, trailingWidth: trailingWidth)
            }
        }
        .screenRoot("play.root")
        .onAppear { resetTargetIfNeeded(force: false) }
        .onChange(of: currentHoleKey) { _, _ in resetTargetIfNeeded(force: true) }
        .background {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .task(id: SurveyTaskKey(course: course, hole: hole.number, competition: session.competitionMode,
                                        golfer: surveys.signInMarker ?? (shared.accountEmail ?? ""))) {
                    await surveys.load(course: course, hole: hole.number, competitionMode: session.competitionMode)
                }
        }
        .sheet(isPresented: $showHolePicker) { holePickerSheet }
        .sheet(isPresented: $showGreenMap) { greenMapSheet }
        .sheet(isPresented: $showWindSheet) { windSheet }
        .sheet(isPresented: $showScoreSheet) { scoreSheet }
        .sheet(isPresented: $showToolsSheet) { toolsSheet }
        .sheet(isPresented: $showVoiceNotes) { voiceNotesSheet }
    }

    private struct SurveyTaskKey: Hashable {
        let course: SpokaneCourse
        let hole: Int
        let competition: Bool
        let golfer: String
    }

    private func resetTargetIfNeeded(force: Bool) {
        guard force || targetHoleKey != currentHoleKey else { return }
        targetHoleKey = currentHoleKey
        targetMoved = false
        targetPoint = HoleShotPlanner.defaultTarget(holeLengthYards: holeLengthYards, driverCarryYards: driverCarryYards)
    }

    /// Room under the bottom hole switcher so the floating tab bar never covers it.
    private var compactBottomClearance: CGFloat { 64 }

    // MARK: Compact Portrait HUD

    private var compactHUD: some View {
        ZStack {
            holeMapBackdrop
                .ignoresSafeArea(edges: .top)

            targetOverlay

            VStack(spacing: 0) {
                topHUDBar
                    .padding(.horizontal, 10)
                    .padding(.top, 8)

                Spacer(minLength: 8)

                HStack {
                    Spacer(minLength: 0)
                    rightFloatingRail
                        .padding(.trailing, 10)
                }

                Spacer(minLength: 8)

                bottomHoleSwitcher
                    .padding(.bottom, 12)
            }
            .padding(.bottom, compactBottomClearance)
        }
    }

    // MARK: Duo Open Two-Pane HUD (STD-22 fold-safe)

    private func twoPaneHUD(leadingWidth: CGFloat, bandWidth: CGFloat, trailingWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            // Leading pane: full-bleed hole map + top HUD + crosshair + bottom hole switcher, wholly left of fold band
            ZStack {
                holeMapBackdrop

                targetOverlay

                VStack(spacing: 0) {
                    topHUDBar
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                    Spacer(minLength: 0)
                    bottomHoleSwitcher
                        .padding(.bottom, 14)
                }
            }
            .frame(width: leadingWidth)
            .clipped()
            // Keeps the satellite map's accessibility frame a point inside the leading pane, so pixel rounding
            // (327.33 pt on landscape iPhone 16) never reports it crossing into the fold keep-out band.
            .padding(.trailing, 1)
            .frame(width: leadingWidth)

            // Center fold keep-out band (80 pt on Duo open): hairline only, zero interactive controls
            Rectangle()
                .fill(YardageBook.hairline)
                .frame(width: 1)
                .frame(width: bandWidth)
                .background(YardageBook.paper)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            // Trailing pane: matte-paper Yardage Book side rail
            duoRightRail
                .frame(width: trailingWidth)
                .background(YardageBook.paper)
        }
    }

    // MARK: Full-bleed Map Backdrop (Satellite or Stylized Yardage Book Canvas)

    @ViewBuilder
    private var holeMapBackdrop: some View {
        GeometryReader { proxy in
            holeMapContent(obstacles: hudObstacles(size: proxy.size))
        }
    }

    /// Footprints of the shot callouts and the target reticle on the live satellite map, so its labels move clear
    /// of them instead of hiding underneath (wide layout on hole 7).
    private func hudObstacles(size: CGSize) -> [SurveyLabelLayout.Rect] {
        guard let anchors = satelliteAnchors(size: size) else { return [] }
        let plan = shotPlan(tee: anchors.tee, green: anchors.green, size: size)
        return PlayHUDCalloutLayout.obstacles(plan: plan, size: size)
    }

    @ViewBuilder
    private func holeMapContent(obstacles: [SurveyLabelLayout.Rect]) -> some View {
        if let loaded = loadedSurvey, !useSketchMap, !session.competitionMode {
            let elevation = surveys.elevation(course: course, hole: hole.number)
            SurveySatelliteHoleView(
                map: loaded.map,
                elevation: elevation,
                framing: .wholeHole,
                title: "\(course.displayName) · Hole \(hole.number)",
                fullBleed: true,
                bottomBand: twoPaneLayout ? SurveySatelliteHoleView.playHUDTwoPaneBottomBand
                                          : SurveySatelliteHoleView.playHUDBottomBand,
                showArcs: showDistanceArcs,
                hudObstacles: obstacles
            )
        } else {
            StylizedHoleCanvasView(
                holeNumber: hole.number,
                par: hole.par ?? 4,
                lengthYards: holeLengthYards
            )
        }
    }

    // MARK: Top Floating HUD Bar

    private var topHUDBar: some View {
        HStack(spacing: 8) {
            Button {
                session.selectedTab = .home
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: DuoLayoutRules.minTouchTargetPt, height: DuoLayoutRules.minTouchTargetPt)
                    .background(PlayHUDPalette.carbon, in: Circle())
                    .overlay(Circle().stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Home")
            .accessibilityIdentifier("play.hud.back")

            HStack(spacing: 0) {
                Button {
                    showHolePicker = true
                } label: {
                    HStack(spacing: 4) {
                        Text("\(hole.number)")
                            .font(YardageBook.text(.title3, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(PlayHUDPalette.mutedLight)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: 48, minHeight: DuoLayoutRules.minTouchTargetPt)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Select hole, currently hole \(hole.number)")
                .accessibilityIdentifier("play.hud.holeDropdown")

                Rectangle().fill(PlayHUDPalette.carbonBorder).frame(width: 1, height: 28)

                hudStatColumn(
                    label: "Mid Green",
                    value: "\(holeLengthYards)",
                    suffix: "Yds",
                    emphasized: true,
                    id: "play.hud.midGreen"
                )
                hudStatColumn(
                    label: "Par",
                    value: hole.par.map(String.init) ?? "—",
                    suffix: nil,
                    emphasized: false,
                    id: "play.hud.par"
                )
                hudStatColumn(
                    label: effectiveTee.displayName,
                    value: hole.yards[effectiveTee].map(String.init) ?? "—",
                    suffix: nil,
                    emphasized: false,
                    id: "play.hud.teeYards"
                )
                hudStatColumn(
                    label: "Handicap",
                    value: hole.strokeIndex.map(String.init) ?? "—",
                    suffix: nil,
                    emphasized: false,
                    id: "play.hud.handicap"
                )
            }
            .padding(.trailing, 8)
            .fixedSize(horizontal: true, vertical: false)
            .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
        }
    }

    private func hudStatColumn(label: String, value: String, suffix: String?, emphasized: Bool, id: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PlayHUDPalette.mutedLight)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: emphasized ? 19 : 16, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let suffix {
                    Text(suffix)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PlayHUDPalette.mutedLight)
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        // Keep the natural width so "503 Yds" never truncates to "5..." in the narrow Duo leading pane.
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: Right Floating Rail (Compact Portrait)

    private var rightFloatingRail: some View {
        VStack(spacing: 10) {
            // Green Maps thumbnail card
            if showGreenMapsButton {
            Button {
                showGreenMap = true
            } label: {
                VStack(spacing: 5) {
                    GreenContourPreviewGraphic()
                        .frame(width: 44, height: 50)
                    Text("Green\nMaps")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PlayHUDPalette.hudBlue)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                .frame(width: 68, height: 96)
                .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Green Maps")
            .accessibilityIdentifier("play.hud.greenMaps")
            }

            // Wind card — completely hidden in Competition Mode
            if !session.competitionMode {
                Button {
                    showWindSheet = true
                } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 3) {
                            Text("Wind")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(PlayHUDPalette.hudBlue)
                                .accessibilityHidden(true)
                        }
                        Image(systemName: "arrow.up")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(wind.directionDegrees))
                            .accessibilityHidden(true)
                        Text("\(wind.speedMph) mph")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    .frame(width: 68, height: 84)
                    .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Wind, \(wind.speedMph) miles per hour, \(wind.directionLabel)")
                .accessibilityIdentifier("play.hud.wind")
            }

            // Quick-action vertical pill: Zoom / Score & Note / Tools
            VStack(spacing: 0) {
                Button {
                    if let loaded = loadedSurvey, !useSketchMap, !session.competitionMode {
                        let elev = surveys.elevation(course: course, hole: hole.number)
                        fullScreen.open(map: loaded.map, elevation: elev, title: "\(course.displayName) · Hole \(hole.number)")
                    } else {
                        resetTargetIfNeeded(force: true)
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 68, height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loadedSurvey != nil ? "Expand the satellite map to full screen" : "Recenter target crosshair")
                .accessibilityIdentifier(loadedSurvey != nil && !useSketchMap && !session.competitionMode ? "survey.expand" : "play.hud.zoom")

                Rectangle().fill(PlayHUDPalette.carbonBorder).frame(width: 44, height: 1)

                Button {
                    showScoreSheet = true
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 68, height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hole score and shot notes")
                .accessibilityIdentifier("play.hud.score")

                Rectangle().fill(PlayHUDPalette.carbonBorder).frame(width: 44, height: 1)

                Button {
                    showToolsSheet = true
                } label: {
                    VStack(spacing: 3) {
                        Text("Tools")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        Image(systemName: "chevron.right.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(PlayHUDPalette.hudBlue)
                            .accessibilityHidden(true)
                    }
                    .frame(width: 68, height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hole tools and settings")
                .accessibilityIdentifier("play.hud.tools")
            }
            .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
        }
    }

    // MARK: Bottom Floating Hole Switcher

    private var bottomHoleSwitcher: some View {
        HStack(spacing: 0) {
            Button {
                let prev = hole.number > 1 ? hole.number - 1 : 18
                session.selectHole(prev)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: DuoLayoutRules.minTouchTargetPt)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous hole")
            .accessibilityIdentifier("play.hud.prevHole")

            Button {
                showHolePicker = true
            } label: {
                Text("Hole \(hole.number)")
                    .font(YardageBook.text(.headline, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 96, minHeight: DuoLayoutRules.minTouchTargetPt)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hole \(hole.number)")
            .accessibilityIdentifier("play.hud.currentHole")

            Button {
                let next = hole.number < 18 ? hole.number + 1 : 1
                session.selectHole(next)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: DuoLayoutRules.minTouchTargetPt)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next hole")
            .accessibilityIdentifier("play.hud.nextHole")
        }
        .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.hud.holeSwitcher")
    }

    // MARK: Duo Open Trailing Matte-Paper Rail

    private var duoRightRail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                YardageHeader(title: "Hole \(hole.number) · Caddie", subtitle: course.displayName)

                // Sections, so the golfer can leave Play from the trailing pane (the sidebar steps aside on Play).
                // One row when the pane is wide enough; otherwise the sections wrap onto a second row so
                // "19th Hole" is never clipped at the trailing edge (landscape iPhone two-pane).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(GolferSession.Tab.barTabs) { tab in sectionTabButton(tab) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(Array(GolferSession.Tab.barTabs.prefix(3))) { tab in sectionTabButton(tab) }
                        }
                        HStack(spacing: 6) {
                            ForEach(Array(GolferSession.Tab.barTabs.dropFirst(3))) { tab in sectionTabButton(tab) }
                        }
                    }
                }

                // Green Map Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        CardTitle(text: "Green Maps")
                        Spacer(minLength: 0)
                        Button("Open") { showGreenMap = true }
                            .buttonStyle(.yardage(.secondary))
                            .accessibilityIdentifier("play.hud.greenMaps")
                    }
                    HStack(spacing: 14) {
                        GreenContourPreviewGraphic()
                            .frame(width: 54, height: 60)
                            .padding(6)
                            .background(PlayHUDPalette.carbon, in: RoundedRectangle(cornerRadius: 10))
                        if let d = session.displayedDistances {
                            HStack(spacing: 16) {
                                yardageStat("Front", d.front)
                                yardageStat("Mid", d.center)
                                yardageStat("Back", d.back)
                            }
                        } else {
                            Text("Front / Mid / Back yardages available when mapped.")
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                        }
                    }
                }
                .sheetCard()

                // Wind Control (hidden in Competition Mode)
                if !session.competitionMode {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            CardTitle(text: "Wind")
                            Spacer(minLength: 0)
                            Text("\(wind.speedMph) mph · \(wind.directionLabel)")
                                .font(YardageBook.text(.subheadline, weight: .semibold).monospacedDigit())
                                .foregroundStyle(YardageBook.ink)
                        }
                        HStack(spacing: 8) {
                            Button("-2 mph") { wind = WindCondition(speedMph: wind.speedMph - 2, directionDegrees: wind.directionDegrees) }
                                .buttonStyle(.yardage(.secondary))
                                .accessibilityIdentifier("play.wind.minus")
                            Button("+2 mph") { wind = WindCondition(speedMph: wind.speedMph + 2, directionDegrees: wind.directionDegrees) }
                                .buttonStyle(.yardage(.secondary))
                                .accessibilityIdentifier("play.wind.plus")
                            Button("Rotate") { wind = WindCondition(speedMph: wind.speedMph, directionDegrees: wind.directionDegrees + 45) }
                                .buttonStyle(.yardage(.secondary))
                                .accessibilityIdentifier("play.wind.rotate")
                        }
                    }
                    .sheetCard()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("play.hud.wind")
                }

                // Quick Score & Round Card
                scoreCardContent

                // Voice Caddie
                VoiceCaddieBar()

                // Tools, Competition Mode, Tees, Map Style & Elevation Details
                toolsCardContent
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
    }

    private func sectionTabButton(_ tab: GolferSession.Tab) -> some View {
        Button(tab.title) { session.selectedTab = tab }
            .buttonStyle(.yardage(tab == session.selectedTab ? .primary : .secondary))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(tab == session.selectedTab ? .isSelected : [])
            .accessibilityIdentifier(tab.identifier)
    }

    // MARK: Shared Card & Sheet Content

    private var scoreCardContent: some View {
        let player = session.liveRound?.golfer.id ?? LiveRound.golferID
        let currentScore = session.score(player: player, hole: hole.number)
        let par = hole.par ?? 4

        return VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Hole \(hole.number) score")
            if let round = session.liveRound {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentScore.map { "\($0) strokes" } ?? "No score")
                            .font(YardageBook.heading(.title3).monospacedDigit())
                            .foregroundStyle(YardageBook.ink)
                            .accessibilityIdentifier("play.score.value")
                        Text("\(round.course.displayName) · \(round.golferHolesPlayed) scored · Par \(par)")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    Spacer(minLength: 0)
                    Button {
                        session.adjustScore(player: player, hole: hole.number, delta: -1)
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityLabel("Fewer strokes")
                    .accessibilityIdentifier("play.score.minus")

                    Button {
                        session.adjustScore(player: player, hole: hole.number, delta: 1)
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.yardage(.primary))
                    .accessibilityLabel("More strokes")
                    .accessibilityIdentifier("play.score.plus")
                }

                // Putts on this hole, for putts that were not spoken. Same minus / plus controls as strokes.
                if player == LiveRound.golferID {
                    let putts = session.putts(hole: hole.number)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(putts.map { "\($0) " + ($0 == 1 ? "putt" : "putts") } ?? "Putts not recorded")
                                .font(YardageBook.text(.headline, weight: .semibold).monospacedDigit())
                                .foregroundStyle(YardageBook.ink)
                                .accessibilityIdentifier("play.putts.value")
                            Text("Putts on hole \(hole.number)")
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                        }
                        Spacer(minLength: 0)
                        Button {
                            session.adjustPutts(hole: hole.number, delta: -1)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityLabel("Fewer putts")
                        .accessibilityIdentifier("play.putts.minus")

                        Button {
                            session.adjustPutts(hole: hole.number, delta: 1)
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.yardage(.primary))
                        .accessibilityLabel("More putts")
                        .accessibilityIdentifier("play.putts.plus")
                    }
                }

                if session.isConfirmingEndRound {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("End and lock this round?")
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                        HStack(spacing: 8) {
                            Button("End round") { session.confirmEndRound() }
                                .buttonStyle(.yardage(.destructive))
                                .accessibilityIdentifier("play.confirmEndRound")
                            Button("Keep playing") { session.cancelEndRound() }
                                .buttonStyle(.yardage(.secondary))
                                .accessibilityIdentifier("play.keepPlaying")
                        }
                    }
                } else {
                    Button("End round") { session.requestEndRound() }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("play.endRound")
                }
            } else {
                Button("Start round at \(course.displayName)") { session.startRound(course: course) }
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("play.startRound")
            }
        }
        .sheetCard()
    }

    private var toolsCardContent: some View {
        let calc = model.playsLikeCalculator
        return VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Tools & Competition")
            CompetitionModeRow()

            if model.competitionMode {
                Text(PlaysLikeCalculator.competitionModeNote)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("competition-mode-note")
            } else if let delta = calc.elevationDeltaFeet(for: hole), let adjust = calc.adjustment(for: hole) {
                HStack(spacing: 20) {
                    factPair("Elevation", String(format: "%+.0f ft", delta), id: "elevation-row")
                    factPair("Plays like", adjust == 0 ? "Even" : "\(adjust > 0 ? "+" : "")\(adjust) yd", id: "plays-like-row")
                }
                Text(PlaysLikeCalculator.elevationProvenance)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }

            Divider().overlay(YardageBook.hairline)

            VStack(alignment: .leading, spacing: 6) {
                Text("Tee")
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                HStack(spacing: 8) {
                    ForEach(Tee.allCases, id: \.self) { tee in
                        if hole.yards[tee] != nil {
                            Button(tee.displayName) { selectedTee = tee }
                                .buttonStyle(.yardage(tee == effectiveTee ? .primary : .secondary))
                                .accessibilityIdentifier("play.tee.\(tee.rawValue)")
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Map view")
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                HStack(spacing: 8) {
                    Button("Satellite") { useSketchMap = false }
                        .buttonStyle(.yardage(!useSketchMap ? .primary : .secondary))
                        .accessibilityIdentifier("play.mapStyle.satellite")
                    Button("Sketch") { useSketchMap = true }
                        .buttonStyle(.yardage(useSketchMap ? .primary : .secondary))
                        .accessibilityIdentifier("play.mapStyle.sketch")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Course")
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                SpokaneCoursePicker()
            }

            HStack(spacing: 20) {
                factPair("Par", hole.par.map(String.init) ?? "—", id: "play.tools.par")
                factPair("Stroke index", hole.strokeIndex.map(String.init) ?? "—", id: "play.tools.strokeIndex")
            }

            if let loaded = loadedSurvey, !session.competitionMode {
                let elev = surveys.elevation(course: course, hole: hole.number)
                Button("Full-screen satellite zoom") {
                    showToolsSheet = false
                    fullScreen.open(map: loaded.map, elevation: elev, title: "\(course.displayName) · Hole \(hole.number)")
                }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("play.tools.fullscreen")
            }
        }
        .sheetCard()
    }

    private func yardageStat(_ label: String, _ yards: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Text("\(yards) yd")
                .font(YardageBook.text(.headline, weight: .bold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
        }
    }

    private func factPair(_ label: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Text(value)
                .font(YardageBook.text(.body, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: Sheets

    /// Pinned matte-paper sheet header with the title and a Done button (44 pt or larger). Drawn by the sheet itself
    /// rather than a navigation-bar toolbar item, because the closed iPhone Duo hid the navigation bar inside `.sheet`,
    /// which left no way to dismiss Tools.
    private func playSheetHeader(title: String, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(YardageBook.text(.headline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button("Done", action: dismiss)
                .font(YardageBook.text(.body, weight: .semibold))
                .foregroundStyle(YardageBook.booked)
                .padding(.horizontal, 8)
                .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityLabel("Done")
                .accessibilityIdentifier("sheet.done")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(YardageBook.paper)
        .overlay(alignment: .bottom) {
            Rectangle().fill(YardageBook.hairline).frame(height: 1)
        }
    }

    private var holePickerSheet: some View {
        NavigationStack {
            ScrollView {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<3, id: \.self) { row in
                        GridRow {
                            ForEach(1...6, id: \.self) { col in
                                let num = row * 6 + col
                                let isSelected = num == hole.number
                                Button {
                                    session.selectHole(num)
                                    showHolePicker = false
                                } label: {
                                    Text("\(num)")
                                        .font(YardageBook.text(.headline, weight: .bold).monospacedDigit())
                                        .frame(maxWidth: .infinity, minHeight: 50)
                                        .foregroundStyle(isSelected ? YardageBook.sheet : YardageBook.ink)
                                        .background(isSelected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(YardageBook.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Hole \(num)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(YardageBook.paper)
            .navigationTitle("Select Hole")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Select Hole") { showHolePicker = false }
            }
        }
        .presentationDetents([.medium])
    }

    private var greenMapSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let loaded = loadedSurvey, !session.competitionMode, loaded.green != nil {
                        PlayGreenDetailView(holeNumber: hole.number, green: loaded.green,
                                            competitionMode: session.competitionMode, pin: $greenPin,
                                            startInHeatmap: greenStartsInHeatmap) { showGreenMap = false }
                        SurveySatelliteHoleView(map: loaded.map, elevation: nil, framing: .green)
                    } else {
                        PlayGreenDetailView(holeNumber: hole.number, green: nil,
                                            competitionMode: session.competitionMode, pin: $greenPin) { showGreenMap = false }
                        if let d = session.displayedDistances {
                            Text("Front \(d.front) yd · Mid \(d.center) yd · Back \(d.back) yd")
                                .font(YardageBook.body.monospacedDigit())
                                .foregroundStyle(YardageBook.ink)
                        }
                    }
                }
                .padding(16)
            }
            .background(YardageBook.paper)
            .navigationTitle("Green Maps · Hole \(hole.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Green Maps · Hole \(hole.number)") { showGreenMap = false }
            }
        }
    }

    private var windSheet: some View {
        NavigationStack {
            // Plays Like for the approach from the target to the green, the shot the wind matters most for.
            let plan = shotPlan
            PlayWindAdjustView(
                wind: $wind,
                actualYards: plan.targetToGreenRawYards,
                playsLikeYards: plan.targetToGreenPlaysLikeYards ?? plan.targetToGreenRawYards,
                clubCode: plan.recommendedClubShortCode,
                onBack: { showWindSheet = false }
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Plays Like") { showWindSheet = false }
            }
        }
    }

    private var voiceNotesSheet: some View {
        NavigationStack {
            ScrollView {
                PlayVoiceNotesView(course: course, courseName: course.displayName, holeNumber: hole.number, par: hole.par) {
                        session.saveVoiceNoteStats($0)
                    }
                    .padding(16)
            }
            .background(YardageBook.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Voice Notes") { showVoiceNotes = false }
            }
        }
    }

    private var scoreSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    scoreCardContent
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(text: "Shot note")
                        TextField("Add a note for hole \(hole.number) (optional)", text: $shotNoteDraft)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("play.score.noteField")
                        Button("Save note to Voice Caddie") {
                            let trimmed = shotNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            session.logUtterance("Hole \(hole.number) note: \(trimmed)", confidence: 1.0)
                            shotNoteDraft = ""
                        }
                        .buttonStyle(.yardage(.secondary, fillsWidth: true))
                        .accessibilityIdentifier("play.score.saveNote")
                    }
                    .sheetCard()
                }
                .padding(16)
            }
            .background(YardageBook.paper)
            .navigationTitle("Score & Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Score & Notes") { showScoreSheet = false }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var toolsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PlayToolsDrawer(
                        useSketchMap: $useSketchMap,
                        showDistanceArcs: $showDistanceArcs,
                        showGreenMapsButton: $showGreenMapsButton,
                        competitionMode: session.competitionMode,
                        onOpenGreenMaps: {
                            showToolsSheet = false
                            greenStartsInHeatmap = false
                            showGreenMap = true
                        },
                        onVoiceNotes: {
                            // Close the Tools sheet first; a second sheet cannot open while it is still up.
                            showToolsSheet = false
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(450))
                                showVoiceNotes = true
                            }
                        }
                    )
                    toolsCardContent
                    VoiceCaddieBar()
                }
                .padding(16)
            }
            .background(YardageBook.paper)
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                playSheetHeader(title: "Tools") { showToolsSheet = false }
            }
        }
    }
}
