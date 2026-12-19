import AVFoundation
import PhotosUI
import SpokaneGolfCore
import SwiftUI
import UniformTypeIdentifiers

/// The whole unlocked Swing destination, above the tab bar and responsive navigation.
struct SwingFilmView: View {
    let coach: SwingCoachModel
    let mode: LayoutMode
    let exit: () -> Void
    @Environment(AppSessionModel.self) private var model
    @State private var selection: PhotosPickerItem?
    @State private var files = false
    private var source: String {
        if !coach.reviewing { return "illustration" }
        return coach.currentEntry?.id.uuidString ?? coach.workingURL?.lastPathComponent ?? "manual"
    }
    var body: some View {
        ZStack {
            Color.filmBlack.ignoresSafeArea()
            if coach.isAnalyzing {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large).tint(.filmGreen)
                    Text(coach.stage).font(.title3.bold())
                    Text("Processing on this phone").foregroundStyle(Color.filmGrey)
                    Button("Cancel",action: coach.cancelImport).frame(minHeight: 44)
                }
                .frame(maxWidth: loadingWidth)
                .frame(maxWidth: .infinity,alignment: loadingWidth == nil ? .center : .leading)
            } else {
                FilmReview(coach: coach, mode: mode, selection: $selection, files: $files, exit: exit)
                    .id(source)
            }
        }
        .foregroundStyle(.white)
        .tint(.filmGreen)
        .task {
            #if DEBUG
            if !coach.reviewing { coach.applyScreenshotLaunchArguments() }
            #endif
            await coach.refreshHistory()
        }
        .fileImporter(isPresented: $files,allowedContentTypes: [.movie]) { result in
            guard !model.swingCoachLocked else { return }
            switch result {
            case .success(let url): coach.importFile(url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { coach.failed("Couldn’t open that file. Choose a local video.") }
            }
        }
        .onChange(of: selection) { _, item in
            guard let item, !model.swingCoachLocked else { return }
            selection = nil
            coach.startImport(item)
        }
    }
    private var loadingWidth: CGFloat? {
        if case let .twoPane(leading,_,_) = mode { return CGFloat(leading.width) }
        return nil
    }
}

private struct FilmReview: View {
    let coach: SwingCoachModel
    let mode: LayoutMode
    @Binding var selection: PhotosPickerItem?
    @Binding var files: Bool
    let exit: () -> Void
    @State private var p: SwingProjector
    @State private var deleting: UUID?
    @Environment(\.scenePhase) private var scene

    init(coach: SwingCoachModel, mode: LayoutMode, selection: Binding<PhotosPickerItem?>, files: Binding<Bool>,
         exit: @escaping () -> Void) {
        self.coach = coach
        self.mode = mode
        _selection = selection
        _files = files
        self.exit = exit
        _p = State(initialValue: SwingProjector(coach))
    }

