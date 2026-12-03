import AppKit
import SwiftUI
import WidgetKit

struct TwsTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: TwsSnapshot
}

struct TwsTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> TwsTimelineEntry {
        TwsTimelineEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (TwsTimelineEntry) -> Void) {
        let snap = context.isPreview ? TwsSnapshot.placeholder : TwsSharedStore.load()
        completion(TwsTimelineEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TwsTimelineEntry>) -> Void) {
        let snap = TwsSharedStore.load()
        let entry = TwsTimelineEntry(date: Date(), snapshot: snap)
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct TwsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TwsTimelineEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallTwsWidgetView(snapshot: entry.snapshot)
            default:
                MediumTwsWidgetView(snapshot: entry.snapshot)
            }
        }
        .widgetURL(URL(string: "vivotws://refresh"))
    }
}

// MARK: - Apple Native Batteries Ring
struct AppleBatteryRing: View {
    let percent: Int?
    let connected: Bool
    let size: CGFloat
    let lineWidth: CGFloat
    let iconSize: CGFloat

    private var progress: Double {
        guard connected, let p = percent, p >= 0 else { return 0 }
        return min(1.0, max(0.0, Double(p) / 100.0))
    }

    private var ringColor: Color {
        guard connected, let p = percent, p >= 0 else {
            return Color.secondary.opacity(0.28)
        }
        if p <= 15 { return Color(nsColor: .systemRed) }
        if p <= 25 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemGreen)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: lineWidth)

            if connected && progress > 0 {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        ringColor,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }

            Image(systemName: "earbuds")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(connected ? Color.primary : Color.secondary)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}

private extension TwsSnapshot {
    var displayBatteryPercent: Int? {
        guard connected else { return nil }
        let valid = [leftBattery, rightBattery].filter { $0 >= 0 && $0 <= 100 }
        return valid.min()
    }
}

// MARK: - Small (2x2, 164x164) Pure Apple Minimalism
struct SmallTwsWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let snapshot: TwsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Row: Apple Battery Ring + Big SF Pro Rounded Percentage Only
            HStack(alignment: .center, spacing: 8) {
                Link(destination: URL(string: "vivotws://refresh")!) {
                    AppleBatteryRing(
                        percent: snapshot.displayBatteryPercent,
                        connected: snapshot.connected,
                        size: 48,
                        lineWidth: 4.8,
                        iconSize: 19
                    )
                }

                Spacer(minLength: 2)

                if let pct = snapshot.displayBatteryPercent {
                    Text("\(pct)%")
                        .font(.system(size: 28, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text(snapshot.connected ? "—" : L10n.text("status.disconnected"))
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            Spacer(minLength: 6)

            // Single Clean Title Line (shows brief note only on error like wear-required)
            Text(snapshot.localizedStatusNote.isEmpty ? snapshot.deviceName : snapshot.localizedStatusNote)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(snapshot.localizedStatusNote.isEmpty ? Color.primary : Color.orange)
                .lineLimit(1)

            Spacer(minLength: 10)

            // Bottom: 3 Pure Icon-Only Apple Control Center Circular Buttons
            HStack(spacing: 0) {
                smallIconButton(mode: .anc, url: "vivotws://mode/anc")
                Spacer(minLength: 0)
                smallIconButton(mode: .transparency, url: "vivotws://mode/transparency")
                Spacer(minLength: 0)
                smallIconButton(mode: .off, url: "vivotws://mode/off")
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func smallIconButton(mode: NoiseMode, url: String) -> some View {
        let active = snapshot.connected && (snapshot.noiseMode == mode || (mode == .anc && snapshot.noiseMode == .auto))
        let fullColor = renderingMode == .fullColor
        return Link(destination: URL(string: url)!) {
            ZStack {
                if active && !fullColor {
                    // High-contrast solid inverted circle in macOS desktop monochrome/vibrant mode
                    Circle()
                        .fill(Color.primary)
                        .frame(width: 38, height: 38)
                        .widgetAccentable()

                    Image(systemName: mode.sfSymbol)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                } else {
                    Circle()
                        .fill(
                            active
                                ? Color(nsColor: .systemBlue)
                                : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.075)
                        )
                        .frame(width: 38, height: 38)
                        .widgetAccentable(active)

                    Image(systemName: mode.sfSymbol)
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(
                            active
                                ? Color.white
                                : (snapshot.connected ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.6))
                        )
                }
            }
            .compositingGroup()
        }
    }
}

// MARK: - Medium (4x2, 344x164) Pure Apple Minimalism
struct MediumTwsWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let snapshot: TwsSnapshot

    var body: some View {
        VStack(spacing: 0) {
            // Top Row: Apple Battery Ring + Device Title + Big SF Pro Rounded Percentage Only
            HStack(alignment: .center, spacing: 14) {
                Link(destination: URL(string: "vivotws://refresh")!) {
                    AppleBatteryRing(
                        percent: snapshot.displayBatteryPercent,
                        connected: snapshot.connected,
                        size: 52,
                        lineWidth: 5.0,
                        iconSize: 20
                    )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.deviceName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !snapshot.localizedStatusNote.isEmpty {
                        Text(snapshot.localizedStatusNote)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else if !snapshot.connected {
                        Text(L10n.text("status.disconnected"))
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let pct = snapshot.displayBatteryPercent {
                    Text("\(pct)%")
                        .font(.system(size: 30, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 14)

            // Bottom: Pure Icon-Only macOS Control Center Frosted Segmented Bar
            HStack(spacing: 4) {
                mediumIconSegment(mode: .anc, url: "vivotws://mode/anc")
                mediumIconSegment(mode: .transparency, url: "vivotws://mode/transparency")
                mediumIconSegment(mode: .off, url: "vivotws://mode/off")
            }
            .padding(4)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
            )
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func mediumIconSegment(mode: NoiseMode, url: String) -> some View {
        let active = snapshot.connected && (snapshot.noiseMode == mode || (mode == .anc && snapshot.noiseMode == .auto))
        let fullColor = renderingMode == .fullColor
        return Link(destination: URL(string: url)!) {
            ZStack {
                if active && !fullColor {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary)
                        .widgetAccentable()

                    Image(systemName: mode.sfSymbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                } else {
                    if active {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                                radius: 3, x: 0, y: 1
                            )
                    }

                    Image(systemName: mode.sfSymbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(
                            active
                                ? (colorScheme == .dark ? Color.white : Color(nsColor: .systemBlue))
                                : (snapshot.connected ? Color.primary.opacity(fullColor ? 0.68 : 0.45) : Color.secondary.opacity(0.55))
                        )
                        .widgetAccentable(active)
                }
            }
            .compositingGroup()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@main
struct VivoTWSWidgetBundle: WidgetBundle {
    var body: some Widget {
        VivoTWSWidget()
    }
}

struct VivoTWSWidget: Widget {
    let kind: String = "com.cham.vivotws.mac.widget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TwsTimelineProvider()) { entry in
            TwsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(LocalizedStringKey("widget.display_name"))
        .description(LocalizedStringKey("widget.description"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
