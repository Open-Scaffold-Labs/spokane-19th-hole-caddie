@preconcurrency import AVFoundation
import Foundation
import Observation
import SpokaneGolfCore
import SwiftUI

enum FilmPage: String { case notes = "Swing notes", library = "Saved swings", tools = "Video tools", trim = "Select a swing" }
enum FilmInk: String, CaseIterable { case clean = "Clean", trace = "Path", body = "Body", setup = "Address" }
struct FilmGuide { let from: CGPoint; let to: CGPoint }

extension Color {
    static let filmGreen = Color(red: 0.863, green: 0.973, blue: 0.459)
    static let filmBlue = Color(red: 0.51, green: 0.86, blue: 0.96)
    static let filmBlack = Color(red: 0.063, green: 0.094, blue: 0.086)
    static let filmGrey = Color(red: 0.72, green: 0.78, blue: 0.76)
}

@MainActor @Observable
final class SwingProjector {
    private static let demo: SwingFilm = {
        let text = Bundle.main.url(forResource: "swing_motion", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return .illustration(text)
    }()

    let film: SwingFilm
    let example: Bool
    var player: AVPlayer?
    var error: String?
    var aspect: Double
    var duration: Double
    var playing = false
    var at: Double
    var rate: Float = 0.5
    var loop = true
    var whole = false
    var page: FilmPage?
    var controls = true
    var ink: FilmInk = .clean
    var leveled = true
    var guide: FilmGuide?
    var drawing = false
    var trimStart = 0.0
    var trimEnd: Double?
    @ObservationIgnored var framing: FilmFraming?
    var scale: CGFloat = 1
    var pan: CGSize = .zero
    private var started: Bool
    private var awaitingSeek = false
    private var command = 0
    private var generation = 0
    var bounds: ClosedRange<Double> { film.window(duration, whole: whole) }
    var canPlay: Bool { player != nil || !film.times.isEmpty }

    init(_ coach: SwingCoachModel) {
        let sample = !coach.reviewing
        let track: SwingFilm
        if sample { track = Self.demo }
        else if coach.reviewOnly {
            track = SwingFilm(SwingCapture(frames: [], aspectRatio: 1, isSampleData: false), report: nil)
        } else { track = SwingFilm(coach.capture, report: coach.report) }
        example = sample
        film = track
        duration = sample ? 2.6 : track.last
        aspect = track.capture.aspectRatio
        at = coach.filmPosition ?? (sample ? 67.0/60 : track.marks.first ?? track.first)
        started = coach.filmPosition != nil
    }

    func open(_ coach: SwingCoachModel, requestAccess: Bool = false) async {
        generation += 1
        let token = generation
        stop()
        error = nil
        var movie: AVPlayer?
        if example {
            if let url = Bundle.main.url(forResource: "swing_preview", withExtension: "mp4") {
                movie = AVPlayer(url: url)
            }
        } else if let url = coach.workingURL {
            movie = AVPlayer(url: url)
        } else if coach.videoIdentifier != nil && (coach.videoAvailable == true || requestAccess) {
            await coach.playVideo()
            movie = coach.playback?.player
        }
        guard !Task.isCancelled, token == generation else { return }
        guard let movie, let item = movie.currentItem else {
            error = coach.videoMessage ?? "Motion replay · Original video unavailable"
            return
        }
        movie.isMuted = true
        let length = try? await item.asset.load(.duration)
        guard !Task.isCancelled, token == generation else { return }
        guard let length, length.seconds.isFinite, length.seconds > 0 else {
            error = "Couldn’t load the video. Open a local copy."
            return
        }
        duration = length.seconds
        player = movie
        let preserve = started
        seek(at)
        started = preserve
    }

    // The same clock drives replay, the ruler and the ink. Never advance a paused player by wall time.
    func follow() async {
        var last = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(playing ? 16 : 160)) }
            catch { return }
            let now = ProcessInfo.processInfo.systemUptime
            defer { last = now }
            if let item = player?.currentItem {
                if item.status == .failed {
                    stop()
                    player = nil
                    error = "Video unavailable. Open a local copy."
                    continue
                }
                if film.times.isEmpty, item.presentationSize.height > 0, item.presentationSize.width > 0 {
                    let ratio = Double(item.presentationSize.width/item.presentationSize.height)
                    if abs(ratio-aspect) > 0.0001 { aspect = ratio }
                }
            }
            guard playing, !awaitingSeek else { continue }
            let time = player?.currentTime().seconds ?? at + min(0.05,now-last)*Double(rate)
            guard time.isFinite else { continue }
            if time >= bounds.upperBound - 0.006 {
                if loop { seek(bounds.lowerBound, pause: false) }
                else { seek(bounds.upperBound) }
            } else { at = max(0,time) }
        }
    }

    func stop() { player?.pause(); playing = false }
    func close() {
        generation += 1
        command += 1
        stop()
        awaitingSeek = false
        player = nil
    }

    func show(_ target: FilmPage?) {
        stop()
        page = target
        controls = true
        if target == .trim { whole = true }
    }

    func seek(_ time: Double, pause: Bool = true) {
        if pause { stop() }
        started = true
        at = min(bounds.upperBound,max(bounds.lowerBound,time))
        guard let player else { return }
        command += 1
        let token = command
        awaitingSeek = true
        let target = CMTime(seconds: at, preferredTimescale: 60_000)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.command == token else { return }
                self.awaitingSeek = false
                if self.playing { self.player?.playImmediately(atRate: self.rate) }
            }
        }
    }

    func toggle() {
        if playing { stop(); return }
        guard canPlay else { return }
        if !started || at >= bounds.upperBound-0.03 || at < bounds.lowerBound { seek(bounds.lowerBound) }
        started = true
        playing = true
        if !awaitingSeek { player?.playImmediately(atRate: rate) }
    }
    func cycleRate() {
        rate = rate == 1 ? 0.25 : rate == 0.25 ? 0.5 : 1
        if playing { player?.playImmediately(atRate: rate) }
    }

    func transform(_ zoom: CGFloat, _ shift: CGSize) {
        scale = min(5,max(1,zoom))
        let limit = (scale-1)/2
        pan = CGSize(width: min(limit,max(-limit,shift.width)),height: min(limit,max(-limit,shift.height)))
    }

    func closeUp() {
        if scale > 1.01 { transform(1,.zero); return }
        guard let framing else { transform(2,.zero); return }
        transform(CGFloat(framing.zoom),CGSize(width: framing.shiftX, height: framing.shiftY))
    }

    func reveal() {
        if drawing { drawing = false; controls = true }
        else if page != nil { show(nil) }
        else { controls.toggle() }
    }
}

