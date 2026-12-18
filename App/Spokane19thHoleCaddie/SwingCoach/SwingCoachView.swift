import PhotosUI
import SpokaneGolfCore
import SwiftUI

/// The Swing tab: the on-device Swing Coach, or the locked view while Competition Mode is on (USGA Rule 4.3a).
struct SwingTabView: View {
    @Environment(AppSessionModel.self) private var model
    let layout: SwingCoachView.Layout

    var body: some View {
        if model.swingCoachLocked {
            SwingCoachLockedView()
        } else {
            SwingCoachView(layout: layout)
                .screenRoot("swing.root")
        }
    }
}

/// The on-device Swing Coach. One pane below 760 pt; two panes either side of the fold keep-out band at 760 pt and up
/// (frame, keyframes and marks on the left; coach answers and numbers on the right). Pane widths come from
/// DuoLayoutRules via RootWorkspaceView, so nothing here reads the screen size and nothing sits in the band.
struct SwingCoachView: View {
    enum Layout: Equatable {
        case compact
        case twoPane(leadingWidth: CGFloat, bandWidth: CGFloat, trailingWidth: CGFloat)
    }

    let layout: Layout
    /// Two panes on the Swing tab have no sidebar, so the leading column starts with the sections list.
    var showsSections = false
    @Environment(AppSessionModel.self) private var model
    @State private var pickerItem: PhotosPickerItem?
    /// Height of the visible scroll area, used to keep the whole swing drawing above the tab bar on short screens.
    @State private var viewportHeight: CGFloat = 0
    /// Bottom edge of the visible scroll area in global coordinates.
    @State private var viewportBottomY: CGFloat = 0

    private var coach: SwingCoachModel { model.swingCoach }

