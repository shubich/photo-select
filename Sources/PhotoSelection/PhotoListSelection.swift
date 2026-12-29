import Foundation

public struct PhotoListSelection {
    public enum GridDirection {
        case left, right, up, down
    }

    public private(set) var ids: Set<URL> = []
    public private(set) var preview: URL?
    private var gridRangeAnchor: URL?

    public init() {}

    public func photos(in visible: [Photo]) -> [Photo] {
        visible.filter { ids.contains($0.id) }
    }

    package func photos(forContextClick clicked: Photo, in visible: [Photo]) -> [Photo] {
        ids.contains(clicked.id) ? photos(in: visible) : [clicked]
    }

    public func nextUnreviewed(in visible: [Photo]) -> URL? {
        let start = visible.firstIndex { $0.id == preview }.map { $0 + 1 } ?? 0
        return visible.dropFirst(start).first { !$0.isReviewed }?.id
    }

    public mutating func select(_ id: URL?) {
        ids = id.map { [$0] } ?? []
        preview = id
        gridRangeAnchor = nil
    }

    public mutating func stepInGrid(_ direction: GridDirection, columns: Int, in visible: [URL]) {
        guard let current = preview, let index = visible.firstIndex(of: current) else {
            if let first = visible.first { select(first) }
            return
        }
        let offset: Int
        switch direction {
        case .left: offset = -1
        case .right: offset = 1
        case .up: offset = -columns
        case .down: offset = columns
        }
        let target = index + offset
        if visible.indices.contains(target) { select(visible[target]) }
    }

    public mutating func selectTile(_ id: URL, in visible: [URL], extendingRange: Bool, toggling: Bool) {
        guard let target = visible.firstIndex(of: id) else { return }
        let anchor = gridRangeAnchor ?? preview
        if extendingRange, let anchor, let start = visible.firstIndex(of: anchor) {
            let range = visible[min(start, target)...max(start, target)]
            ids = toggling ? ids.intersection(visible).union(range) : Set(range)
            preview = id
            gridRangeAnchor = anchor
        } else if toggling {
            var next = ids
            if next.remove(id) == nil { next.insert(id) }
            replace(with: next, in: visible)
        } else {
            select(id)
        }
    }

    public mutating func replace(with selection: Set<URL>, in visible: [URL]) {
        let next = selection.intersection(visible)
        guard next != ids else { return }
        gridRangeAnchor = nil
        let added = next.subtracting(ids)
        let origin = preview.flatMap { visible.firstIndex(of: $0) }
        if let origin, added.count > 1 {
            // A range selection adds several rows at once; preview its far endpoint.
            preview = visible.enumerated().filter { added.contains($0.element) }
                .max { abs($0.offset - origin) < abs($1.offset - origin) }?.element
        } else if let newlySelected = visible.first(where: added.contains) {
            preview = newlySelected
        } else if preview.map(next.contains) != true {
            preview = visible.first(where: next.contains)
        }
        ids = next
    }

    public mutating func reconcile(in visible: [URL], fallback index: Int? = nil) {
        ids.formIntersection(visible)
        if let gridRangeAnchor, !ids.contains(gridRangeAnchor) { self.gridRangeAnchor = nil }
        if let preview, ids.contains(preview) { return }
        preview = visible.first(where: ids.contains)
        if preview == nil, let index, !visible.isEmpty {
            select(visible[min(index, visible.count - 1)])
        }
    }

    public mutating func remap(_ replacements: [URL: URL]) {
        ids = Set(ids.map { replacements[$0] ?? $0 })
        preview = preview.map { replacements[$0] ?? $0 }
        gridRangeAnchor = gridRangeAnchor.map { replacements[$0] ?? $0 }
    }
}
