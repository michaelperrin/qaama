import AppKit
import LibraryKit
import SwiftUI

/// What keyword fields offer: the keywords in use, the hierarchy they sit in, and a way to file a
/// new keyword under another. Handed down by the app, so every field (the Info panels, the import
/// sheet) offers the same.
struct KeywordVocabulary {
    let tree: KeywordTreeStore
    let list: KeywordList
    let organizer: KeywordOrganizer

    init(_ catalog: LibraryCatalog) {
        tree = catalog.keywordTree
        list = catalog.keywords
        organizer = catalog.keywordOrganizer
    }
}

extension EnvironmentValues {
    @Entry var keywordVocabulary: KeywordVocabulary?
}

/// A field of keywords as tokens: each keyword in its own rounded box, picked among those already
/// in use as one types, or made by typing a new one and a comma or Return. The system's token field
/// (`NSTokenField`), as Mail's recipients and the Finder's tags are: SwiftUI has none.
///
/// It shows the leaves of the hierarchy (`KeywordTree.leaves(of:)`): a keyword that sits under
/// another shows its path in the completions, and in the menu of its token. Every token's menu
/// takes the keyword off: the system's token field has no close button. A new keyword loses
/// its separator (`KeywordName`) once its token is made; one in use, offered as a completion,
/// keeps it.
///
/// `reportsWhileTyping` tells the keywords at every change, a keyword being typed included, so
/// nothing is lost when a sheet's button is clicked without leaving the field. Off, only the tokens
/// made are told, for a field whose every change is written to photos.
struct KeywordTokenField: NSViewRepresentable {
    @Binding var keywords: [String]
    /// The keywords in use, offered as completions.
    var suggestions: [String] = []
    var tree = KeywordTree()
    var reportsWhileTyping = true
    var placeholder = "Add keywords"

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTokenField {
        let field = NSTokenField()
        field.tokenStyle = .rounded
        field.delegate = context.coordinator
        field.placeholderString = placeholder
        field.completionDelay = 0.1
        // Several lines when the keywords don't fit on one.
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.objectValue = keywords
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ field: NSTokenField, context: Context) {
        context.coordinator.parent = self
        // What the field reported itself is already in it, a keyword half typed included; anything
        // else came from outside (a keyword picked in the list next to it) and is shown at once.
        if keywords != context.coordinator.reported, Coordinator.keywords(in: field) != keywords {
            field.objectValue = keywords
            context.coordinator.reported = keywords
        }
    }

