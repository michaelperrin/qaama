import Foundation

/// How the sidebar and the album menus order what a folder of albums holds, or the top level. Only
/// how it shows: the order Photos keeps, which albums are moved into, is left as it is.
public nonisolated enum PhotosAlbumOrder: String, CaseIterable, Sendable {
    /// By title, as the Finder sorts names; folders among the albums.
    case name
    /// The last modified first.
    case dateModified
    /// The order Photos keeps, which the user makes by moving albums.
    case custom
}

/// The orders chosen, one for each folder of albums and one for the top level (nil), kept in the
/// preferences. A folder nothing was chosen for shows the custom order, and isn't kept.
nonisolated struct PhotosAlbumOrders: Equatable {
    static let key = "PhotosAlbumOrders"
    /// What stands for the top level among the identifiers of folders.
    private static let topLevel = ""

    private var chosen: [String: PhotosAlbumOrder] = [:]

    init() {}

    init(defaults: UserDefaults) {
        let saved = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        chosen = saved.compactMapValues(PhotosAlbumOrder.init)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(chosen.mapValues(\.rawValue), forKey: Self.key)
    }

    subscript(folderID: String?) -> PhotosAlbumOrder {
        get { chosen[folderID ?? Self.topLevel] ?? .custom }
        set { chosen[folderID ?? Self.topLevel] = newValue == .custom ? nil : newValue }
    }

    /// `nodes`, which `folderID` holds in the order of Photos, each level in the order chosen for it.
    /// `modified` gives the date each album and folder was last modified; one without a date goes
    /// last, and equals stay in the order of Photos.
    func sorted(_ nodes: [PhotosAlbumNode], in folderID: String? = nil, modified: [String: Date]) -> [PhotosAlbumNode] {
        let nodes = nodes.map { node in
            guard case let .folder(id, title, children) = node else { return node }
            return .folder(id: id, title: title, children: sorted(children, in: id, modified: modified))
        }
        switch self[folderID] {
        case .custom:
            return nodes
        case .name:
            return Self.sorted(nodes) { $0.title.localizedStandardCompare($1.title) }
        case .dateModified:
            return Self.sorted(nodes) { lhs, rhs in
                (modified[rhs.id] ?? .distantPast).compare(modified[lhs.id] ?? .distantPast)
            }
        }
    }

    /// A stable sort, which the standard library doesn't promise.
    private static func sorted(_ nodes: [PhotosAlbumNode], by compare: (PhotosAlbumNode, PhotosAlbumNode) -> ComparisonResult) -> [PhotosAlbumNode] {
        nodes.enumerated().sorted { lhs, rhs in
            let order = compare(lhs.element, rhs.element)
            return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
        }.map(\.element)
    }
}
