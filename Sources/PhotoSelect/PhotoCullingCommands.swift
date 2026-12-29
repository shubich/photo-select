import SwiftUI

struct PhotoCullingActions {
    var toggleKeep: (() -> Void)?
    var rate: ((Int?) -> Void)?
    var nextUnreviewed: (() -> Void)?
}

private struct PhotoCullingActionsKey: FocusedValueKey {
    typealias Value = PhotoCullingActions
}

extension FocusedValues {
    var photoCullingActions: PhotoCullingActions? {
        get { self[PhotoCullingActionsKey.self] }
        set { self[PhotoCullingActionsKey.self] = newValue }
    }
}

struct PhotoCullingCommands: Commands {
    @FocusedValue(\.photoCullingActions) private var actions

    var body: some Commands {
        CommandMenu("Отбор") {
            Button("Поставить или снять «Оставить»") { actions?.toggleKeep?() }
                .disabled(actions?.toggleKeep == nil)
            Menu("Оценка") {
                ForEach(PhotoShortcut.ratings, id: \.self) { rating in
                    Button("\(rating) ★") { actions?.rate?(rating) }
                }
                Divider()
                Button("Снять оценку") { actions?.rate?(nil) }
            }
            .disabled(actions?.rate == nil)
            Divider()
            Button("Следующий непросмотренный") { actions?.nextUnreviewed?() }
                .disabled(actions?.nextUnreviewed == nil)
        }
    }
}