    var body: some View {
        Group {
            switch layout {
            case .compact:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        studyColumn
                        coachColumn
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            case let .twoPane(leadingWidth, bandWidth, trailingWidth):
                HStack(spacing: 0) {
                    ScrollView {
                        studyColumn.padding(16)
                    }
                    .scrollIndicators(.hidden)
                    .frame(width: leadingWidth)

                    // Fold keep-out band: a hairline only, never interactive.
                    Rectangle()
                        .fill(YardageBook.hairline)
                        .frame(width: 1)
                        .frame(width: bandWidth)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    ScrollView {
                        coachColumn.padding(16)
                    }
                    .scrollIndicators(.hidden)
                    .frame(width: trailingWidth)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            viewportHeight = height
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).maxY
        } action: { y in
            viewportBottomY = y
        }
        .task {
            #if DEBUG
            coach.applyScreenshotLaunchArguments()
            #endif
            await coach.refreshHistory()
        }
        .sheet(item: Binding(get: { coach.playback }, set: { if $0 == nil { coach.closePlayback() } })) { playback in
            SwingVideoSheet(playback: playback, coach: coach) { coach.closePlayback() }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            coach.startImport(item)
        }
    }

    // MARK: Left: the swing itself

    private var studyColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsSections {
                SwingSectionsList()
            }
            YardageHeader(title: "Swing Coach", subtitle: "Down-the-line or face-on view")
            importBar
            if coach.isSample {
                Text(SampleSwingSequence.label)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("swing-sample-label")
            }
            if let saved = coach.savedSwingLabel {
                Text(saved)
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("swing-reopened-label")
            }
            if coach.isAnalyzing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Analyzing on-device…")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
            if let message = coach.errorMessage {
                Text(message)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
            }
            cameraControls
            frameView
            SegmentedButtons(
                label: "Keyframe",
                options: SwingKeyframePhase.allCases.map { (value: $0, title: $0.title) },
                selection: Binding(get: { coach.session.selectedPhase }, set: { coach.select($0) })
            )
            overlayToggles
        }
    }

    /// Which camera view the numbers were read as, plus Auto / Down the line / Face on to change it.
    private var cameraControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let badge = coach.cameraBadge {
                Text(badge)
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(YardageBook.hairline, lineWidth: 1))
                    .accessibilityIdentifier("swingCoach.cameraBadge")
            }
            SegmentedButtons(
                label: "Camera view",
                options: [
                    (value: Optional<SwingCameraView>.none, title: "Auto"),
                    (value: Optional(SwingCameraView.downTheLine), title: "Down the line"),
                    (value: Optional(SwingCameraView.faceOn), title: "Face on"),
                ],
                selection: Binding(get: { coach.cameraViewChoice }, set: { coach.setCameraView($0) })
            )
            .disabled(coach.isAnalyzing)
        }
    }

    private var importBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                    Text("Import Swing Video")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.sheet)
                        .padding(.horizontal, 14)
                        .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                        .background(YardageBook.booked, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(coach.isAnalyzing)
                .accessibilityIdentifier("swing-import")

                if !coach.isSample {
                    Button { coach.showSample() } label: {
                        Text("Show sample")
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                            .padding(.horizontal, 14)
                            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(OnDeviceSwingPoseExtractor.privacyNote)
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(YardageBook.arrived)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(YardageBook.arrived.opacity(0.5), lineWidth: 1))
                .accessibilityIdentifier("swing-privacy-badge")
        }
    }

    private var frameView: some View {
        let phase = coach.session.selectedPhase
        if let previewTime = coach.playbackPreviewTime, let report = coach.report {
            return AnyView(playbackPreview(time: previewTime, report: report))
        }
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            SwingOverlayStage(
                aspectRatio: coach.capture.aspectRatio,
                stackedMaxHeight: canvasMaxHeight,
                sideMaxHeight: sideCanvasMaxHeight,
                visibleBottomY: visibleBottomY,
                reservesSelectorRoom: reservesSelectorRoom
            ) {
                SwingOverlayCanvas(
                    frame: coach.frame(for: phase),
                    still: coach.stills[phase],
                    aspectRatio: coach.capture.aspectRatio,
                    overlay: coach.report?.overlay,
                    keyframes: coach.report?.keyframes,
                    phase: phase,
                    visible: coach.session.visibleOverlays,
                    hipShiftLabel: coach.report?.metric(.hipShiftTowardBall)?.formattedValue,
                    swingPlaneOverride: coach.resolvedSwingPlane,
                    comparison: coach.comparisonPath
                )
            } legend: {
              VStack(alignment: .leading, spacing: 10) {
                SwingOverlayLegend(
                    showHandPath: coach.session.visibleOverlays.contains(.handPath),
                    showSwingPlane: coach.session.visibleOverlays.contains(.swingPlane) && coach.resolvedSwingPlane != nil,
                    comparisonLabel: coach.comparisonPath?.label,
                    comparisonShortLabel: coach.comparisonShortLabel,
                    onClearComparison: { coach.clearComparison() }
                )
                if !coach.comparableHistory.isEmpty {
                    compareBar
                }
              }
            }

        })
    }

    /// Playback overlay preview on the built-in sample: the same synchronized overlay the video sheet draws, at one
    /// moment in the downswing, on the plain sheet because the sample swing has no video.
    private func playbackPreview(time: Double, report: SwingAnalysisReport) -> some View {
        let livePath = SwingOverlayMath.handPath(handPath: report.overlay.handPath, keyframes: report.keyframes,
                                                 frames: coach.capture.frames, upTo: time)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Playback overlay preview · sample swing")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("swing-playback-preview-label")
            SwingOverlayStage(
                aspectRatio: coach.capture.aspectRatio,
                stackedMaxHeight: canvasMaxHeight,
                sideMaxHeight: sideCanvasMaxHeight,
                visibleBottomY: visibleBottomY,
                reservesSelectorRoom: reservesSelectorRoom
            ) {
                SwingOverlayCanvas(
                    frame: SwingOverlayMath.poseFrame(in: coach.capture, at: time),
                    still: nil,
                    aspectRatio: coach.capture.aspectRatio,
                    overlay: report.overlay,
                    keyframes: report.keyframes,
                    phase: .impact,
                    visible: coach.session.visibleOverlays,
                    hipShiftLabel: nil,
                    splitHandPathOverride: livePath,
                    swingPlaneOverride: coach.resolvedSwingPlane,
                    comparison: coach.comparisonPath,
                    isOverVideo: false
                )
            } legend: {
                SwingOverlayLegend(
                    showHandPath: true,
                    showSwingPlane: coach.session.visibleOverlays.contains(.swingPlane) && coach.resolvedSwingPlane != nil,
                    comparisonLabel: coach.comparisonPath?.label,
                    comparisonShortLabel: coach.comparisonShortLabel
                )
            }
        }
    }

    /// At most 460 pt, and on a short screen no taller than about 42% of the visible area, so the full 9:16 drawing
    /// and its four key-position labels stay above the tab bar on the closed iPhone Duo (678 pt tall).
    private var canvasMaxHeight: CGFloat {
        guard viewportHeight > 0 else { return 460 }
        if viewportHeight >= 720 { return 460 }
        // Leave about 80 pt under the drawing for the wrapped legend above the tab bar.
        return min(460, max(200, viewportHeight * 0.42 - 36))
    }

    /// When the legend sits beside the drawing instead of under it, the drawing can use the height the legend used
    /// to take, so it grows on short screens such as the closed iPhone Duo.
    /// Global y the drawing must stay above. The scroll area already ends at the top of the tab bar, so only a small gap is kept.
    private var visibleBottomY: CGFloat {
        viewportBottomY > 0 ? viewportBottomY - Self.tabBarClearance : 0
    }

    private static let tabBarClearance: CGFloat = 6
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// On tall phones in portrait (iPhone 16, viewport 640 pt and up) the drawing may otherwise grow until its bottom
    /// is just above the tab bar, which pushes the keyframe selector under the tab bar when a line above the drawing
    /// (the saved-swing label in comparison, the preview label) moves the drawing down. Reserve room for the selector.
    /// Short screens such as the closed iPhone Duo keep their current sizing.
    private var reservesSelectorRoom: Bool { viewportHeight >= 640 && verticalSizeClass != .compact }

    private var sideCanvasMaxHeight: CGFloat {
        guard viewportHeight > 0 else { return 460 }
        if viewportHeight >= 720 { return 460 }
        return min(460, max(220, viewportHeight * 0.42 + 44))
    }

    private var compareBar: some View {
        Menu {
            if coach.comparedEntry != nil {
                Button("Clear comparison") { coach.clearComparison() }
                Divider()
            }
            ForEach(coach.comparableHistory) { row in
                Button {
                    coach.compareEntry(row.id)
                } label: {
                    let prefix = coach.comparedEntry?.id == row.id ? "✓ " : ""
                    Text("\(prefix)\(row.savedAt.formatted(date: .abbreviated, time: .shortened)) · Score \(row.score)")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "line.diagonal")
                Text(coach.comparedEntry == nil ? "Compare swings" : "Change swing")
                    .font(.system(.footnote, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .foregroundStyle(YardageBook.booked)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("swing-compare-picker")
    }

    private var overlayToggles: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Marks")
                .font(YardageBook.heading(.subheadline))
                .foregroundStyle(YardageBook.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(SwingOverlayKind.allCases, id: \.self) { kind in
                    let planeUnavailable = kind == .swingPlane && coach.resolvedSwingPlane == nil
                    let isOn = coach.session.visibleOverlays.contains(kind) && !planeUnavailable
                    Button { coach.toggle(kind) } label: {
                        Text(kind.title)
                            .font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(planeUnavailable ? YardageBook.quietInk : (isOn ? YardageBook.sheet : YardageBook.ink))
                            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(isOn ? YardageBook.ink : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(planeUnavailable)
                    .accessibilityLabel(planeUnavailable ? "\(kind.title) mark, down-the-line view only" : "\(kind.title) mark")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Right: the coach

    private var coachColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ask the coach")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
            quickAsk
            answerCard
            scoreCard
            findingsCard
            SwingCurrentSwingCard(coach: coach)
            SwingHistoryCard(coach: coach)
        }
    }

    /// A non-lazy 2 x 2 grid so all four pills always exist (and are reachable by VoiceOver and UI tests) even when
    /// scrolled below the fold.
    private var quickAsk: some View {
        let prompts = SwingCoachPrompt.allCases
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: prompts.count, by: 2)), id: \.self) { start in
                GridRow {
                    ForEach(prompts[start..<min(start + 2, prompts.count)], id: \.self) { prompt in
                        quickAskPill(prompt)
                    }
                }
            }
        }
    }

    private func quickAskPill(_ prompt: SwingCoachPrompt) -> some View {
        let isActive = coach.session.activePrompt == prompt
        return Button { coach.ask(prompt) } label: {
            Text(prompt.pillTitle)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(isActive ? YardageBook.sheet : YardageBook.booked)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                // Horizontal inset so longer titles such as "Coaching compare" keep clear space inside the capsule.
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                .background(isActive ? YardageBook.booked : YardageBook.sheet, in: Capsule())
                .overlay(Capsule().stroke(YardageBook.booked.opacity(0.6), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(coach.report == nil)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder private var answerCard: some View {
        if let answer = coach.answer {
            VStack(alignment: .leading, spacing: 8) {
                Text(answer.headline)
                    .font(YardageBook.heading(.title3))
                    .foregroundStyle(YardageBook.ink)
                Text("Showing \(answer.focusPhase.title)")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                ForEach(Array(answer.body.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheetCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("swing-coach-answer")
        } else {
            Text("Tap a question. The coach jumps to the keyframe that answers it and draws the marks that explain it.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    /// Green in range, red out of range, grey when the reading is informational (never judged).
    private static func color(for state: SwingMetricDisplayState) -> Color {
        switch state {
        case .inRange: return YardageBook.arrived
        case .outOfRange: return YardageBook.now
        case .informational: return YardageBook.quietInk
        }
    }

    @ViewBuilder private var scoreCard: some View {
        if let report = coach.report {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Swing score")
                        .font(YardageBook.heading())
                        .foregroundStyle(YardageBook.ink)
                    Spacer(minLength: 0)
                    Text("\(report.swingScore)")
                        .font(.system(.largeTitle, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(YardageBook.ink)
                    Text("/ 100")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                Text("Angles and distances: \(SwingMeasurementNotes.estimateLabel)")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("swing-estimate-label")
                ForEach(report.metrics, id: \.kind) { metric in
                    Divider().overlay(YardageBook.hairline)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.kind.title)
                                .font(YardageBook.body)
                                .foregroundStyle(YardageBook.ink)
                            Text("\(metric.reference.label) \(metric.formattedReference)")
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                            if let reason = metric.informationalReason {
                                Text("Not scored: \(reason)")
                                    .font(YardageBook.caption)
                                    .foregroundStyle(YardageBook.quietInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Text("~\(metric.formattedValue)")
                            .font(.system(.body, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Self.color(for: metric.displayState))
                    }
                }
                Text(SwingMeasurementNotes.benchmarkNote)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let view = report.cameraView {
                    Text("Camera: \(view.title), \(report.cameraViewSource == .manual ? "set by you" : "detected from your address position")")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("swingCoach.cameraView")
                }
                ForEach(report.notes, id: \.self) { note in
                    Text(note)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                if report.isSampleData {
                    Text(SampleSwingSequence.label)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
            .sheetCard()
        }
    }

    @ViewBuilder private var findingsCard: some View {
        if let report = coach.report, !report.findings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What to work on")
                    .font(YardageBook.heading())
                    .foregroundStyle(YardageBook.ink)
                ForEach(Array(report.findings.enumerated()), id: \.offset) { index, finding in
                    if index > 0 { Divider().overlay(YardageBook.hairline) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(index + 1). \(finding.title) · −\(finding.severity)")
                            .font(.system(.body, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                        Text(finding.detail)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Drill: \(finding.drill.title)")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.booked)
                    }
                }
            }
            .sheetCard()
        }
    }
}

/// The five sections as buttons, shown at the top of the leading pane of the Swing tab on two panes, where there is no
/// sidebar. Same look and identifiers (`tab.home` and so on) as the sidebar, so UI tests and the golfer find them.
struct SwingSectionsList: View {
    @Environment(GolferSession.self) private var session

    var body: some View {
        VStack(spacing: 6) {
            ForEach(GolferSession.Tab.barTabs) { tab in
                let selected = session.selectedTab == tab
                Button {
                    session.selectedTab = tab
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tab.systemImage)
                            .frame(width: 24)
                        Text(tab.title)
                            .font(YardageBook.text(.body, weight: selected ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(selected ? YardageBook.sheet : YardageBook.ink)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                    .background(selected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(tab.identifier)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swing.sections")
    }
}

/// Places the swing drawing and its legend. On a wide column the legend stays under the drawing. On a narrow column
/// where the drawing is limited by its height cap (a tall 9:16 card), the legend moves to the right of the drawing and
/// the drawing is allowed to grow up to sideMaxHeight, using the empty space beside it.
struct SwingOverlayStage<CanvasContent: View, LegendContent: View>: View {
    let aspectRatio: Double
    let stackedMaxHeight: CGFloat
    let sideMaxHeight: CGFloat
    /// Global y of the top of the floating tab bar; 0 until measured.
    var visibleBottomY: CGFloat = 0
    /// Keep room under the drawing for the keyframe selector and a gap above the tab bar.
    var reservesSelectorRoom: Bool = false
    @ViewBuilder let canvas: () -> CanvasContent
    @ViewBuilder let legend: () -> LegendContent

    @State private var availableWidth: CGFloat = 0
    @State private var topY: CGFloat = 0
    private let gap: CGFloat = 12
    /// Narrowest legend column beside the drawing; legend text wraps within it.
    private let sideLegendWidth: CGFloat = 124

    private var ratio: CGFloat { CGFloat(aspectRatio > 0 ? aspectRatio : 0.5625) }

    private var stackedWidth: CGFloat {
        availableWidth > 0 ? min(availableWidth, stackedMaxHeight * ratio) : 0
    }

    /// Height the drawing may use beside the legend: the side cap, and never past the tab bar from wherever the
    /// drawing starts (a reopened swing or the playback preview adds a line above it).
    private var sideHeightLimit: CGFloat {
        guard visibleBottomY > 0, topY > 0 else { return sideMaxHeight }
        let below = reservesSelectorRoom ? selectorRoom : 6
        return min(sideMaxHeight, max(160, visibleBottomY - topY - below))
    }

    /// Keyframe selector (about 44 pt) plus the gaps above it and above the tab bar.
    private var selectorRoom: CGFloat { 68 }

    private var sideWidth: CGFloat {
        guard availableWidth > 0 else { return 0 }
        return min(availableWidth - sideLegendWidth - gap, sideHeightLimit * ratio)
    }

    private var usesSideLegend: Bool {
        availableWidth > 0 && sideWidth > stackedWidth + 12
    }

    var body: some View {
        Group {
            if usesSideLegend {
                HStack(alignment: .top, spacing: gap) {
                    canvas()
                        .frame(width: sideWidth, height: sideWidth / ratio)
                    legend()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    canvas()
                        .frame(maxWidth: .infinity, maxHeight: stackedMaxHeight)
                    legend()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            availableWidth = width
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).minY
        } action: { y in
            topY = y
        }
    }
}
