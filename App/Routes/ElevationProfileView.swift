import SwiftUI

struct ElevationProfileView: View {
    let profile: RouteProfile
    let focusDistanceMeters: Double
    @Binding var analysisMode: ElevationAnalysisMode
    let onScrub: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Elevation profile")
                    .font(.headline)
                Spacer()
                Text(formattedMiles(profile.totalDistanceMeters))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                ProfileMetric(value: formattedFeet(profile.ascentMeters), label: "gain")
                ProfileMetric(value: formattedFeet(profile.descentMeters), label: "loss")
                ProfileMetric(value: formattedFeet(profile.maximumElevationMeters), label: "high")
                ProfileMetric(value: "\(profile.sections.count)", label: "sections")
            }

            Picker("Elevation mode", selection: $analysisMode) {
                ForEach(ElevationAnalysisMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(analysisMode.explanation)
                .font(.caption2)
                .foregroundStyle(.secondary)

            GeometryReader { geometry in
                let rect = CGRect(origin: .zero, size: geometry.size)
                ZStack(alignment: .topLeading) {
                    sectionBackgrounds(in: rect)
                    elevationArea(in: rect)
                    elevationLine(in: rect)
                    focusOverlay(in: rect)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = max(0, min(1, value.location.x / max(rect.width, 1)))
                            onScrub(fraction * profile.totalDistanceMeters)
                        }
                )
            }
            .frame(height: 142)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 1))

            if let focus = profile.point(atDistance: focusDistanceMeters) {
                HStack(spacing: 12) {
                    Label(formattedMiles(focus.distanceMeters), systemImage: "location")
                    Label(formattedFeet(focus.elevationMeters), systemImage: "mountain.2")
                    if let grade = gradeNear(focus) {
                        Label(String(format: "%.0f%% grade", grade), systemImage: "arrow.up.right")
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            if !profile.sections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(profile.sections.prefix(10)) { section in
                            SectionChip(section: section)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }

    private func sectionBackgrounds(in rect: CGRect) -> some View {
        ForEach(profile.sections) { section in
            let startX = x(for: section.startDistanceMeters, in: rect)
            let endX = x(for: section.endDistanceMeters, in: rect)
            Rectangle()
                .fill(color(for: section).opacity(0.13))
                .frame(width: max(1, endX - startX), height: rect.height)
                .offset(x: startX)
        }
    }

    private func elevationArea(in rect: CGRect) -> some View {
        var path = elevationPath(in: rect)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path.fill(
            LinearGradient(
                colors: [Color.green.opacity(0.34), Color.green.opacity(0.04)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func elevationLine(in rect: CGRect) -> some View {
        elevationPath(in: rect)
            .stroke(Color.green.opacity(0.95), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
    }

    private func focusOverlay(in rect: CGRect) -> some View {
        let focusX = x(for: focusDistanceMeters, in: rect)
        let point = profile.point(atDistance: focusDistanceMeters)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.blue.opacity(0.9))
                .frame(width: 2, height: rect.height)
                .offset(x: focusX - 1)
            if let point {
                Circle()
                    .fill(Color.blue)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .offset(x: focusX - 5.5, y: y(for: point.elevationMeters, in: rect) - 5.5)
            }
        }
    }

    private func elevationPath(in rect: CGRect) -> Path {
        var path = Path()
        guard !profile.points.isEmpty else { return path }
        for (index, point) in profile.points.enumerated() {
            let position = CGPoint(x: x(for: point.distanceMeters, in: rect), y: y(for: point.elevationMeters, in: rect))
            if index == 0 {
                path.move(to: position)
            } else {
                path.addLine(to: position)
            }
        }
        return path
    }

    private func x(for distance: Double, in rect: CGRect) -> CGFloat {
        CGFloat(max(0, min(1, distance / max(profile.totalDistanceMeters, 1)))) * rect.width
    }

    private func y(for elevation: Double, in rect: CGRect) -> CGFloat {
        let minimum = profile.minimumElevationMeters
        let maximum = profile.maximumElevationMeters
        let span = max(maximum - minimum, 1)
        let normalized = (elevation - minimum) / span
        return rect.height - CGFloat(normalized) * (rect.height - 18) - 9
    }

    private func gradeNear(_ point: RouteProfilePoint) -> Double? {
        guard let index = profile.points.firstIndex(where: { $0.distanceMeters >= point.distanceMeters }), index > 0, index < profile.points.count else {
            return nil
        }
        let previous = profile.points[index - 1]
        let next = profile.points[min(index + 1, profile.points.count - 1)]
        let distance = max(next.distanceMeters - previous.distanceMeters, 1)
        return (next.elevationMeters - previous.elevationMeters) / distance * 100
    }

    private func color(for section: RouteSection) -> Color {
        switch section.strenuousness {
        case .easy: return .green
        case .moderate: return .yellow
        case .hard: return .orange
        case .severe: return .red
        }
    }
}

private struct ProfileMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.caption.weight(.bold))
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SectionChip: View {
    let section: RouteSection

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.bold))
            Text(subtitle)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(color.opacity(0.32), lineWidth: 1))
    }

    private var title: String {
        let direction: String
        switch section.kind {
        case .climb: direction = "Climb"
        case .descent: direction = "Descent"
        case .rolling: direction = "Rolling"
        }
        return "\(direction) • \(section.strenuousness.rawValue)"
    }

    private var subtitle: String {
        "\(formattedMiles(section.distanceMeters)) • \(formattedSignedFeet(section.elevationChangeMeters)) net"
    }

    private var color: Color {
        switch section.strenuousness {
        case .easy: return .green
        case .moderate: return .yellow
        case .hard: return .orange
        case .severe: return .red
        }
    }
}

private func formattedFeet(_ meters: Double) -> String {
    "\(Int((meters * 3.28084).rounded()).formatted()) ft"
}

private func formattedSignedFeet(_ meters: Double) -> String {
    let sign = meters >= 0 ? "+" : "−"
    return "\(sign)\(Int((abs(meters) * 3.28084).rounded()).formatted()) ft"
}

private func formattedMiles(_ meters: Double) -> String {
    let miles = meters / 1609.344
    if miles >= 10 {
        return String(format: "%.0f mi", miles)
    }
    return String(format: "%.1f mi", miles)
}