private final class FilmSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var movie: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct FilmLayer: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> FilmSurface {
        let view = FilmSurface()
        view.movie.videoGravity = .resizeAspect
        view.movie.player = player
        return view
    }
    func updateUIView(_ view: FilmSurface, context: Context) {
        if view.movie.player !== player { view.movie.player = player }
    }
    static func dismantleUIView(_ view: FilmSurface, coordinator: ()) { view.movie.player = nil }
}

struct FilmStage: View {
    let p: SwingProjector
    let roll: Double
    let prior: SwingComparisonPath?
    @State private var initial: Double?
    @State private var shift: CGSize?
    @State private var initialScale: CGFloat?
    private var angle: Double { p.leveled ? -roll : 0 }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let ar = min(10, max(0.1,p.aspect))
            let width = min(size.width,size.height*CGFloat(ar))
            let framing = FilmFraming(viewport: Double(size.width / max(1,size.height)),movie: ar,
                                      rotation: angle,subject: p.film.subject)
            let fit = framing.fit
            ZStack {
                Color.black
                ZStack {
                    if let player = p.player {
                        FilmLayer(player: player)
                    } else if p.example, let image = UIImage(named: "swing_still.jpg") {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    ink
                }
                .frame(width: width,height: width/CGFloat(ar))
                .clipped()
                .rotationEffect(.degrees(angle))
                .scaleEffect(p.scale*CGFloat(fit))
                .offset(x: p.pan.width*size.width, y: p.pan.height*size.height)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(p.example ? "Illustrated swing" : "Swing video")
                .accessibilityIdentifier("film.picture")
            }
            .frame(width: size.width,height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onChange(of: framing, initial: true) { _, value in p.framing = value }
            .onTapGesture(count: 2) { p.closeUp() }
            .onTapGesture { p.reveal() }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    if initialScale == nil { initialScale = p.scale }
                    p.transform((initialScale ?? 1)*value.magnification,p.pan)
                }.onEnded { _ in initialScale = nil })
            .simultaneousGesture(drag(size, picture: CGSize(width: width,height: width/CGFloat(ar)), fit: CGFloat(fit)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("film.stage")
            .accessibilityAction(named: "Show or hide controls") { p.reveal() }
        }
    }

