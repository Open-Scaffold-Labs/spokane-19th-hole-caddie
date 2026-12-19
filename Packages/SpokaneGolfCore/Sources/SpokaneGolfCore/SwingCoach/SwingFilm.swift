import Foundation

/// Source seconds are authoritative, including when a clip has no usable body track.
public struct SwingFilm: Sendable {
    public let capture: SwingCapture
    public let times: [Double]
    public let marks: [Double]
    public let subject: FilmCrop?
    public static let labels = ["Address", "Top", "Return", "Finish"]
    public var first: Double { times.first ?? 0 }
    public var last: Double { times.last ?? 0 }

    private init(_ source: SwingCapture, marks: [Double]) {
        capture = source
        times = Array(Set(source.frames.map(\.timestamp).filter { $0.isFinite && $0 >= 0 })).sorted()
        self.marks = marks
        let points = source.frames.flatMap { $0.joints.values }
        if points.count >= 12, let l = points.map(\.x).min(), let r = points.map(\.x).max(),
           let t = points.map(\.y).min(), let b = points.map(\.y).max() {
            subject = FilmCrop(x: (l+r)/2, y: (t+b)/2, width: max(0.1,r-l), height: max(0.1,b-t))
        } else { subject = nil }
    }

    public init(_ capture: SwingCapture, report: SwingAnalysisReport?) {
        let raw = SwingKeyframePhase.allCases.compactMap { phase -> Double? in
            guard let index = report?.keyframes.index(for: phase), capture.frames.indices.contains(index)
            else { return nil }
            return capture.frames[index].timestamp
        }
        let usable = raw.count == 4 && raw.allSatisfy { $0.isFinite && $0 >= 0 } &&
            zip(raw, raw.dropFirst()).allSatisfy { $0 < $1 }
        self.init(capture, marks: usable ? raw : [])
    }

    /// The original illustration is a separate timeline and never enters saved history.
    public static func illustration(_ csv: String) -> Self {
        let frames = csv.split(separator: "\n").compactMap { row -> SwingPoseFrame? in
            let values = row.split(separator: ",").compactMap { Double($0) }
            guard values.count == 27, values.allSatisfy(\.isFinite) else { return nil }
            var joints: [SwingJoint: NormalizedPoint] = [:]
            for (i,joint) in SwingJoint.allCases.enumerated() {
                joints[joint] = NormalizedPoint(x: values[1+i*2], y: values[2+i*2])
            }
            return SwingPoseFrame(timestamp: values[0], joints: joints)
        }
        return Self(SwingCapture(frames: frames, aspectRatio: 9.0/16, isSampleData: true),
                    marks: [0.2,67.0/60,1.4,2.25])
    }

    public func window(_ duration: Double, whole: Bool) -> ClosedRange<Double> {
        let end = max(0.05, duration.isFinite && duration > 0 ? duration : last)
        if whole || marks.count != 4 || marks[3] > end { return 0...end }
        return max(0, marks[0]-0.24)...min(end, marks[3]+0.38)
    }

    public func step(_ at: Double, forward: Bool, in range: ClosedRange<Double>) -> Double {
        let sample = forward ? times.first(where: { $0 > at + 0.003 }) : times.last(where: { $0 < at - 0.003 })
        let fallback = at + (forward ? 1.0 : -1.0)/30
        let target = sample.flatMap { abs(at-$0) <= 0.24 ? $0 : nil } ?? fallback
        return min(range.upperBound,max(range.lowerBound,target))
    }

    public func phase(_ at: Double) -> Int { marks.lastIndex { $0 <= at + 0.003 } ?? 0 }

    public func pose(_ at: Double) -> SwingPoseFrame? {
        guard !times.isEmpty, at >= first - 0.002, at <= last + 0.002 else { return nil }
        if let b = times.firstIndex(where: { $0 > at }), b > 0, at != times[b-1],
           times[b] - times[b-1] > 0.24 { return nil }
        return SwingOverlayMath.poseFrame(in: capture, at: min(last,max(first,at)))
    }

    public func referenceTime(_ at: Double, other: Self) -> Double? {
        guard marks.count == 4, other.marks.count == 4 else { return nil }
        let i = min(phase(at), 2)
        let f = min(1,max(0,(at-marks[i])/(marks[i+1]-marks[i])))
        return other.marks[i]+(other.marks[i+1]-other.marks[i])*f
    }
}

public struct FilmCrop: Sendable {
    public let x, y, width, height: Double
}