    /// As tall as its tokens take at the width offered.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTokenField, context _: Context) -> CGSize? {
        let width = proposal.width ?? 240
        guard width.isFinite, width > 0, let cell = field.cell else { return nil }
        let height = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10000)).height
        return CGSize(width: width, height: max(height, 22))
    }

    @MainActor
    final class Coordinator: NSObject, NSTokenFieldDelegate {
        var parent: KeywordTokenField
        /// What the field last told its owner.
        var reported: [String]
        weak var field: NSTokenField?
        /// The keywords the completions last offered, by what they showed: a path for a keyword
        /// under another, which its token shows as the keyword alone.
        private var completed: [String: String] = [:]

        init(_ parent: KeywordTokenField) {
            self.parent = parent
            reported = parent.keywords
        }

        /// The keywords that may keep the separator: those already given, and those in use.
        private var inUse: [String] {
            parent.keywords + parent.suggestions
        }

        /// The keywords of the field, each once, trimmed, in the order typed.
        static func keywords(in field: NSTokenField) -> [String] {
            cleaned((field.objectValue as? [Any] ?? []).compactMap { $0 as? String })
        }

        static func cleaned(_ keywords: [String]) -> [String] {
            var seen: Set<String> = []
            return keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTokenField else { return }
            if parent.reportsWhileTyping || !isTyping(in: field) {
                report(field)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTokenField else { return }
            report(field)
        }

        /// Whether a keyword is being typed: the field's editor holds text beside its tokens, each
        /// of which is one attachment character.
        private func isTyping(in field: NSTokenField) -> Bool {
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            return editor.string.contains { $0 != "\u{FFFC}" && !$0.isWhitespace }
        }

        private func report(_ field: NSTokenField) {
            let keywords = Self.cleaned(KeywordName.typed(Self.keywords(in: field), keeping: inUse))
            reported = keywords
            if keywords != parent.keywords {
                parent.keywords = keywords
            }
        }

        /// The keywords in use that hold what is typed, those that start with it first; none of
        /// those already in the field. A keyword under another shows its path. Nothing is selected:
        /// Return keeps what was typed.
        func tokenField(_ field: NSTokenField, completionsForSubstring substring: String, indexOfToken _: Int,
                        indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]?
        {
            selectedIndex?.pointee = -1
            let names = Self.completions(for: substring, among: parent.suggestions, excluding: Self.keywords(in: field))
            let tree = parent.tree
            completed = [:]
            return names.map { name in
                let shown = tree.parent(of: name) == nil ? name : Self.pathTitle(tree.path(of: name))
                completed[shown] = name
                return shown
            }
        }

        static func completions(for typed: String, among suggestions: [String], excluding present: [String]) -> [String] {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            let taken = Set(present.map { $0.lowercased() })
            let free = suggestions.filter { !taken.contains($0.lowercased()) }
            let starting = free.filter { $0.range(of: typed, options: options.union(.anchored)) != nil }
            let holding = free.filter { $0.range(of: typed, options: options) != nil && !starting.contains($0) }
            return Array((starting + holding).prefix(12))
        }

        static func pathTitle(_ path: [String]) -> String {
            path.joined(separator: " › ")
        }

        /// A keyword picked by its path is the keyword alone; one already in the field isn't added again.
        func tokenField(_ field: NSTokenField, shouldAdd tokens: [Any], at _: Int) -> [Any] {
            let present = Set(Self.keywords(in: field).map { $0.lowercased() })
            var seen: Set<String> = []
            let names = tokens.compactMap { $0 as? String }.map { completed[$0] ?? $0 }
            let added = KeywordName.typed(names, keeping: inUse)
                .filter { seen.insert($0.lowercased()).inserted }
                // The token being added is already counted in the field's value once: only a second one is a repeat.
                .filter { keyword in present.contains(keyword.lowercased()) ? Self.keywords(in: field).filter { $0.lowercased() == keyword.lowercased() }.count <= 1 : true }
            if !parent.reportsWhileTyping {
                // The token is in the field's value once this returns.
                Task { @MainActor [weak self, weak field] in
                    if let field {
                        self?.report(field)
                    }
                }
            }
            return added
        }

        /// Every token has a menu, opened from the arrow the token shows under the pointer: a way to
        /// take the keyword off, and the path of a keyword under another.
        func tokenField(_: NSTokenField, hasMenuForRepresentedObject representedObject: Any) -> Bool {
            representedObject is String
        }

        func tokenField(_: NSTokenField, menuForRepresentedObject representedObject: Any) -> NSMenu? {
            guard let keyword = representedObject as? String else { return nil }
            let menu = NSMenu()
            if parent.tree.parent(of: keyword) != nil {
                let path = NSMenuItem(title: Self.pathTitle(parent.tree.path(of: keyword)), action: nil, keyEquivalent: "")
                path.isEnabled = false
                menu.addItem(path)
                menu.addItem(.separator())
            }
            let remove = NSMenuItem(title: "Remove “\(keyword)”", action: #selector(remove(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = keyword
            menu.addItem(remove)
            return menu
        }

        @objc private func remove(_ item: NSMenuItem) {
            guard let keyword = item.representedObject as? String, let field else { return }
            field.objectValue = Self.keywords(in: field).filter { $0 != keyword }
            report(field)
        }
    }
}

/// Keywords to give photos: the token field, and next to it a button that shows every keyword in
/// use as their hierarchy, to tick without typing. `keywords` are the leaves
/// (`KeywordTree.leaves(of:)`): the owner gives photos the keywords above them too.
struct KeywordsEditor: View {
    @Binding var keywords: [String]
    /// Keywords to offer besides those of the vocabulary: all of them where there is none (previews).
    var known: [String] = []
    var reportsWhileTyping = true

    @Environment(\.keywordVocabulary) private var vocabulary
    @State private var isBrowsing = false

    var body: some View {
        let tree = vocabulary?.tree.tree ?? KeywordTree()
        let suggestions = suggestions(tree)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            KeywordTokenField(keywords: $keywords, suggestions: suggestions, tree: tree, reportsWhileTyping: reportsWhileTyping)
            Button("Choose Keywords", systemImage: "tag") { isBrowsing = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Pick among the keywords in use, or add one where it belongs")
                .popover(isPresented: $isBrowsing, arrowEdge: .bottom) {
                    KeywordBrowser(keywords: $keywords, tree: tree, known: Set(suggestions), file: vocabulary.map { vocabulary in
                        { keyword, parent, undoManager in
                            // A keyword that can't go there is given at the top.
                            _ = try? await vocabulary.organizer.add(keyword, under: parent, undoManager: undoManager)
                        }
                    })
                }
        }
        .task { vocabulary?.list.start() }
    }

    private func suggestions(_ tree: KeywordTree) -> [String] {
        var names = Set(known).union(vocabulary?.list.keywords ?? [])
        for (child, parent) in tree.parents {
            names.insert(child)
            names.insert(parent)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Every keyword in use as their hierarchy, each with a box to tick: ticked, the photos are given
/// it (and the keywords above it, which show ticked and dimmed). The field above narrows them down,
/// and adds what it holds when no keyword is called so: under the keyword selected in the list,
/// or at the top.
struct KeywordBrowser: View {
    @Binding var keywords: [String]
    let tree: KeywordTree
    let known: Set<String>
    /// Files a new keyword under another; nil where there is no hierarchy to file it in.
    var file: ((_ keyword: String, _ parent: String, _ undoManager: UndoManager?) async -> Void)?

    @State private var filter = ""
    @State private var selected: String?
    /// The keywords open in the list: to begin with, those above the keywords given.
    @State private var expanded: Set<String> = []
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter", text: $filter, prompt: Text(file == nil ? "Filter or add a keyword" : "Filter, or add a keyword inside the one selected"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            List(selection: $selected) {
                if typed.isEmpty {
                    KeywordOutlineRows(nodes: tree.outline(known: known), expanded: $expanded) { row($0) }
                } else {
                    ForEach(found, id: \.self) { name in
                        row(name, showsPath: true)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(height: 260)
            .overlay {
                if !typed.isEmpty, found.isEmpty {
                    Text("No Keyword Found").foregroundStyle(.secondary)
                }
            }
            if let new = newKeyword {
                Button(addTitle(new), systemImage: "plus", action: { add(new) })
                    .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(width: 320)
        .onAppear {
            expanded = Set(keywords.flatMap(tree.ancestors(of:)))
        }
    }

    /// The row of a keyword: its box, ticked when it is given, ticked and dimmed when a keyword below
    /// it is.
    private func row(_ name: String, showsPath: Bool = false) -> some View {
        let isImplied = !keywords.contains(name) && implied.contains(name)
        return Toggle(isOn: Binding(get: { keywords.contains(name) || isImplied }, set: { isOn in
            if isOn {
                keywords.append(name)
            } else {
                keywords.removeAll { $0 == name }
            }
        })) {
            if showsPath, tree.parent(of: name) != nil {
                let path = Text(KeywordTokenField.Coordinator.pathTitle(tree.ancestors(of: name).reversed())).foregroundStyle(.secondary)
                Text("\(name)  \(path)")
            } else {
                Text(name)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(isImplied)
        .help(isImplied ? "Given with a keyword below it" : "")
        .tag(name)
    }

    /// The keywords above those given, which the photos hold with them.
    private var implied: Set<String> {
        Set(keywords.flatMap(tree.ancestors(of:)))
    }

    private var typed: String {
        filter.trimmingCharacters(in: .whitespaces)
    }

    /// The keywords holding what is typed, the closest names first.
    private var found: [String] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return known.filter { $0.range(of: typed, options: options) != nil }
            .sorted { lhs, rhs in
                let lhsStarts = lhs.range(of: typed, options: options.union(.anchored)) != nil
                let rhsStarts = rhs.range(of: typed, options: options.union(.anchored)) != nil
                return lhsStarts != rhsStarts ? lhsStarts : lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
    }

    /// What is typed, as a keyword to add: nil when a keyword is called so already.
    private var newKeyword: String? {
        guard let name = KeywordName.cleaned(typed) else { return nil }
        return known.contains { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } ? nil : name
    }

    /// The keyword a new one goes inside: the one selected, when there is a hierarchy to file it in.
    private var parentForNew: String? {
        file == nil ? nil : selected
    }

    private func addTitle(_ name: String) -> String {
        parentForNew.map { "Add “\(name)” inside “\($0)”" } ?? "Add “\(name)”"
    }

    /// Return gives what is typed: the keyword called so, else a new one.
    private func submit() {
        if let new = newKeyword {
            add(new)
        } else if let match = found.first(where: { $0.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }),
                  !keywords.contains(match)
        {
            keywords.append(match)
            filter = ""
        }
    }

    /// Files the new keyword first, so the photos given it take its parents.
    private func add(_ name: String) {
        let parent = parentForNew
        filter = ""
        Task {
            if let parent, let file {
                await file(name, parent, undoManager)
                expanded.formUnion(tree.path(of: parent))
            }
            if !keywords.contains(name) {
                keywords.append(name)
            }
        }
    }
}

/// The rows of a hierarchy of keywords, each with the keywords under it, open as `expanded` says.
private struct KeywordOutlineRows<Row: View>: View {
    let nodes: [KeywordNode]
    @Binding var expanded: Set<String>
    let row: (String) -> Row

    var body: some View {
        ForEach(nodes) { node in
            if node.children.isEmpty {
                row(node.name)
            } else {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(node.name) }, set: { isOpen in
                    if isOpen {
                        expanded.insert(node.name)
                    } else {
                        expanded.remove(node.name)
                    }
                })) {
                    KeywordOutlineRows(nodes: node.children, expanded: $expanded, row: row)
                } label: {
                    row(node.name)
                }
            }
        }
    }
}

/// Lays tags out one after the other, going to the next line when the width is used up.
struct TagFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let frames = frames(in: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? (frames.map(\.maxX).max() ?? 0), height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

#Preview("Browser") {
    @Previewable @State var keywords = ["Burano"]
    KeywordBrowser(keywords: $keywords, tree: KeywordTree(parents: ["Burano": "Venice", "Murano": "Venice", "Venice": "Italy"]),
                   known: ["Burano", "family", "long exposure", "Murano", "night", "November", "Venice", "Vienna"])
}

#Preview {
    @Previewable @State var keywords = ["Venice", "night"]
    KeywordTokenField(keywords: $keywords, suggestions: ["Venice", "Vienna", "night", "family"])
        .frame(width: 300)
        .padding()
}