    var body: some View {
        GeometryReader { g in
            if case let .twoPane(left,_,right) = mode, g.size.height >= 540 {
                HStack(spacing: 0) {
                    stage.frame(width: CGFloat(left.width))
                    Color.clear.frame(width: CGFloat(right.minX - left.maxX)).allowsHitTesting(false)
                    VStack(spacing: 0) {
                        header
                        notice
                        if p.controls { panel(p.page ?? .notes) }
                        else {
                            Button("Show tools") { p.controls = true }
                                .frame(maxWidth: .infinity,maxHeight: .infinity)
                        }
                        transport
                    }
                    .frame(width: CGFloat(right.width))
                    .screenRoot("film.deck")
                }
            } else {
                let wide = g.size.width > g.size.height
                ZStack {
                    stage
                    if p.controls {
                        VStack(spacing: 0) {
                            header.padding(.bottom,14)
                                .background(LinearGradient(colors: [.black.opacity(0.74),.clear],startPoint: .top,endPoint: .bottom))
                            Spacer(minLength: 0)
                            VStack(spacing: 4) {
                                notice
                                if wide { landscapeTransport.padding(.horizontal,14) }
                                else { transport }
                            }
                            .padding(.top,wide ? 0 : 20)
                            .background(LinearGradient(colors: [.clear,.black.opacity(0.94)],startPoint: .top,endPoint: .bottom))
                        }
                        if let page = p.page {
                            Color.black.opacity(0.26).onTapGesture { p.show(nil) }
                            panel(page)
                                .frame(width: wide ? min(g.size.width*0.48,370) : g.size.width,
                                       height: wide ? g.size.height : g.size.height*0.54)
                                .background(Color.filmBlack,in: RoundedRectangle(cornerRadius: 18))
                                .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: wide ? .trailing : .bottom)
                        }
                    }
                }
            }
        }
        .task { await p.open(coach); await p.follow() }
        .onChange(of: scene) { _, state in if state != .active { p.stop() } }
        .onChange(of: coach.showCamera) { _, active in if active { p.stop() } }
        .onDisappear { p.close(); coach.closePlayback() }
    }

    private var stage: some View {
        FilmStage(p: p,roll: p.example ? 0 : (coach.study?.roll ?? 0),
                  prior: p.example ? nil : coach.permittedPath)
            .overlay(alignment: .topLeading) {
                if p.drawing {
                    Text("Drag to draw · Tap to exit").font(.footnote.bold())
                        .padding(8).background(Color.filmBlack,in: Capsule()).padding()
                        .allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private var notice: some View {
        if let message = p.error ?? coach.errorMessage {
            Text(message).font(.footnote).foregroundStyle(.white)
                .padding(.horizontal,12).padding(.vertical,6).background(.black.opacity(0.72),in: Capsule())
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            symbol("xmark",label: "Close swing",id: "film.exit") {
                p.stop()
                coach.filmPosition = p.at
                exit()
            }
            VStack(alignment: .leading,spacing: 0) {
                Text("Swing").font(.title3.bold())
                Text(p.example ? "EXAMPLE" : p.player == nil ? "POSE REPLAY" : "REPLAY")
                    .font(.system(size: 10,weight: .bold)).tracking(1.1).foregroundStyle(Color.filmGreen)
            }.lineLimit(1).minimumScaleFactor(0.74)
            Spacer(minLength: 0)
            symbol(p.scale > 1 ? "arrow.down.right.and.arrow.up.left" : "viewfinder",
                   label: p.scale > 1 ? "Fit full frame" : "Frame golfer",id: "film.frame") { p.closeUp() }
            Button {
                p.stop()
                coach.showCamera = true
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(Color(red: 1,green: 0.47,blue: 0.36)).frame(width: 9,height: 9)
                    Text("Record").font(.subheadline.bold())
                }.frame(minHeight: 44)
            }.buttonStyle(.plain).accessibilityIdentifier("studio.record")
            PhotosPicker(selection: $selection,matching: .videos,photoLibrary: .shared()) {
                Text("Import").font(.subheadline.bold()).foregroundStyle(Color.filmBlack)
                    .padding(.horizontal,15).frame(minHeight: 44).background(Color.filmGreen,in: Capsule())
            }.buttonStyle(.plain).padding(.leading,4).accessibilityIdentifier("studio.import")
                .simultaneousGesture(TapGesture().onEnded { p.stop() })
        }.padding(.horizontal,12).padding(.vertical,6)
    }

    private var transport: some View {
        VStack(spacing: 0) {
            if p.film.marks.count == 4 {
                HStack(spacing: 0) {
                    ForEach(0..<4,id: \.self) { index in
                        let active = p.film.phase(p.at) == index
                        Button {
                            p.seek(p.film.marks[index])
                            coach.select(SwingKeyframePhase.allCases[index])
                        } label: {
                            Text(SwingFilm.labels[index]).font(.footnote.bold())
                                .foregroundStyle(active ? Color.filmGreen : .white)
                                .frame(minWidth: 44,maxWidth: .infinity,minHeight: 44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("film.phase.\(index)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            } else { Text("Manual review · Choose a range in Tools").font(.footnote) }
            ruler
            shuttle(wide: false)
        }.padding(.horizontal,12).screenRoot("film.transport")
    }

    private var ruler: some View {
        let window = p.bounds
        let span = window.upperBound-window.lowerBound
        let marks = p.film.marks
        let playhead = p.at
        return HStack(spacing: 8) {
            Text(String(format: "%.2fs",p.at)).font(.system(.caption,design: .monospaced)).lineLimit(1)
            GeometryReader { g in
                Canvas { ctx,size in
                    func x(_ t: Double) -> CGFloat {
                        size.width*CGFloat(min(1,max(0,(t-window.lowerBound)/span)))
                    }
                    func tick(_ at: CGFloat,_ h: CGFloat,_ width: CGFloat,_ c: Color) {
                        let bounds = CGRect(x: at-width/2,y: size.height/2-h,width: width,height: 2*h)
                        ctx.fill(Path(roundedRect: bounds,cornerRadius: 1),with: .color(c))
                    }
                    for i in 0...58 {
                        let a = size.width*CGFloat(i)/58
                        tick(a,i%5 == 0 ? 8 : 4,1.35,a <= x(playhead) ? .filmGreen : .white.opacity(0.45))
                    }
                    for t in marks {
                        ctx.fill(Path(ellipseIn: CGRect(x: x(t)-2,y: size.height/2+10,width: 4,height: 4)),with: .color(.white))
                    }
                    tick(x(playhead),15,3,.white)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    p.seek(window.lowerBound+span*Double(value.location.x/max(1,g.size.width)))
                })
                .accessibilityElement()
                .accessibilityLabel("Scrub swing")
                .accessibilityValue(String(format: "%.2f seconds",p.at))
                .accessibilityAdjustableAction { direction in
                    p.seek(p.film.step(p.at,forward: direction == .increment,in: window))
                }
                .accessibilityIdentifier("film.ruler")
            }.frame(height: 44)
            control(String(format:"%g×",Double(p.rate)),id:"film.speed") { p.cycleRate() }
        }
    }

    @ViewBuilder private var landscapeTransport: some View {
        if case let .twoPane(left,_,right) = mode {
            HStack(spacing: 0) {
                HStack(spacing: 0) { playbackControls; Spacer(minLength: 0) }
                    .frame(width: CGFloat(left.width)-14)
                Color.clear.frame(width: CGFloat(right.minX-left.maxX))
                HStack(spacing: 6) {
                    ruler
                    auxiliaryControls
                }.frame(width: CGFloat(right.width)-14)
            }.padding(.bottom,7)
        } else { shuttle(wide: true) }
    }

    @ViewBuilder private var playbackControls: some View {
            control("Tools",id:"film.tools") { p.show(.tools) }
            Spacer(minLength: 0)
            symbol("backward.frame",label: "Previous pose",id:"film.previous") {
                p.seek(p.film.step(p.at,forward:false,in:p.bounds))
            }
            Button { p.toggle() } label: {
                Image(systemName:p.playing ? "pause.fill" : "play.fill").font(.title3.bold())
                    .frame(width: 52,height: 52).foregroundStyle(Color.filmBlack)
                    .background(Color.filmGreen,in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel(p.playing ? "Pause swing" : "Play swing")
            .accessibilityIdentifier("film.play")
            symbol("forward.frame",label: "Next pose",id:"film.next") {
                p.seek(p.film.step(p.at,forward:true,in:p.bounds))
            }
    }

    @ViewBuilder private var auxiliaryControls: some View {
            control("Coach",id:"film.coach") { p.show(.notes) }
            Spacer(minLength: 0)
            control("Saved",id:"film.saved") { p.show(.library) }
    }

    private func shuttle(wide: Bool) -> some View {
        HStack(spacing: 0) {
            playbackControls
            if wide { ruler.padding(.horizontal,12) }
            Spacer(minLength: 0)
            auxiliaryControls
        }.padding(.bottom,7)
    }

    private func symbol(_ name: String,label: String,id: String,action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName:name).font(.system(size:18,weight:.semibold))
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func control(_ label: String,id: String = "",on: Bool = false,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Text(label).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.78)
                .foregroundStyle(on ? Color.filmGreen : .white)
                .frame(minWidth:44,minHeight:44).padding(.horizontal,2).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func panel(_ screen: FilmPage) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(screen.rawValue).font(.title3.bold())
                Spacer()
                if p.page != nil { control("Done",id:"film.done",on:true) { p.show(nil) } }
            }.frame(minHeight:44)
            ScrollView {
                VStack(alignment: .leading,spacing: 12) {
                    switch screen {
                    case .tools: tools
                    case .notes: notes
                    case .library: library
                    case .trim: trim
                    }
                }.frame(maxWidth: .infinity,alignment:.leading).padding(.bottom,20)
            }.id(screen)
        }
        .padding(.horizontal,18).padding(.top,10)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .screenRoot("film.panel")
    }

    private func row<Content:View>(@ViewBuilder _ items: () -> Content) -> some View {
        ScrollView(.horizontal,showsIndicators:false) { HStack(spacing:14) { items() } }
    }

    @ViewBuilder private var tools: some View {
        Text("Tap the frame icon or double-tap the film for a close-up. Pinch to zoom and drag to pan. At full view, swipe to scrub. Tap once to hide controls.")
            .font(.subheadline).foregroundStyle(Color.filmGrey)
        row {
            control(p.scale>1 ? "Fit frame" : "Zoom in",id:"film.zoom",on:true) { p.closeUp(); p.show(nil) }
            control(p.loop ? "Loop on" : "Loop off",on:p.loop) { p.loop.toggle() }
            if !p.film.marks.isEmpty {
                control(p.whole ? "Entire clip" : "One swing",on:p.whole) { p.whole.toggle(); p.seek(p.at) }
            }
        }
        if !p.film.times.isEmpty {
            row {
                ForEach(FilmInk.allCases,id:\.self) { type in
                    control(type.rawValue,id:"film.ink.\(type.rawValue)",on:p.ink == type) {
                        p.ink = type
                        p.show(nil)
                    }
                }
            }
        }
        row {
            control("Draw line",id:"film.line") { p.show(nil); p.drawing = true; p.controls = false }
            if p.guide != nil { control("Clear line") { p.guide = nil } }
            if !p.example, coach.study?.roll != nil {
                control(p.leveled ? "Leveled" : "Original",on:p.leveled) { p.leveled.toggle() }
            }
        }
        if coach.workingURL != nil {
            control("Find another swing",id:"film.trim",on:true) { p.show(.trim) }
        }
        control("Browse files",id:"studio.files") { files = true }
        if !p.example {
            if coach.videoIdentifier != nil && p.player == nil {
                control("Load original from Photos") {
                    p.show(nil)
                    Task { await p.open(coach,requestAccess:true) }
                }
            }
            control("Close clip and show example") { coach.showSample() }
        }
        Text("Video stays on this phone. Temporary recordings are removed when you switch clips.")
            .font(.footnote).foregroundStyle(Color.filmGrey)
    }

    @ViewBuilder private var trim: some View {
        let end = p.trimEnd ?? p.duration
        Text("Drag the ruler to mark the start and end of a single swing.").font(.subheadline)
        ruler
        row {
            control(String(format:"Start %.2fs",p.trimStart)) { p.trimStart = p.at }
            control(String(format:"End %.2fs",end)) { p.trimEnd = p.at }
        }
        if end-p.trimStart >= 0.4 {
            control("Analyze selection",id:"film.analyze",on:true) {
                p.stop()
                coach.analyzeSelection(from:p.trimStart,to:end)
            }
        } else { Text("Choose at least 0.4 seconds.").foregroundStyle(Color.filmGreen) }
        control("Reset range") { p.trimStart=0; p.trimEnd=nil }
    }

    @ViewBuilder private var notes: some View {
        if p.example {
            Text("FACE ON    /    ILLUSTRATION").font(.caption.bold()).foregroundStyle(Color.filmGreen)
            Text("Watch the change of direction").font(.title2.bold())
            Text("Start at the top and step forward to see the hands return. Import or record your swing for personal feedback.")
                .foregroundStyle(Color.filmGrey)
            control("Trace the hands",on:true) { p.ink = .trace; p.seek(p.film.marks[1]); p.show(nil) }
        } else if let study = coach.study {
            Text(study.viewLabel.uppercased()).font(.caption.bold()).foregroundStyle(Color.filmGreen)
            Text(study.focus.title).font(.title2.bold())
            Text(study.focus.evidence).foregroundStyle(Color.filmGrey)
            if let ratio = study.rhythm, let back = study.backswing, let down = study.downswing {
                Text(String(format:"%.1f to 1  ·  back / return",ratio))
                    .font(.headline).foregroundStyle(Color.filmGreen)
                Text(String(format:"Back %.2fs     Return %.2fs",back,down)).monospacedDigit()
            }
            if let tilt = study.trunkDegrees { Text(String(format:"Torso at address   %.0f° in this view",tilt)) }
            if let elbow = study.elbowDegrees { Text(String(format:"Lead elbow at top   %.0f° in this view",elbow)) }
            if !study.canCompare {
                Text("Movement or perspective limits the measurements. Compare timing first.")
                    .font(.subheadline).foregroundStyle(Color.filmGrey)
            }
            if p.film.marks.count == 4 {
                control("Inspect the top",id:"film.evidence",on:true) {
                    p.seek(p.film.marks[1]); p.ink = .body; p.show(nil)
                }
            }
            Text(study.focus.drill)
            if study.complete {
                row {
                    control(coach.practiceCount == 3 ? "Reset reps" : "Log rep \(coach.practiceCount+1) / 3",id:"film.rep") {
                        coach.practiceCount = (coach.practiceCount+1)%4
                    }
                    control("Record again") { coach.showCamera = true }
                }
            }
            Text("Return follows the hands near their low point. Ball contact is unverified. Times follow the source video.")
                .foregroundStyle(Color.filmGrey).font(.footnote)
            row {
                control("Auto",on:coach.cameraViewChoice == nil) { coach.setCameraView(nil) }
                control("Down line",on:coach.cameraViewChoice == .downTheLine) { coach.setCameraView(.downTheLine) }
                control("Face on",on:coach.cameraViewChoice == .faceOn) { coach.setCameraView(.faceOn) }
            }
            control(coach.leftHanded ? "Left-handed" : "Right-handed") { coach.leftHanded.toggle() }
            if let angle = study.roll { Text(String(format:"Estimated camera tilt   %.1f°",angle)).font(.footnote) }
            if let note = coach.historyNote { Text(note).font(.footnote).foregroundStyle(Color.filmBlue) }
        } else {
            Text("Tracking was incomplete. Review the full video, draw a line or isolate a shorter section.")
            if coach.workingURL != nil { control("Select a swing",on:true) { p.show(.trim) } }
        }
        Text("On this phone only").font(.footnote).foregroundStyle(Color.filmGrey)
    }

    @ViewBuilder private var library: some View {
        control("Browse files",id:"studio.files",on:true) { files = true }
        if coach.history.isEmpty {
            Text("Record or import a swing to start your library.").foregroundStyle(Color.filmGrey)
        }
        if coach.comparedEntry != nil {
            Text(coach.permittedPath == nil ? "These views differ. The earlier hand path is hidden." :
                 "Earlier path in blue, current path in lime. Both start at address.")
                .font(.subheadline).foregroundStyle(Color.filmBlue)
            if let earlier = coach.referenceStudy?.rhythm { Text(String(format:"Earlier rhythm   %.1f to 1",earlier)) }
            control("Clear comparison") { coach.clearComparison() }
        }
        ForEach(coach.history) { item in
            let active = coach.currentEntry?.id == item.id
            Divider().overlay(Color.white.opacity(0.2))
            control(item.savedAt.formatted(date:.abbreviated,time:.shortened),on:active) {
                if !active { coach.openEntry(item.id) }
                p.show(nil)
            }
            row {
                if !active && !p.example && !coach.reviewOnly {
                    control("Compare") {
                        coach.compareEntry(item.id)
                        if coach.permittedPath != nil { p.show(nil) }
                    }
                }
                ShareLink(item: SwingExportDocument(id:item.id,store:coach.historyStoreForExport,fallback:nil),
                          preview:SharePreview("Swing data")) {
                    Label("Data",systemImage:"square.and.arrow.up").font(.subheadline).frame(minHeight:44)
                }
                if deleting == item.id {
                    control("Confirm delete") { coach.deleteEntry(item.id); deleting = nil }
                    control("Cancel") { deleting = nil }
                } else { control("Delete") { deleting = item.id } }
            }
        }
        Text("History saves motion data. Temporary recordings are removed when you switch clips. Original files are untouched.")
            .font(.footnote).foregroundStyle(Color.filmGrey)
    }
}
