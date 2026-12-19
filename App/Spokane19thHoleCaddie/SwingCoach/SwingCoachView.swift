import PhotosUI
import UniformTypeIdentifiers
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

/// The workspace is driven by session state so the review survives a change of display geometry.
struct SwingCoachView: View {
    enum Layout: Equatable {
        case compact
        case twoPane(leadingWidth: CGFloat, bandWidth: CGFloat, trailingWidth: CGFloat)
    }

    let layout: Layout
    var showsSections = false
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    @State private var pickerItem: PhotosPickerItem?
    @State private var files = false
    private var coach: SwingCoachModel { model.swingCoach }

    var body: some View {
        GeometryReader { geometry in
            switch layout {
            case .compact:
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            workspace(height: geometry.size.height).id("studio-start")
                            detail
                        }.padding(16)
                    }
                    .onChange(of: coach.reviewing) { _, _ in scroll.scrollTo("studio-start", anchor: .top) }
                    .onChange(of: coach.currentEntry?.id) { _, _ in scroll.scrollTo("studio-start", anchor: .top) }
                    .onChange(of: coach.session.selectedPhase) { _, _ in scroll.scrollTo("studio-start", anchor: .top) }
                }
            case let .twoPane(leading, band, trailing):
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if showsSections { navigation }
                            workspace(height: geometry.size.height - 54)
                        }.padding(14)
                    }.frame(width: leading)
                    Color.clear.frame(width: band).allowsHitTesting(false).accessibilityHidden(true)
                    ScrollView { detail.padding(14) }
                        .id(coach.currentEntry?.id)
                        .frame(width: trailing)
                }
            }
        }
        .background(YardageBook.paper)
        .foregroundStyle(YardageBook.ink)
        .task {
            #if DEBUG
            if !coach.reviewing { coach.applyScreenshotLaunchArguments() }
            #endif
            await coach.refreshHistory()
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.movie]) { result in
            guard !model.swingCoachLocked else { return }
            switch result {
            case .success(let url): coach.importFile(url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { coach.failed("Couldn’t open that file. Try a local video.") }
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item, !model.swingCoachLocked else { return }
            pickerItem = nil
            coach.startImport(item)
        }
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            ForEach(GolferSession.Tab.barTabs) { tab in
                Button { session.selectedTab = tab } label: {
                    Image(systemName: tab.systemImage)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(tab == .swing ? YardageBook.sheet : YardageBook.booked)
                        .background(tab == .swing ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(tab.identifier).accessibilityLabel(tab.title)
                .accessibilityAddTraits(tab == .swing ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("swing.sections")
    }

    private func workspace(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Swing Analysis").font(YardageBook.heading(.title))
                Spacer()
                if coach.reviewing && !coach.isAnalyzing {
                    Button("New") { coach.showSample() }
                        .buttonStyle(.yardage(.secondary)).accessibilityIdentifier("studio.new")
                }
            }
            if coach.isAnalyzing {
                VStack(spacing: 18) {
                    ProgressView().controlSize(.large)
                    Text(coach.stage).font(.headline)
                    Button("Cancel", action: coach.cancelImport).buttonStyle(.yardage(.secondary))
                }
                .frame(maxWidth: .infinity, minHeight: 235).sheetCard()
            } else if coach.reviewing && coach.reviewOnly {
                Label("Video review", systemImage: "film").font(.headline)
                Text("Play the clip and mark the start and end of a single swing to try again.")
                replayButton
            } else if coach.reviewing, let study = coach.study {
                review(study, height: height)
            } else {
                newSwing
            }
            if let error = coach.errorMessage { Text(error).font(YardageBook.caption).foregroundStyle(YardageBook.now) }
            Label("On this phone only · No video uploads", systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(YardageBook.arrived).accessibilityIdentifier("swing-privacy-badge")
        }
    }

    private var newSwing: some View {
        VStack(spacing: 10) {
            Button { coach.showCamera = true } label: {
                VStack(alignment: .leading, spacing: 14) {
                    StudioSequence().frame(height: 105).accessibilityHidden(true)
                    HStack {
                        Label("Record a swing", systemImage: "video.fill").font(YardageBook.heading())
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    Text("3-second countdown · Silent capture").font(.footnote)
                }
                .padding(18)
                .foregroundStyle(.white)
                .background(YardageBook.arrived, in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain).accessibilityIdentifier("studio.record")
            PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                StudioActionRow(title: "Import video", symbol: "photo.on.rectangle", tint: YardageBook.booked)
            }.buttonStyle(.plain).accessibilityIdentifier("swing-import")
            Button { files = true } label: { StudioActionRow(title: "Browse Files", symbol: "folder", tint: YardageBook.quietInk) }
                .buttonStyle(.plain).accessibilityIdentifier("studio.files")
            Button("Explore a sample swing", action: coach.demo)
                .buttonStyle(.plain).foregroundStyle(YardageBook.booked)
                .frame(minHeight: 44).accessibilityIdentifier("studio.demo")
        }
    }

    private struct StudioActionRow: View {
        let title: String
        let symbol: String
        let tint: Color

        var body: some View {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 24)
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
            }
            .foregroundStyle(tint).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 60)
            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(YardageBook.hairline))
            .contentShape(Rectangle())
        }
    }

    private var replayButton: some View {
        Button {
            Task { await coach.playVideo() }
        } label: {
            Label(coach.workingURL != nil ? "Replay & trim" : "Play original", systemImage: "play.circle.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.yardage(.secondary, fillsWidth: true))
        .disabled(coach.isLoadingVideo)
        .accessibilityIdentifier("swing-play-video")
    }

    @ViewBuilder private func review(_ study: SwingStudy, height: CGFloat) -> some View {
        let phase = coach.session.selectedPhase
        if coach.isSample && coach.currentEntry == nil {
            Text("Sample swing · Practice preview").font(.footnote.bold())
                .foregroundStyle(YardageBook.booked).accessibilityIdentifier("swing-sample-label")
        } else if let label = coach.savedSwingLabel {
            Text(label).font(.footnote).accessibilityIdentifier("swing-reopened-label")
        }
        HStack {
            Text(study.viewLabel).accessibilityIdentifier("swingCoach.cameraBadge")
            Spacer()
            if let angle = study.roll, abs(angle) >= 0.5, !coach.showOriginal {
                Text("Leveled \(Int(abs(angle).rounded()))°").foregroundStyle(YardageBook.arrived)
            } else { Text("\(study.frames) poses") }
        }.font(.footnote.weight(.medium))
        let canvasHeight = min(510, max(200, height * 0.46))
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(coach.stills.isEmpty ? YardageBook.sheet : YardageBook.ink)
            SwingOverlayCanvas(
                frame: coach.frame(for: phase), still: coach.stills[phase], aspectRatio: coach.capture.aspectRatio,
                overlay: coach.report?.overlay, keyframes: coach.report?.keyframes, phase: phase,
                visible: coach.visibleMarks, hipShiftLabel: nil,
                swingPlaneOverride: coach.resolvedSwingPlane, comparison: coach.permittedPath
            )
            .modifier(StudioLevel(angle: coach.rotation, aspect: coach.capture.aspectRatio))
        }
        .frame(maxWidth: .infinity).frame(height: canvasHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("studio.stage")
        HStack(spacing: 5) {
            ForEach(SwingKeyframePhase.allCases, id: \.self) { moment in
                Button { coach.select(moment) } label: {
                    VStack(spacing: 4) {
                        Text(moment == .impact ? "Return" : moment.title).font(.footnote.bold()).minimumScaleFactor(0.75)
                        if let frame = coach.frame(for: moment) {
                            Text(String(format: "%.2f s", frame.timestamp)).font(.caption2).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(phase == moment ? YardageBook.sheet : YardageBook.ink)
                    .background(phase == moment ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(phase == moment ? .isSelected : [])
                .accessibilityIdentifier("studio.phase.\(moment.rawValue)")
            }
        }
        HStack {
            if coach.workingURL != nil || coach.videoIdentifier != nil { replayButton }
            if !coach.stills.isEmpty || study.roll != nil {
                Button(coach.showOriginal ? "Analysis" : "Original") { coach.showOriginal.toggle() }
                    .buttonStyle(.yardage(.secondary)).accessibilityIdentifier("studio.original")
            }
        }
        if let message = coach.videoMessage { Text(message).font(.footnote).foregroundStyle(YardageBook.now) }
        if !coach.showOriginal {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([SwingOverlayKind.skeleton, .handPath, .addressLine, .swingPlane], id: \.self) { kind in
                        if kind != .swingPlane || (study.view == .downTheLine && study.canCompare && coach.resolvedSwingPlane != nil) {
                            let on = coach.visibleMarks.contains(kind)
                            Button { coach.toggle(kind) } label: {
                                Label(kind.title, systemImage: on ? "checkmark.circle.fill" : "circle")
                                    .font(.footnote.weight(.medium)).padding(.horizontal, 10).frame(minHeight: 44)
                                    .foregroundStyle(on ? YardageBook.arrived : YardageBook.quietInk)
                                    .background(YardageBook.sheet, in: Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
        }
        if coach.visibleMarks.contains(.handPath) {
            SwingOverlayLegend(showHandPath: true, showSwingPlane: coach.visibleMarks.contains(.swingPlane),
                               comparisonLabel: coach.permittedPath?.label,
                               comparisonShortLabel: coach.permittedPath == nil ? nil : coach.comparisonShortLabel,
                               onClearComparison: { coach.clearComparison() })
        }
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 14) {
            if coach.reviewing, let study = coach.study, !coach.isAnalyzing {
                SegmentedButtons(label: "Review", options: StudioPanel.allCases.map { (value: $0, title: $0.rawValue) },
                                 selection: Binding(get: { coach.panel }, set: { coach.panel = $0 }))
                switch coach.panel {
                case .coach: lesson(study)
                case .measurements: measurements(study)
                case .compare: comparison
                }
            } else if !coach.isAnalyzing {
                if !coach.reviewOnly {
                    YardageHeader(title: "Your swings", subtitle: "Revisit a session or compare hand paths")
                    if coach.history.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Your first recording").font(.headline)
                            Text("Set the phone near hand height, facing you or looking down the target line. Keep your feet and club in view. A slight angle is fine.")
                            Text("Already have a video? Import it as it is. You can isolate one swing after it opens.")
                        }.font(.subheadline).sheetCard()
                    } else {
                        SwingHistoryCard(coach: coach)
                    }
                }
                Text("History keeps the readings and pose points. Temporary recordings are removed when you start a new review.")
                    .font(.footnote).foregroundStyle(YardageBook.quietInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lesson(_ study: SwingStudy) -> some View {
        let focus = study.focus
        return VStack(alignment: .leading, spacing: 12) {
            Text("FOCUS FOR THIS SWING").font(.caption.bold()).tracking(1.4).foregroundStyle(YardageBook.arrived)
            Text(focus.title).font(YardageBook.heading(.title2))
            Text(focus.evidence)
            if let up = study.backswing, let down = study.downswing, let ratio = study.rhythm {
                Text(String(format: "Your rhythm   %.1f to 1", ratio)).font(.headline.monospacedDigit())
                GeometryReader { box in
                    HStack(spacing: 0) {
                        YardageBook.booked.frame(width: box.size.width * CGFloat(up / (up + down)))
                        YardageBook.arrived
                    }
                }.frame(height: 8).clipShape(Capsule()).accessibilityHidden(true)
                Text(String(format: "Back %.2f s  ·  Return %.2f s in this clip", up, down))
                    .font(.footnote.monospacedDigit()).foregroundStyle(YardageBook.quietInk)
            }
            Button("See the top of the swing") {
                coach.showOriginal = false
                coach.select(focus.phase)
            }.buttonStyle(.yardage(.secondary)).accessibilityIdentifier("studio.evidence")
            Divider()
            Text("Try it on the range").font(.headline)
            Text(focus.drill)
            if study.complete {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule().fill(index < coach.practiceCount ? YardageBook.arrived : YardageBook.hairline).frame(height: 6)
                    }
                }.accessibilityHidden(true)
                Button(coach.practiceCount == 3 ? "Reset practice" : "Log rep  \(coach.practiceCount + 1) of 3") {
                    coach.practiceCount = (coach.practiceCount + 1) % 4
                }.buttonStyle(.yardage(.secondary)).accessibilityIdentifier("studio.rep")
                if coach.practiceCount == 3 {
                    Button("Record another swing") { coach.showCamera = true }.buttonStyle(.yardage(.secondary))
                }
            }
        }.sheetCard().accessibilityElement(children: .contain).accessibilityIdentifier("studio.focus")
    }

    private func measurements(_ study: SwingStudy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Camera and tracking").font(.headline)
            SegmentedButtons(label: "Camera view", options: [
                (value: Optional<SwingCameraView>.none, title: "Auto"),
                (value: Optional<SwingCameraView>.some(.downTheLine), title: "Down the line"),
                (value: Optional<SwingCameraView>.some(.faceOn), title: "Face on")
            ], selection: Binding(get: { coach.cameraViewChoice }, set: { coach.setCameraView($0) }))
            Toggle("Left-handed swing", isOn: Binding(get: { coach.leftHanded }, set: { coach.leftHanded = $0 }))
                .frame(minHeight: 44)
            if !study.canCompare {
                Text("Tracking or camera angle limits this view. The app has hidden the swing plane and angle comparisons.")
            }
            Text(study.roll == nil ? "No reliable vertical reference. Using the original image axes." :
                "Background lines set the level. The image and marks rotate together.")
            Divider()
            Text("In this video").font(.headline)
            if let up = study.backswing, let down = study.downswing {
                reading("Address to top", up, "%.2f s")
                reading("Top to return", down, "%.2f s")
            }
            if let v = study.trunkDegrees { reading("Torso tilt at address", v, "%.0f°") }
            if let v = study.elbowDegrees { reading("Lead elbow at top", v, "%.0f°") }
            if let v = study.handRise { reading("Hand rise in torso lengths", v, "%.1f") }
            Text("Angles are projected in the video. Times follow playback speed. Return marks the hands near their low point. Ball contact is unverified.")
                .font(.footnote).foregroundStyle(YardageBook.quietInk).accessibilityIdentifier("swing-estimate-label")
            if let note = coach.historyNote { Text(note).foregroundStyle(YardageBook.now) }
        }.sheetCard()
    }

    private func reading(_ title: String, _ value: Double, _ format: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(format: format, value)).monospacedDigit().bold()
        }
    }

    @ViewBuilder private var comparison: some View {
        if let ref = coach.comparedEntry {
            let phase = coach.session.selectedPhase
            let index = ref.report.keyframes.index(for: phase)
            if ref.capture.frames.indices.contains(index) {
                Text("Earlier swing · \(ref.savedAt.formatted(date: .abbreviated, time: .shortened))").font(.headline)
                SwingOverlayCanvas(frame: ref.capture.frames[index], still: nil, aspectRatio: ref.capture.aspectRatio,
                                   overlay: ref.report.overlay, keyframes: ref.report.keyframes, phase: phase,
                                   visible: [.skeleton, .handPath], hipShiftLabel: nil)
                    .frame(maxHeight: 270)
            }
            if let now = coach.study?.rhythm, let then = coach.referenceStudy?.rhythm {
                Text(String(format: "Back to return ratio   %.1f now  ·  %.1f earlier", now, then))
                    .font(.footnote.monospacedDigit())
            }
            Text(coach.permittedPath == nil
                 ? "These views may differ. Compare the same phase separately. No movement change can be confirmed."
                 : "The earlier hand path is adjusted for framing and camera angle, then aligned at address. Use the overlay as a visual guide.")
                .font(.footnote)
            Button("Clear comparison", action: coach.clearComparison).buttonStyle(.yardage(.secondary))
        } else {
            Text("Choose an earlier swing. Both drawings will follow the same phase.").font(.subheadline)
        }
        SwingHistoryCard(coach: coach)
    }
}

/// An illustration using the built-in example's actual pose sequence. It is never a user's analysis.
private struct StudioSequence: View {
    var body: some View {
        Canvas { context, size in
            let clip = SampleSwingSequence.preview
            guard let report = try? SwingBiomechanicsAnalyzer.analyze(clip) else { return }
            let lane = size.width / 4
            for (index, phase) in SwingKeyframePhase.allCases.enumerated() {
                let frame = clip.frames[report.keyframes.index(for: phase)]
                func point(_ p: SpokaneGolfCore.NormalizedPoint) -> CGPoint {
                    CGPoint(x: lane * (CGFloat(index) + 0.1 + CGFloat(p.x)*0.8), y: CGFloat(p.y)*size.height)
                }
                var bones = Path()
                for (a,b) in SwingJoint.skeletonBones {
                    if let p = frame[a], let q = frame[b] { bones.move(to: point(p)); bones.addLine(to: point(q)) }
                }
                context.stroke(bones, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                if let head = frame.head {
                    let p = point(head)
                    context.fill(Path(ellipseIn: CGRect(x: p.x-5, y: p.y-5, width: 10, height: 10)), with: .color(.white))
                }
                if let hands = frame.hands {
                    let p = point(hands)
                    context.fill(Path(ellipseIn: CGRect(x: p.x-4, y: p.y-4, width: 8, height: 8)), with: .color(.yellow))
                }
            }
        }
    }
}

/// Keep tall frames and attached marks inside their pane after leveling.
struct StudioLevel: ViewModifier {
    let angle: Double
    let aspect: Double
    func body(content: Content) -> some View {
        let radians = abs(angle) * Double.pi / 180
        let size = cos(radians) + max(aspect, 1/aspect) * sin(radians)
        content.rotationEffect(.degrees(angle)).scaleEffect(CGFloat(1 / max(1,size)))
    }
}
