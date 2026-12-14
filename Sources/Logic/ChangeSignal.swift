/// How a controller says it changed, without knowing who shows it. Observers run at once, in the
/// caller's context; whoever observes keeps the returned token, and letting it go stops observing.
public final class ChangeSignal {
    private var nextID = 0
    private var observers: [Int: () -> Void] = [:]

    public init() {}

    public func send() {
        for observer in observers.values { observer() }
    }

    public func observe(_ action: @escaping () -> Void) -> ChangeObservation {
        let id = nextID
        nextID += 1
        observers[id] = action
        return ChangeObservation { [weak self] in self?.observers[id] = nil }
    }
}

public final class ChangeObservation {
    private var stop: (() -> Void)?

    init(stop: @escaping () -> Void) { self.stop = stop }
    deinit { cancel() }

    public func cancel() {
        stop?()
        stop = nil
    }
}
