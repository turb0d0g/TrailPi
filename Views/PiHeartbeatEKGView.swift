//
//  PiHeartbeatEKGView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/25/26.
//


//
//  PiHeartbeatEKGView.swift
//  PiMetricsLMGaugeDemo
//
//  Created by Jesse Herring on 7/25/26.
//


//
//  PiHeartbeatEKGView.swift
//  PiMetricsLMGaugeDemo
//
//  Animated Raspberry Pi heartbeat visualization.
//
//  Pattern:
//      thump → THUMP → pause → thump → THUMP → pause
//
//  This represents endpoint/service health. It is not medical data.
//
//  iOS 16+
//
/*
import OSLog
import SwiftUI

struct PiHeartbeatEKGView: View {

    // MARK: - Status

    enum Status: Equatable {
        case live
        case stale
        case disconnected

        var title: String {
            switch self {
            case .live:
                return "Pi Heartbeat"

            case .stale:
                return "Heartbeat Delayed"

            case .disconnected:
                return "No Heartbeat"
            }
        }

        var subtitle: String {
            switch self {
            case .live:
                return "Monitoring endpoint responding"

            case .stale:
                return "Last response is stale"

            case .disconnected:
                return "Waiting for the Pi"
            }
        }

        var systemImage: String {
            switch self {
            case .live:
                return "heart.fill"

            case .stale:
                return "heart.slash"

            case .disconnected:
                return "wifi.slash"
            }
        }

        var lineColor: Color {
            switch self {
            case .live:
                return .green

            case .stale:
                return .orange

            case .disconnected:
                return .secondary
            }
        }

        var cycleDuration: TimeInterval {
            switch self {
            case .live:
                return 1.25

            case .stale:
                return 2.6

            case .disconnected:
                return 1.25
            }
        }

        var shouldAnimate: Bool {
            self != .disconnected
        }
    }

    // MARK: - Input

    let status: Status
    let lastUpdated: Date?

    // MARK: - Environment

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    // MARK: - Logging

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier
            ?? "PiMetricsLMGaugeDemo",
        category: "PiHeartbeatEKGView"
    )

    // MARK: - Configuration

    private let waveformHeight: CGFloat = 92
    private let lineWidth: CGFloat = 3

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            heartbeatSurface

            footer
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(
                cornerRadius: 18,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: 18,
                style: .continuous
            )
            .strokeBorder(
                status.lineColor.opacity(0.18),
                lineWidth: 1
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status.title)
        .accessibilityValue(accessibilityValue)
        .onAppear {
            Self.logger.notice(
                """
                Pi heartbeat appeared \
                status=\(String(describing: status), privacy: .public) \
                animated=\(
                    status.shouldAnimate && reduceMotion == false,
                    privacy: .public
                )
                """
            )
        }
        .onChange(of: status) { newStatus in
            Self.logger.notice(
                """
                Pi heartbeat status changed \
                status=\(String(describing: newStatus), privacy: .public) \
                cycleDuration=\(
                    newStatus.cycleDuration,
                    format: .fixed(precision: 2),
                    privacy: .public
                )
                """
            )
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: status.systemImage)
                .font(.headline)
                .foregroundStyle(status.lineColor)
                .symbolEffect(
                    .pulse,
                    options: .repeating,
                    isActive:
                        status.shouldAnimate &&
                        reduceMotion == false
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(status.title)
                    .font(.headline)

                Text(status.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusIndicator
        }
    }

    private var statusIndicator: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status.lineColor)
                .frame(width: 8, height: 8)
                .shadow(
                    color: status.lineColor.opacity(0.65),
                    radius: status == .live ? 4 : 0
                )

            Text(statusLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(status.lineColor)
        }
    }

    private var statusLabel: String {
        switch status {
        case .live:
            return "LIVE"

        case .stale:
            return "STALE"

        case .disconnected:
            return "OFFLINE"
        }
    }

    // MARK: - Heartbeat Surface

    @ViewBuilder
    private var heartbeatSurface: some View {
        if reduceMotion || status.shouldAnimate == false {
            staticHeartbeat
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) {
                timeline in

                animatedHeartbeat(
                    date: timeline.date
                )
            }
        }
    }

    private var staticHeartbeat: some View {
        Canvas { context, size in
            drawBackgroundGrid(
                context: &context,
                size: size
            )

            let path = heartbeatPath(
                size: size,
                phase: status == .disconnected ? 0.82 : 0.68
            )

            context.stroke(
                path,
                with: .color(status.lineColor),
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
        .frame(height: waveformHeight)
        .background(
            Color.black.opacity(0.88),
            in: RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
        )
    }

    private func animatedHeartbeat(
        date: Date
    ) -> some View {
        let elapsed =
            date.timeIntervalSinceReferenceDate

        let cycleDuration =
            max(status.cycleDuration, 0.1)

        let phase =
            (elapsed.truncatingRemainder(
                dividingBy: cycleDuration
            )) / cycleDuration

        return Canvas { context, size in
            drawBackgroundGrid(
                context: &context,
                size: size
            )

            drawHeartbeatGlow(
                context: &context,
                size: size,
                phase: phase
            )

            let fullPath = heartbeatPath(
                size: size,
                phase: 1
            )

            context.stroke(
                fullPath,
                with: .color(
                    status.lineColor.opacity(0.16)
                ),
                style: StrokeStyle(
                    lineWidth: 1.5,
                    lineCap: .round,
                    lineJoin: .round
                )
            )

            let activePath = heartbeatPath(
                size: size,
                phase: phase
            )

            context.stroke(
                activePath,
                with: .color(status.lineColor),
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )

            drawLeadingDot(
                context: &context,
                size: size,
                phase: phase
            )
        }
        .frame(height: waveformHeight)
        .background(
            Color.black.opacity(0.88),
            in: RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
        )
    }

    // MARK: - EKG Pattern

    /*
     Normalized waveform points.

     The x values control timing across one animation cycle.

     Sequence:
       0.00–0.12 baseline
       0.14 small upstroke
       0.17 small downstroke
       0.20 baseline

       0.24 pre-spike dip
       0.275 large spike
       0.31 deep drop
       0.35 recovery
       0.40 baseline

       0.40–1.00 pause

     This creates:
       thump → THUMP → long pause
    */
    private let waveform: [CGPoint] = [
        CGPoint(x: 0.00, y: 0.50),
        CGPoint(x: 0.10, y: 0.50),

        // First, smaller thump
        CGPoint(x: 0.13, y: 0.45),
        CGPoint(x: 0.15, y: 0.31),
        CGPoint(x: 0.18, y: 0.61),
        CGPoint(x: 0.21, y: 0.50),

        // Brief spacing between thumps
        CGPoint(x: 0.235, y: 0.50),

        // Second, larger thump
        CGPoint(x: 0.255, y: 0.57),
        CGPoint(x: 0.285, y: 0.08),
        CGPoint(x: 0.315, y: 0.91),
        CGPoint(x: 0.35, y: 0.39),
        CGPoint(x: 0.39, y: 0.50),

        // Long pause
        CGPoint(x: 0.50, y: 0.50),
        CGPoint(x: 0.65, y: 0.50),
        CGPoint(x: 0.80, y: 0.50),
        CGPoint(x: 1.00, y: 0.50)
    ]

    private func heartbeatPath(
        size: CGSize,
        phase: Double
    ) -> Path {
        let clampedPhase =
            min(max(phase, 0), 1)

        let visibleX =
            CGFloat(clampedPhase) * size.width

        var path = Path()
        var started = false

        for index in waveform.indices {
            let current = waveform[index]

            let currentPoint = CGPoint(
                x: current.x * size.width,
                y: current.y * size.height
            )

            if currentPoint.x <= visibleX {
                if started == false {
                    path.move(to: currentPoint)
                    started = true
                } else {
                    path.addLine(to: currentPoint)
                }

                continue
            }

            guard index > 0 else {
                break
            }

            let previous = waveform[index - 1]

            let previousPoint = CGPoint(
                x: previous.x * size.width,
                y: previous.y * size.height
            )

            let segmentWidth =
                currentPoint.x - previousPoint.x

            guard segmentWidth > 0 else {
                break
            }

            let interpolation =
                (visibleX - previousPoint.x) /
                segmentWidth

            let interpolatedY =
                previousPoint.y +
                (
                    currentPoint.y -
                    previousPoint.y
                ) * interpolation

            path.addLine(
                to: CGPoint(
                    x: visibleX,
                    y: interpolatedY
                )
            )

            break
        }

        return path
    }

    private func waveformPoint(
        size: CGSize,
        phase: Double
    ) -> CGPoint {
        let clamped =
            min(max(phase, 0), 1)

        for index in 1..<waveform.count {
            let previous = waveform[index - 1]
            let current = waveform[index]

            guard clamped <= current.x else {
                continue
            }

            let segment =
                current.x - previous.x

            let localProgress: CGFloat

            if segment > 0 {
                localProgress =
                    (CGFloat(clamped) - previous.x) /
                    segment
            } else {
                localProgress = 0
            }

            let y =
                previous.y +
                (current.y - previous.y) *
                localProgress

            return CGPoint(
                x: CGFloat(clamped) * size.width,
                y: y * size.height
            )
        }

        return CGPoint(
            x: size.width,
            y: size.height * 0.5
        )
    }

    // MARK: - Drawing

    private func drawBackgroundGrid(
        context: inout GraphicsContext,
        size: CGSize
    ) {
        let minorSpacing: CGFloat = 12
        let majorSpacing: CGFloat = 48

        var minorPath = Path()
        var x: CGFloat = 0

        while x <= size.width {
            minorPath.move(
                to: CGPoint(x: x, y: 0)
            )
            minorPath.addLine(
                to: CGPoint(x: x, y: size.height)
            )

            x += minorSpacing
        }

        var y: CGFloat = 0

        while y <= size.height {
            minorPath.move(
                to: CGPoint(x: 0, y: y)
            )
            minorPath.addLine(
                to: CGPoint(x: size.width, y: y)
            )

            y += minorSpacing
        }

        context.stroke(
            minorPath,
            with: .color(
                status.lineColor.opacity(0.06)
            ),
            lineWidth: 0.5
        )

        var majorPath = Path()
        x = 0

        while x <= size.width {
            majorPath.move(
                to: CGPoint(x: x, y: 0)
            )
            majorPath.addLine(
                to: CGPoint(x: x, y: size.height)
            )

            x += majorSpacing
        }

        y = 0

        while y <= size.height {
            majorPath.move(
                to: CGPoint(x: 0, y: y)
            )
            majorPath.addLine(
                to: CGPoint(x: size.width, y: y)
            )

            y += majorSpacing
        }

        context.stroke(
            majorPath,
            with: .color(
                status.lineColor.opacity(0.13)
            ),
            lineWidth: 0.8
        )
    }

    private func drawHeartbeatGlow(
        context: inout GraphicsContext,
        size: CGSize,
        phase: Double
    ) {
        let activePath = heartbeatPath(
            size: size,
            phase: phase
        )

        context.drawLayer { layer in
            layer.addFilter(
                .blur(radius: 7)
            )

            layer.stroke(
                activePath,
                with: .color(
                    status.lineColor.opacity(0.58)
                ),
                style: StrokeStyle(
                    lineWidth: 7,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }

    private func drawLeadingDot(
        context: inout GraphicsContext,
        size: CGSize,
        phase: Double
    ) {
        let point = waveformPoint(
            size: size,
            phase: phase
        )

        let glowRect = CGRect(
            x: point.x - 8,
            y: point.y - 8,
            width: 16,
            height: 16
        )

        context.drawLayer { layer in
            layer.addFilter(
                .blur(radius: 5)
            )

            layer.fill(
                Path(ellipseIn: glowRect),
                with: .color(
                    status.lineColor.opacity(0.75)
                )
            )
        }

        let dotRect = CGRect(
            x: point.x - 3.5,
            y: point.y - 3.5,
            width: 7,
            height: 7
        )

        context.fill(
            Path(ellipseIn: dotRect),
            with: .color(status.lineColor)
        )
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Label(
                heartbeatCadenceText,
                systemImage: "waveform.path.ecg"
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()

            if let lastUpdated {
                Text(
                    lastUpdated.formatted(
                        date: .omitted,
                        time: .standard
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text("No sample")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var heartbeatCadenceText: String {
        switch status {
        case .live:
            return "Thump · thump · pause"

        case .stale:
            return "Delayed heartbeat"

        case .disconnected:
            return "Heartbeat stopped"
        }
    }

    private var accessibilityValue: String {
        switch status {
        case .live:
            return "The Raspberry Pi is responding normally."

        case .stale:
            return "The last Raspberry Pi response is stale."

        case .disconnected:
            return "The Raspberry Pi is not currently responding."
        }
    }
}
*/
//
//  PiHeartbeatEKGView.swift
//  SSHSwiftUIDemo
//
//  Animated Raspberry Pi endpoint heartbeat visualization.
//  This is service-health telemetry, not medical data.
//

import OSLog
import SwiftUI

struct PiHeartbeatEKGView: View {

    enum Status: Equatable {
        case live
        case stale
        case disconnected

        var title: String {
            switch self {
            case .live: return "Pi Heartbeat"
            case .stale: return "Heartbeat Delayed"
            case .disconnected: return "No Heartbeat"
            }
        }

        var subtitle: String {
            switch self {
            case .live: return "Monitoring endpoint responding"
            case .stale: return "Last response is stale"
            case .disconnected: return "Waiting for the Pi"
            }
        }

        var systemImage: String {
            switch self {
            case .live: return "heart.fill"
            case .stale: return "heart.slash"
            case .disconnected: return "wifi.slash"
            }
        }

        var lineColor: Color {
            switch self {
            case .live: return .green
            case .stale: return .orange
            case .disconnected: return .secondary
            }
        }

        var cycleDuration: TimeInterval {
            switch self {
            case .live: return 2.50
            case .stale: return 5.20
            case .disconnected: return 2.50
            }
        }

        var shouldAnimate: Bool {
            self != .disconnected
        }
    }

    let status: Status
    let lastUpdated: Date?

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SSHSwiftUIDemo",
        category: "PiHeartbeatEKGView"
    )

    private let waveformHeight: CGFloat = 92
    private let lineWidth: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            heartbeatSurface
            footer
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(status.lineColor.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status.title)
        .accessibilityValue(accessibilityValue)
        .onAppear {
            Self.logger.notice(
                "Pi heartbeat appeared status=\(String(describing: status), privacy: .public) animated=\(status.shouldAnimate && !reduceMotion, privacy: .public)"
            )
        }
        .onChange(of: status) { newStatus in
            Self.logger.notice(
                "Pi heartbeat status changed status=\(String(describing: newStatus), privacy: .public) cycleDuration=\(newStatus.cycleDuration, format: .fixed(precision: 2), privacy: .public)"
            )
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: status.systemImage)
                .font(.headline)
                .foregroundStyle(status.lineColor)
                .symbolEffect(
                    .pulse,
                    options: .repeating,
                    isActive: status.shouldAnimate && !reduceMotion
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(status.title)
                    .font(.headline)

                Text(status.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
            statusIndicator
        }
    }

    private var statusIndicator: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status.lineColor)
                .frame(width: 8, height: 8)
                .shadow(
                    color: status.lineColor.opacity(0.65),
                    radius: status == .live ? 4 : 0
                )

            Text(statusLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(status.lineColor)
        }
    }

    private var statusLabel: String {
        switch status {
        case .live: return "LIVE"
        case .stale: return "STALE"
        case .disconnected: return "OFFLINE"
        }
    }

    @ViewBuilder
    private var heartbeatSurface: some View {
        if reduceMotion || !status.shouldAnimate {
            staticHeartbeat
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                animatedHeartbeat(date: timeline.date)
            }
        }
    }

    private var staticHeartbeat: some View {
        Canvas { context, size in
            drawBackgroundGrid(context: &context, size: size)

            context.stroke(
                heartbeatPath(size: size, phase: 1),
                with: .color(status.lineColor),
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
        .frame(height: waveformHeight)
        .background(
            Color.black.opacity(0.88),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func animatedHeartbeat(date: Date) -> some View {
        let elapsed = date.timeIntervalSinceReferenceDate
        let duration = max(status.cycleDuration, 0.1)
        let phase = elapsed.truncatingRemainder(dividingBy: duration) / duration

        return Canvas { context, size in
            drawBackgroundGrid(context: &context, size: size)

            let fullPath = heartbeatPath(size: size, phase: 1)
            context.stroke(
                fullPath,
                with: .color(status.lineColor.opacity(0.16)),
                style: StrokeStyle(
                    lineWidth: 1.5,
                    lineCap: .round,
                    lineJoin: .round
                )
            )

            drawHeartbeatGlow(context: &context, size: size, phase: phase)

            let activePath = heartbeatPath(size: size, phase: phase)
            context.stroke(
                activePath,
                with: .color(status.lineColor),
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )

            drawLeadingDot(context: &context, size: size, phase: phase)
        }
        .frame(height: waveformHeight)
        .background(
            Color.black.opacity(0.88),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // Two complete lub-dub complexes are always visible across the surface.
    private let waveform: [CGPoint] = [
        CGPoint(x: 0.00, y: 0.50),
        CGPoint(x: 0.07, y: 0.50),

        // Beat one: thump -> THUMP
        CGPoint(x: 0.10, y: 0.44),
        CGPoint(x: 0.125, y: 0.31),
        CGPoint(x: 0.155, y: 0.62),
        CGPoint(x: 0.185, y: 0.50),
        CGPoint(x: 0.205, y: 0.50),
        CGPoint(x: 0.225, y: 0.57),
        CGPoint(x: 0.255, y: 0.08),
        CGPoint(x: 0.285, y: 0.91),
        CGPoint(x: 0.320, y: 0.39),
        CGPoint(x: 0.355, y: 0.50),
        CGPoint(x: 0.47, y: 0.50),

        // Beat two: thump -> THUMP
        CGPoint(x: 0.50, y: 0.44),
        CGPoint(x: 0.525, y: 0.31),
        CGPoint(x: 0.555, y: 0.62),
        CGPoint(x: 0.585, y: 0.50),
        CGPoint(x: 0.605, y: 0.50),
        CGPoint(x: 0.625, y: 0.57),
        CGPoint(x: 0.655, y: 0.08),
        CGPoint(x: 0.685, y: 0.91),
        CGPoint(x: 0.720, y: 0.39),
        CGPoint(x: 0.755, y: 0.50),

        // Pause after the second beat.
        CGPoint(x: 0.84, y: 0.50),
        CGPoint(x: 0.92, y: 0.50),
        CGPoint(x: 1.00, y: 0.50)
    ]

    private func heartbeatPath(size: CGSize, phase: Double) -> Path {
        let clampedPhase = min(max(phase, 0), 1)
        let visibleX = CGFloat(clampedPhase) * size.width

        var path = Path()
        var started = false

        for index in waveform.indices {
            let current = waveform[index]
            let currentPoint = CGPoint(
                x: current.x * size.width,
                y: current.y * size.height
            )

            if currentPoint.x <= visibleX {
                if !started {
                    path.move(to: currentPoint)
                    started = true
                } else {
                    path.addLine(to: currentPoint)
                }
                continue
            }

            guard index > 0, started else { break }

            let previous = waveform[index - 1]
            let previousPoint = CGPoint(
                x: previous.x * size.width,
                y: previous.y * size.height
            )
            let segmentWidth = currentPoint.x - previousPoint.x
            guard segmentWidth > 0 else { break }

            let interpolation = (visibleX - previousPoint.x) / segmentWidth
            let interpolatedY = previousPoint.y
                + (currentPoint.y - previousPoint.y) * interpolation

            path.addLine(to: CGPoint(x: visibleX, y: interpolatedY))
            break
        }

        return path
    }

    private func waveformPoint(size: CGSize, phase: Double) -> CGPoint {
        let clamped = min(max(phase, 0), 1)

        for index in 1..<waveform.count {
            let previous = waveform[index - 1]
            let current = waveform[index]
            guard CGFloat(clamped) <= current.x else { continue }

            let segment = current.x - previous.x
            let localProgress: CGFloat = segment > 0
                ? (CGFloat(clamped) - previous.x) / segment
                : 0
            let y = previous.y + (current.y - previous.y) * localProgress

            return CGPoint(
                x: CGFloat(clamped) * size.width,
                y: y * size.height
            )
        }

        return CGPoint(x: size.width, y: size.height * 0.5)
    }

    private func drawBackgroundGrid(
        context: inout GraphicsContext,
        size: CGSize
    ) {
        let minorSpacing: CGFloat = 12
        let majorSpacing: CGFloat = 48

        var minorPath = Path()
        var x: CGFloat = 0
        while x <= size.width {
            minorPath.move(to: CGPoint(x: x, y: 0))
            minorPath.addLine(to: CGPoint(x: x, y: size.height))
            x += minorSpacing
        }

        var y: CGFloat = 0
        while y <= size.height {
            minorPath.move(to: CGPoint(x: 0, y: y))
            minorPath.addLine(to: CGPoint(x: size.width, y: y))
            y += minorSpacing
        }

        context.stroke(
            minorPath,
            with: .color(status.lineColor.opacity(0.06)),
            lineWidth: 0.5
        )

        var majorPath = Path()
        x = 0
        while x <= size.width {
            majorPath.move(to: CGPoint(x: x, y: 0))
            majorPath.addLine(to: CGPoint(x: x, y: size.height))
            x += majorSpacing
        }

        y = 0
        while y <= size.height {
            majorPath.move(to: CGPoint(x: 0, y: y))
            majorPath.addLine(to: CGPoint(x: size.width, y: y))
            y += majorSpacing
        }

        context.stroke(
            majorPath,
            with: .color(status.lineColor.opacity(0.13)),
            lineWidth: 0.8
        )
    }

    private func drawHeartbeatGlow(
        context: inout GraphicsContext,
        size: CGSize,
        phase: Double
    ) {
        let activePath = heartbeatPath(size: size, phase: phase)

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 7))
            layer.stroke(
                activePath,
                with: .color(status.lineColor.opacity(0.58)),
                style: StrokeStyle(
                    lineWidth: 7,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }

    private func drawLeadingDot(
        context: inout GraphicsContext,
        size: CGSize,
        phase: Double
    ) {
        let point = waveformPoint(size: size, phase: phase)

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 5))
            layer.fill(
                Path(ellipseIn: CGRect(
                    x: point.x - 8,
                    y: point.y - 8,
                    width: 16,
                    height: 16
                )),
                with: .color(status.lineColor.opacity(0.75))
            )
        }

        context.fill(
            Path(ellipseIn: CGRect(
                x: point.x - 3.5,
                y: point.y - 3.5,
                width: 7,
                height: 7
            )),
            with: .color(status.lineColor)
        )
    }

    private var footer: some View {
        HStack {
            Label(heartbeatCadenceText, systemImage: "waveform.path.ecg")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            if let lastUpdated {
                Text(lastUpdated.formatted(date: .omitted, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("No sample")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var heartbeatCadenceText: String {
        switch status {
        case .live: return "Thump · thump · pause"
        case .stale: return "Delayed heartbeat"
        case .disconnected: return "Heartbeat stopped"
        }
    }

    private var accessibilityValue: String {
        switch status {
        case .live: return "The Raspberry Pi is responding normally."
        case .stale: return "The last Raspberry Pi response is stale."
        case .disconnected: return "The Raspberry Pi is not currently responding."
        }
    }
}

// MARK: - Heartbeat Freshness Policy

enum PiHeartbeatFreshnessPolicy {

    /// systemd publishes one heartbeat approximately every five minutes.
    static let expectedPublishInterval: TimeInterval = 5 * 60

    /// Allows two minutes for timer drift, LTE latency, Worker processing,
    /// clock skew, and polling alignment.
    static let staleAfter: TimeInterval = 7 * 60

    /// Three missed heartbeat publications plus one minute of tolerance.
    static let offlineAfter: TimeInterval = 16 * 60

    static func age(
        since lastHeartbeat: Date,
        now: Date = Date()
    ) -> TimeInterval {
        max(
            0,
            now.timeIntervalSince(lastHeartbeat)
        )
    }
}
