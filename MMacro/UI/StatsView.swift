import SwiftUI

/// The Stats window: the last run or a time span, as big numbers on top and sections below (app.py's open_stats).
struct StatsView: View {
    @EnvironmentObject var macro: Macro
    @State private var view = "Last run"
    @State private var from = Date()
    @State private var to = Date()
    @State private var custom: (Double, Double)?
    var embedded = false                     // the Stats section of the main window, not its own window

    var body: some View {
        if embedded {
            panel
        } else {
            ZStack {
                WindowBackdrop().ignoresSafeArea()
                ScrollView { panel.padding(16) }
            }
            .preferredColorScheme(.dark)
            .frame(minWidth: 520, idealWidth: 560, minHeight: 420, idealHeight: 640)
            .onAppear { Log.note("stats", "stats_window_open") }
        }
    }

    private var panel: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                if !embedded { Text("Stats").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Text) }
                picker
                content
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(Stats.VIEWS, id: \.self) { v in
                    Button(v) { pick(v) }
                        .font(.system(size: 11, weight: view == v ? .semibold : .regular))
                        .foregroundStyle(view == v ? Theme.Accent : Theme.Text)
                        .frame(maxWidth: .infinity)
                        .glassButton()
                        .controlSize(.small)
                }
            }
            if view == "Custom" {
                HStack(spacing: 8) {
                    DatePicker("From", selection: $from, displayedComponents: .date)
                    DatePicker("To", selection: $to, displayedComponents: .date)
                    Button("Show") { pick("Custom") }.glassButton().controlSize(.small)
                }
                .font(.system(size: 11))
            }
        }
    }

    private func pick(_ v: String) {
        if v == "Custom" {
            guard let span = Stats.customSpan(from, to) else {
                Alerts.warn(Macro.TITLE, "To must be on or after From.")
                return
            }
            custom = span
        }
        view = v
        Log.note("stats", "stats_view view=\"\(v)\"")
    }

    /// (label, numbers) for the picked view; nil numbers when there's no run yet.
    private func current() -> (String, Stats.Summary?) {
        _ = macro.statsTick                        // redraw as counts change
        let now = mono()
        let run = macro.stats
        if view == "Last run" {
            let label = "Last run" + (macro.running && run != nil ? " (running)" : "")
            if let r = run { return (label, r.summary(now)) }
            let last = Stats.lastRun(Stats.load())
            return (label, last.isEmpty ? nil : Stats.total(last, 0, .infinity))
        }
        guard let (since, until) = Stats.span(view, custom: custom) else { return (view, nil) }
        let records = Stats.load() + (run.map { [$0.pending(now)] } ?? [])
        var label = view
        if view == "Custom" {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            label = "\(f.string(from: Date(timeIntervalSince1970: since))) to \(f.string(from: Date(timeIntervalSince1970: until - 1)))"
        }
        return (label, Stats.total(records, since, until))
    }

    @ViewBuilder private var content: some View {
        let (label, d) = current()
        Text(label).font(.system(size: 11)).foregroundStyle(Theme.Dim)
        if let d = d {
            let (tiles, sections) = Stats.layout(d)
            HStack(spacing: 6) {
                ForEach(tiles, id: \.0) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.1).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.Accent).lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(t.0).font(.system(size: 10)).foregroundStyle(Theme.Dim).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .glassCard(radius: 10)
                }
            }
            sectionGrid(sections)
                .padding(.top, 8)
            seenLists
        } else {
            Text("Press Start to begin a run.").font(.system(size: 12)).foregroundStyle(Theme.Text)
        }
    }

    /// Every biome seen while MMacro ran, with counts; the ones not seen yet, and the least seen.
    @ViewBuilder private var seenLists: some View {
        let (seen, notYet, least) = Stats.seenSummary()
        sectionGrid([
            Stats.Section(title: "Seen (all time)", rows: seen.isEmpty ? [("None", "")] : seen.map { ($0.0.pretty, Stats.number(Double($0.1))) },
                          wide: true),
            Stats.Section(title: "Not seen yet", rows: notYet.isEmpty ? [("None", "")] : notYet.map { ($0.pretty, "") }, wide: false),
            Stats.Section(title: "Seen least", rows: least.isEmpty ? [("None", "")] : least.map { ($0.0.pretty, Stats.number(Double($0.1))) },
                          wide: false),
        ])
        .padding(.top, 8)
    }

    /// Narrow sections two to a row; wide ones (biomes) across, in three columns.
    private func sectionGrid(_ sections: [Stats.Section]) -> some View {
        var lines = [[Stats.Section]]()
        for s in sections {
            if s.wide || lines.last.map({ $0.count == 2 || $0[0].wide }) ?? true {
                lines.append([s])
            } else {
                lines[lines.count - 1].append(s)
            }
        }
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(line, id: \.title) { s in section(s) }
                    if line.count == 1 && !line[0].wide { Spacer().frame(maxWidth: .infinity) }
                }
            }
        }
    }

    private func section(_ s: Stats.Section) -> some View {
        let per = s.wide ? 3 : 1
        let down = (s.rows.count + per - 1) / per
        return VStack(alignment: .leading, spacing: 3) {
            Text(s.title.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.Dim)
            HStack(alignment: .top, spacing: 18) {
                ForEach(0..<per, id: \.self) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(s.rows.dropFirst(k * down).prefix(down).enumerated()), id: \.offset) { _, row in
                            let zero = row.1 == "0" || row.1.isEmpty
                            HStack {
                                Text(row.0).font(.system(size: 12))
                                Spacer(minLength: 8)
                                Text(row.1).font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(zero ? Theme.Dim : Theme.Text)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
