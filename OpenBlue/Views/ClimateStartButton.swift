import SwiftUI

struct ClimateStartButton: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let preset: ClimatePreset
    let season: PresetSeason?
    var favorite: PresetSeason? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            let state = store.climateButton(for: preset, favorite: favorite, now: timeline.date)
            let color = tone(state.season ?? season)
            let filled = favorite == nil && state.phase == .ready
            let highlighted = state.animatesActivity || state.showsProgress
            let ink = filled ? Color.black : Color.primary
            Button {
                Task { await store.perform(preset.command, presetSeason: season) }
            } label: {
                HStack(spacing: 10) {
                    if state.showsProgress {
                        ProgressView().controlSize(.small).tint(color)
                            .frame(width: 22, height: 22).accessibilityHidden(true)
                    } else if state.animatesActivity {
                        ClimateActivityIcon(active: true).font(.system(size: 22)).foregroundStyle(color)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: state.phase == .stale ? "clock" : (favorite?.symbol ?? "wind"))
                            .font(.system(size: 22)).foregroundStyle(state.phase == .stale ? Color.orange : (filled ? ink : color))
                            .frame(width: 22, height: 22).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title ?? readyTitle)
                            .font(.system(size: favorite == nil ? 14 : 13, weight: .medium))
                            .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7)
                            .contentTransition(.opacity)
                        Text(state.detail ?? (state.animatesActivity || favorite == nil
                            ? displayOptions.temperature(preset.temperature) + tr(" selected", " valgt")
                            : displayOptions.temperature(preset.temperature) + " · 10 min"))
                            .font(.caption).foregroundStyle(ink.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    if state.animatesActivity {
                        Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, minHeight: 66)
                .background(filled ? color : (highlighted ? color.opacity(0.15) : Color.appCard),
                            in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(highlighted ? color.opacity(0.7) : .clear, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(store.busy || store.climateDisplay.pending || state.preventsStart)
            .accessibilityElement(children: .combine)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state.phase)
        }
    }

    private var readyTitle: String {
        if let favorite { return "Start \(favorite.title.lowercased())" }
        return store.status.climateOn == true ? tr("Apply settings", "Bruk innstillinger") : "Start · 10 min"
    }

    private func tone(_ season: PresetSeason?) -> Color {
        switch season {
        case .summer: return .cyan
        case .winter: return .orange
        case nil: return .mint
        }
    }
}

struct ClimateActivityIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    var active: Bool

    var body: some View {
        let animate = active && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !animate)) { timeline in
            Image(systemName: "fanblades.fill")
                .rotationEffect(.degrees(animate
                    ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) * 120 : 0))
        }.accessibilityHidden(true)
    }
}
