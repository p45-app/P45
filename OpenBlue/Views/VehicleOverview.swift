import SwiftUI

struct VehicleOverview: View {
    let panels: CarPanels
    let showDetails: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VehicleIndicatorRow()
            Button(action: showDetails) {
                BlendedCarArtwork(asset: "CarProfile")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(tr("Car. ", "Bil. ") + panels.accessibilitySummary)
                .accessibilityHint(tr("Shows individual door and hatch status", "Viser status for hver dør og luke"))
            if !panels.open.isEmpty || !panels.complete {
                Button(action: showDetails) {
                    HStack(spacing: 5) {
                        if !panels.complete { Image(systemName: "questionmark.circle") }
                        Text(panels.summary).lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: "chevron.right").font(.system(size: 8))
                    }.font(.system(size: 11))
                        .foregroundStyle(panels.open.isEmpty ? Color.secondary : .vehicleTurquoise)
                        .frame(minHeight: 28)
                }.buttonStyle(.plain)
            }
        }
    }
}

private struct VehicleIndicatorRow: View {
    @EnvironmentObject private var store: CarStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { timeline in
            HStack(spacing: 0) {
                ReportedActivityIcon(climate: true, state: .resolve(store.status.climateOn,
                    at: store.status.reportedAt, readFailed: store.statusReadFailed, now: timeline.date))
                    .frame(maxWidth: .infinity)
                VStack(spacing: 3) {
                    Text(displayOptions.distance(store.status.odometerKM))
                        .font(.system(size: 17, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Text(tr("Odometer", "Kilometerstand")).font(.system(size: 9)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(store.status.odometerKM.map {
                        tr("Last reported mileage: ", "Sist mottatt kilometerstand: ") + displayOptions.distance($0)
                    } ?? tr("Mileage unknown", "Kilometerstand ukjent"))
                ReportedActivityIcon(climate: false, state: .resolve(store.status.charging,
                    at: store.status.reportedAt, readFailed: store.statusReadFailed, now: timeline.date))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ReportedActivityIcon: View {
    let climate: Bool
    let state: ReportedActivity

    var body: some View {
        Group {
            if climate && state.active {
                ClimateActivityIcon(active: true)
            } else {
                Image(systemName: climate ? "fanblades.fill" : "bolt.fill")
            }
        }.font(.system(size: 23, weight: .medium))
            .frame(width: 44, height: 44)
            .foregroundStyle(state.active ? Color.vehicleTurquoise : Color.secondary.opacity(0.45))
            .shadow(color: state.active ? Color.vehicleTurquoise.opacity(0.3) : .clear, radius: 7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((climate ? tr("Climate: ", "Klima: ") : tr("Charging: ", "Lading: ")) + statusTitle)
    }

    private var statusTitle: String {
        switch state {
        case .on: return climate ? tr("on", "på") : tr("charging", "lader")
        case .off: return climate ? tr("off", "av") : tr("not charging", "lader ikke")
        case .staleOn: return climate ? tr("last reported on, older reading", "sist rapportert på, eldre avlesning") : tr("last reported charging, older reading", "sist rapportert lading, eldre avlesning")
        case .staleOff: return climate ? tr("last reported off, older reading", "sist rapportert av, eldre avlesning") : tr("last reported not charging, older reading", "sist rapportert ingen lading, eldre avlesning")
        case .unknown: return tr("unknown", "ukjent")
        }
    }
}

/// Native vector drawing from the one bundled SVG, preserving its viewBox.
struct CarPanelIndicator: View {
    let panels: CarPanels

    var body: some View {
        Group {
            switch CarStatusSVG.bundled.flatMap({ template in Result { try template.drawing(for: panels) } }) {
            case .success(let document):
                Canvas { context, size in
                    let box = document.viewBox
                    let width = CGFloat(box[2]), height = CGFloat(box[3])
                    let scale = min(size.width / width, size.height / height)
                    context.translateBy(x: (size.width - width * scale) / 2, y: (size.height - height * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    context.translateBy(x: -CGFloat(box[0]), y: -CGFloat(box[1]))
                    for shape in document.shapes where shape.visible {
                        let path = vectorPath(shape.commands)
                        if let fill = color(shape.fill) {
                            context.fill(path, with: .color(fill.opacity(shape.fillOpacity)))
                        }
                        if let stroke = color(shape.stroke) {
                            context.stroke(path, with: .color(stroke.opacity(shape.strokeOpacity)),
                                style: StrokeStyle(lineWidth: CGFloat(shape.strokeWidth),
                                    lineCap: shape.lineCap == "round" ? .round : .butt,
                                    lineJoin: shape.lineJoin == "round" ? .round : .miter))
                        }
                    }
                }
            case .failure:
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    .accessibilityLabel(tr("Unable to load status icon", "Statusikon kunne ikke lastes"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !panels.complete {
                Image(systemName: "questionmark.circle.fill").font(.system(size: 12))
                    .foregroundStyle(.secondary).padding(2).background(Color.appBackground, in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(panels.accessibilitySummary)
    }

    private func vectorPath(_ commands: [SVGPathCommand]) -> Path {
        Path { path in
            for command in commands {
                switch command {
                case .move(let x, let y): path.move(to: CGPoint(x: CGFloat(x), y: CGFloat(y)))
                case .line(let x, let y): path.addLine(to: CGPoint(x: CGFloat(x), y: CGFloat(y)))
                case .quadratic(let cx, let cy, let x, let y):
                    path.addQuadCurve(to: CGPoint(x: CGFloat(x), y: CGFloat(y)), control: CGPoint(x: CGFloat(cx), y: CGFloat(cy)))
                case .close: path.closeSubpath()
                }
            }
        }
    }

    private func color(_ paint: String) -> Color? {
        guard paint != "none", let rgb = UInt32(paint.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

extension Color {
    static let vehicleTurquoise = Color(red: 18 / 255.0, green: 217 / 255.0, blue: 199 / 255.0)
}

struct CarPanelDetails: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @State private var previewPanels: Set<CarPanel> = [.frontLeft]
    @State private var preview = false

    private var displayedPanels: CarPanels {
        guard store.demo && preview else { return store.status.panels }
        return CarPanels(frontLeft: previewPanels.contains(.frontLeft), frontRight: previewPanels.contains(.frontRight),
                         rearLeft: previewPanels.contains(.rearLeft), rearRight: previewPanels.contains(.rearRight),
                         hood: previewPanels.contains(.hood), tailgate: previewPanels.contains(.tailgate))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                CompactStatusLine()
                CarPanelIndicator(panels: displayedPanels)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 70, idealHeight: 160, maxHeight: 210)
                if store.demo {
                    Toggle(tr("Simulate open doors or hatches", "Demonstrer åpen dør/luke"), isOn: $preview)
                    if preview {
                        HStack {
                            Menu(tr("Select open doors and hatches", "Velg åpne deler")) {
                                ForEach(CarPanel.allCases) { panel in
                                    Toggle(panel.title, isOn: Binding(get: { previewPanels.contains(panel) }, set: { open in
                                        if open { previewPanels.insert(panel) } else { previewPanels.remove(panel) }
                                    }))
                                }
                            }
                            Spacer()
                            Button(previewPanels.count == 6 ? tr("Close all", "Lukk alle") : tr("Open all", "Åpne alle")) {
                                previewPanels = previewPanels.count == 6 ? [] : Set(CarPanel.allCases)
                            }
                        }.font(.caption)
                    }
                }
                ForEach(CarPanel.allCases) { panel in
                    HStack {
                        Text(panel.title)
                        Spacer()
                        let state = displayedPanels.state(of: panel)
                        if state == .open { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.vehicleTurquoise) }
                        Text(state.title).foregroundStyle(state == .open ? Color.vehicleTurquoise : .secondary)
                    }.font(.system(size: 14)).frame(minHeight: 24)
                }
                Text(tr("Last reported status. A question mark means some data is missing.", "Viser siste rapporterte tilstand, ikke sanntid. ? betyr at noe av statusen er ukjent."))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20).background(Color.appBackground)
                .navigationTitle(tr("Doors and hatches", "Dører og luker")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "Ferdig")) { dismiss() } } }
        }
    }
}
