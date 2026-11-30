import FriendStoreModels
import SwiftUI

struct HomeView: View {
    @Environment(DashboardModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Контрольная операция").font(.title2.bold())
                        Text("Проверяет обработку данных на устройстве. Этот же тест доступен в «Командах».")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await model.run(.control) }
                    } label: {
                        Label(model.activeKind == .control ? "Выполняется…" : "Запустить тест", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.activeKind != nil)
                }
                .padding(20)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 24))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Последний запуск").font(.title3.bold())
                    if let error = model.journalError {
                        Label(error, systemImage: "exclamationmark.triangle")
                    } else if let latest = model.records.first {
                        NavigationLink {
                            RecordDetail(record: latest)
                        } label: {
                            HStack {
                                RecordRow(record: latest)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                        LabeledContent("Длительность") {
                            Text(latest.elapsedText)
                                .font(.custom("IBMPlexMono-Medium", size: 17, relativeTo: .body))
                        }
                    } else {
                        Text("Запустите тест, чтобы увидеть первый результат.").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Главная")
        .refreshable { await model.refresh() }
    }
}
