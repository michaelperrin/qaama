/// The places a window showed one after the other, to go back to them and forward again, as the
/// Finder's Back and Forward do.
///
/// Every move made by other means than going back or forward is one more step back, and drops
/// what was ahead. A place reached through a link (`visit`) also keeps how the one before was
/// left, to put it back as it was; a link may lead to the place it is in, shown another way (its
/// filters lifted), and is then a step like any other. A place that is gone by the time it is come back to (an album
/// deleted, a card unplugged) is stepped over.
public nonisolated struct VisitHistory<Location: Hashable, Place> {
    private struct Stop {
        let location: Location
        var place: Place?
    }

    /// How many steps back are kept.
    static var limit: Int {
        50
    }

    private var behind: [Stop] = []
    private var ahead: [Stop] = []
    /// Where going back or forward leads, until the window tells it got there (`moved`).
    private var expected: Location?

    public init() {}

    /// Tells that the window went from `origin` to `destination`. Unless the history led there
    /// itself, `origin` becomes the step back and nothing is ahead any more.
    public mutating func moved(from origin: Location, to destination: Location) {
        defer { expected = nil }
        guard expected != destination else { return }
        leave(origin, as: nil)
    }

    /// Notes that `destination` is being shown from `origin`, which was left as `place` describes.
    public mutating func visit(_ destination: Location, from origin: Location, leaving place: Place) {
        leave(origin, as: place)
        // Shown another way, the same place is no move the window will tell of.
        expected = destination == origin ? nil : destination
    }

    private mutating func leave(_ origin: Location, as place: Place?) {
        behind.append(Stop(location: origin, place: place))
        behind.removeFirst(max(behind.count - Self.limit, 0))
        ahead.removeAll()
    }

    /// Where going back from `current` leads, among the places `isThere` still holds; nil when
    /// there is none.
    public func previous(from current: Location, where isThere: (Location) -> Bool) -> Location? {
        behind.last { leads($0, from: current) && isThere($0.location) }?.location
    }

    /// Where going forward from `current` leads; nil when nothing is ahead.
    public func next(from current: Location, where isThere: (Location) -> Bool) -> Location? {
        ahead.last { leads($0, from: current) && isThere($0.location) }?.location
    }

    /// The place the window is at is a step only when it was left through a link: there is then a
    /// way to show it that isn't what is on screen.
    private func leads(_ stop: Stop, from current: Location) -> Bool {
        stop.location != current || stop.place != nil
    }

    /// Leaves `current` for the place before it, and tells how that place was left when it was
    /// left through a link. `current` is then the step forward, put back as `place` describes when
    /// that same link led to it.
    public mutating func goBack(from current: Location, leaving place: Place? = nil, where isThere: (Location) -> Bool) -> (location: Location, place: Place?)? {
        step(from: current, as: place, taking: \.behind, leaving: \.ahead, where: isThere)
    }

    /// Goes again to the place `current` was come back from.
    public mutating func goForward(from current: Location, leaving place: Place? = nil, where isThere: (Location) -> Bool) -> (location: Location, place: Place?)? {
        step(from: current, as: place, taking: \.ahead, leaving: \.behind, where: isThere)
    }

    private mutating func step(from current: Location, as place: Place?, taking: WritableKeyPath<Self, [Stop]>, leaving: WritableKeyPath<Self, [Stop]>,
                               where isThere: (Location) -> Bool) -> (location: Location, place: Place?)?
    {
        while let stop = self[keyPath: taking].popLast() {
            guard leads(stop, from: current), isThere(stop.location) else { continue }
            self[keyPath: leaving].append(Stop(location: current, place: stop.place == nil ? nil : place))
            expected = stop.location == current ? nil : stop.location
            return (stop.location, stop.place)
        }
        return nil
    }
}