    private func drag(_ screen: CGSize, picture: CGSize, fit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5).onChanged { value in
            let dx = value.translation.width / max(1,screen.width)
            let dy = value.translation.height / max(1,screen.height)
            if p.drawing {
                func local(_ pnt: CGPoint) -> CGPoint {
                    let x = (pnt.x - screen.width*(0.5+p.pan.width))/(p.scale*fit)
                    let y = (pnt.y - screen.height*(0.5+p.pan.height))/(p.scale*fit)
                    let a = CGFloat(angle) * .pi/180
                    let u = (x*cos(a) + y*sin(a))/max(1,picture.width)
                    let v = (y*cos(a) - x*sin(a))/max(1,picture.height)
                    return CGPoint(x: min(1,max(0,0.5+u)),y: min(1,max(0,0.5+v)))
                }
                p.guide = FilmGuide(from: local(value.startLocation),to: local(value.location))
            } else if p.scale > 1.001 {
                let origin = shift ?? p.pan
                shift = origin
                p.transform(p.scale, CGSize(width: origin.width+dx,height: origin.height+dy))
            } else if abs(dx) >= abs(dy) && initialScale == nil {
                let t = initial ?? p.at
                initial = t
                p.seek(t+Double(dx)*(p.bounds.upperBound-p.bounds.lowerBound))
            }
        }.onEnded { _ in
            initial = nil
            shift = nil
            if p.drawing { p.drawing = false; p.controls = true }
        }
    }

    private var ink: some View {
        let time = p.at, film = p.film, mode = p.ink, guide = p.guide
        let motionOnly = p.player == nil && !p.example
        let thickness = CGFloat(2.6)/sqrt(p.scale)
        let comparison = prior
        return Canvas { ctx, size in
            func point(_ q: SpokaneGolfCore.NormalizedPoint) -> CGPoint {
                CGPoint(x: CGFloat(q.x)*size.width,y: CGFloat(q.y)*size.height)
            }
            func dot(_ center: CGPoint, _ color: Color, _ r: CGFloat) {
                ctx.fill(Path(ellipseIn: CGRect(x: center.x-r,y: center.y-r,width: r*2,height: r*2)),with: .color(color))
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ color: Color) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                ctx.stroke(path,with: .color(.black.opacity(0.54)),style: StrokeStyle(lineWidth: thickness*1.8,lineCap: .round))
                ctx.stroke(path,with: .color(color),style: StrokeStyle(lineWidth: thickness,lineCap: .round))
            }
            func body(_ frame: SwingPoseFrame?, _ color: Color) {
                guard let frame else { return }
                for (a,b) in SwingJoint.skeletonBones {
                    if let x = frame[a], let y = frame[b] { line(point(x),point(y),color) }
                }
                for q in frame.joints.values { dot(point(q),color,thickness*1.55) }
                if let head = frame.head {
                    let center = point(head)
                    let r = 4*thickness
                    ctx.stroke(Path(ellipseIn: CGRect(x: center.x-r,y: center.y-r,width: r*2,height: r*2)),with: .color(color),lineWidth: thickness)
                }
            }
            if motionOnly || mode == .body { body(film.pose(time),.filmGreen) }
            if mode == .setup, let t = film.marks.first { body(film.pose(t),.filmBlue) }
            if mode == .trace || comparison != nil {
                if let comparison {
                    for path in [comparison.backswing,comparison.downswing] {
                        for (a,b) in zip(path,path.dropFirst()) { line(point(a),point(b),.filmBlue) }
                    }
                }
                let frames = film.capture.frames
                for (a,b) in zip(frames,frames.dropFirst()) {
                    guard a.timestamp >= (film.marks.first ?? 0), b.timestamp <= (film.marks.last ?? film.last),
                          b.timestamp-a.timestamp <= 0.24, let x = a.hands, let y = b.hands else { continue }
                    line(point(x),point(y),Color.filmGreen.opacity(b.timestamp <= time ? 0.96 : 0.32))
                }
                if let hands = film.pose(time)?.hands { dot(point(hands),.white,thickness*2.7) }
            }
            if let guide {
                let a = CGPoint(x: guide.from.x*size.width, y: guide.from.y*size.height)
                let b = CGPoint(x: guide.to.x*size.width, y: guide.to.y*size.height)
                line(a,b,.white); dot(a,.filmGreen,thickness*2); dot(b,.filmGreen,thickness*2)
            }
        }.allowsHitTesting(false)
    }
}
