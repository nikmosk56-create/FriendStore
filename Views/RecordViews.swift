import FriendStoreModels
import SwiftUI

extension RunRecord {
    var elapsedText: String {
        guard let value = durationMilliseconds else { return "—" }
        return formatMilliseconds(value)
    }
}

private func formatMilliseconds(_ value: Double) -> String {
    let milliseconds = value.formatted(.number.locale(Locale(identifier: "ru")).precision(.fractionLength(0...2)))
    return "\(milliseconds) мс"
}

private extension RunOutcome {
    var symbol: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .running: "clock"
        case .busy: "pause.circle"
        case .cancelled, .interrupted: "stop.circle"
        case .timedOut: "timer"
        case .failure: "exclamationmark.circle.fill"
        case .skipped: "forward.end"
        }
    }

    var color: Color {
        switch self {
        case .success: .green
        case .failure: .red
        case .timedOut, .interrupted: .orange
        case .running: .accentColor
        case .busy, .cancelled, .skipped: .secondary
        }
    }
}

struct OutcomeLabel: View {
    let outcome: RunOutcome

    var body: some View {
        Label {
            Text(outcome.title)
        } icon: {
            Image(systemName: outcome.symbol).foregroundStyle(outcome.color)
        }
        .font(.subheadline.weight(.medium))
    }
}

struct RecordRow: View {
    let record: RunRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.kind.title).font(.headline)
            OutcomeLabel(outcome: record.outcome)
            Text("\(record.startedAt, format: .dateTime.day().month().year().hour().minute().second()) · \(record.source.title)")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct RecordDetail: View {
    let record: RunRecord
    @Environment(DashboardModel.self) private var model

    var body: some View {
        let record = model.records.first(where: { $0.id == self.record.id }) ?? self.record
        List {
            Section(record.kind.title) {
                OutcomeLabel(outcome: record.outcome)
                Text(record.detail)
            }
            Section("Параметры запуска") {
                LabeledContent("Источник", value: record.source.title)
                LabeledContent("Начало") { Text(record.startedAt, format: .dateTime.day().month().year().hour().minute().second()) }
                if let end = record.finishedAt {
                    LabeledContent("Завершение") { Text(end, format: .dateTime.day().month().year().hour().minute().second()) }
                }
                LabeledContent("Длительность", value: record.elapsedText)
            }
            Section("Идентификатор") {
                Text(record.id.uuidString).font(.footnote.monospaced()).textSelection(.enabled)
            }
            if let stages = record.stages {
                Section("Этапы") {
                    ForEach(stages) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.stage.title).font(.headline)
                            OutcomeLabel(outcome: entry.result.outcome)
                            Text(entry.result.detail).font(.subheadline)
                            if let elapsed = entry.durationMilliseconds {
                                Text(formatMilliseconds(elapsed)).font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Запись")
        .navigationBarTitleDisplayMode(.inline)
    }
}
