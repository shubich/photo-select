import PhotoSelection
import SwiftUI

struct SimilarSearchSheet: View {
    let search: SimilarPhotoSearch
    let onReview: (MatchResult) -> Void
    let onClose: () -> Void
    @AppStorage("similarSearch.strictness") private var strictness: SimilarSearchOptions.Strictness = .balanced
    @AppStorage("similarSearch.captureWindow") private var captureWindow: SimilarSearchOptions.CaptureWindow = .unlimited
    @State private var preview: Preview?

    private struct Preview {
        let options: SimilarSearchOptions
        let outcome: Result<MatchResult, Error>
    }

    var body: some View {
        let options = SimilarSearchOptions(strictness: strictness, captureWindow: captureWindow)
        let outcome = preview?.options == options ? preview?.outcome : nil
        VStack(alignment: .leading, spacing: 12) {
            Text("Похожие снимки").font(.title2.bold())
            Picker("Строгость", selection: $strictness) {
                Text("Строгая").tag(SimilarSearchOptions.Strictness.strict)
                Text("Обычная").tag(SimilarSearchOptions.Strictness.balanced)
                Text("Мягкая").tag(SimilarSearchOptions.Strictness.loose)
            }
            .pickerStyle(.segmented)
            Text(strictnessDescription)
                .foregroundStyle(.secondary)
            Picker("Максимальный разрыв по времени съёмки", selection: $captureWindow) {
                Text("Без ограничения").tag(SimilarSearchOptions.CaptureWindow.unlimited)
                Text("1 минута").tag(SimilarSearchOptions.CaptureWindow.oneMinute)
                Text("10 минут").tag(SimilarSearchOptions.CaptureWindow.tenMinutes)
                Text("1 час").tag(SimilarSearchOptions.CaptureWindow.oneHour)
            }
            Text("При ограничении снимки без даты съёмки не участвуют. Разрыв считается между первым и последним кадром каждой группы.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            previewContent(outcome)
            HStack {
                Spacer()
                Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
                if case .success(let result) = outcome, !result.groups.isEmpty || !result.failures.isEmpty {
                    Button("Просмотреть результаты") { onReview(result) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .task(id: options) { await refresh(options) }
    }

    @ViewBuilder private func previewContent(_ outcome: Result<MatchResult, Error>?) -> some View {
        switch outcome {
        case .none:
            ProgressView("Пересчитываем группы…")
        case .failure(let error):
            Text("Не удалось пересчитать группы: \(error.localizedDescription)").foregroundStyle(.red)
        case .success(let result):
            if let firstGroup = result.groups.first {
                let count = result.groups.reduce(0) { $0 + $1.photos.count }
                Text("Групп: \(result.groups.count) · снимков в группах: \(count)")
                Text("Первая группа · снимков: \(firstGroup.photos.count)")
                    .foregroundStyle(.secondary)
                HStack {
                    ForEach(firstGroup.photos.prefix(4)) { photo in
                        VStack(spacing: 4) {
                            PhotoThumbnail(url: photo.url, width: 80, height: 56, quarterTurns: photo.previewQuarterTurns)
                            Text(photo.name).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(width: 80)
                        .help(photo.name)
                    }
                    if firstGroup.photos.count > 4 { Text("+\(firstGroup.photos.count - 4)").monospacedDigit() }
                }
            } else {
                Text("При этих настройках совпадений нет.").foregroundStyle(.secondary)
            }
            if !result.failures.isEmpty {
                Text("Не удалось проверить снимки: \(result.failures.count)").foregroundStyle(.secondary)
            }
        }
    }

    private var strictnessDescription: String {
        switch strictness {
        case .strict: return "Только самые близкие по изображению кадры."
        case .balanced: return "Обычный порог: допускает небольшие отличия между кадрами."
        case .loose: return "Допускает больше отличий и может включить в группы менее похожие кадры."
        }
    }

    @MainActor private func refresh(_ options: SimilarSearchOptions) async {
        do {
            let result = try await search.matches(for: options)
            try Task.checkCancellation()
            preview = Preview(options: options, outcome: .success(result))
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            preview = Preview(options: options, outcome: .failure(error))
        }
    }
}
