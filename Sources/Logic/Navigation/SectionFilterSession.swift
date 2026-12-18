import Foundation

/// Ephemeral interaction state for one section control. SectionFilter owns the delivered text.
public struct SectionFilterSession: Sendable {
    public struct Delivery: Equatable, Sendable {
        public let scope: SectionScope
        public let generation: UInt64
    }
    public enum Event: Sendable {
        case update(scope: SectionScope, text: String, revision: UInt64)
        case activate, focused, blurred, clear, dismiss, submit
        case changed(String, typed: Bool, composing: Bool)
        case elapsed(Delivery)
    }
    public enum Effect: Equatable, Sendable {
        case cancel
        case schedule(Delivery, delay: Double)
        case deliver(Delivery, String)
        case focus
        case releaseFocus(restore: Bool)
    }
    public private(set) var scope: SectionScope?
    public private(set) var text = ""
    public private(set) var focused = false
    public var isOpen: Bool { focused || !text.isEmpty }
    private var generation: UInt64 = 0
    private var revision: UInt64 = 0
    private var pending: Delivery?
    private var modelText = ""
    /// Texts replaced by a delivery, which a redraw made before it may still carry.
    private var replaced: Set<String> = []
    public init() {}

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case let .update(scope, text, revision):
            let switched = self.scope != scope
            let reset = self.revision != revision
            if switched || reset {
                generation &+= 1
                pending = nil
                self.scope = scope
                self.revision = revision
                self.text = text
                modelText = text
                replaced = []
                focused = false
                return [.cancel, .releaseFocus(restore: false)]
            }
            // Sent before the last delivery: it would bring back what was just typed over or cleared.
            if text == modelText { replaced = [] } else if replaced.contains(text) { return [] }
            // An ordinary redraw may still carry the last delivered value, before the keystroke.
            if pending == nil && text != modelText { self.text = text }
            modelText = text
            return []
        case .activate:
            focused = true
            return [.focus]
        case .focused:
            focused = true
            return []
        case .blurred:
            focused = false
            return []
        case let .changed(value, typed, composing):
            text = value
            generation &+= 1
            pending = nil
            guard !composing else { return [.cancel] }
            return deliverOrSchedule(typed: typed)
        case .submit:
            generation &+= 1
            pending = nil
            return deliverOrSchedule(typed: false)
        case .clear, .dismiss:
            text = ""
            generation &+= 1
            pending = nil
            let dismiss = if case .dismiss = event { true } else { false }
            focused = !dismiss
            return deliverOrSchedule(typed: false) + (dismiss ? [.releaseFocus(restore: true)] : [.focus])
        case let .elapsed(token):
            guard token == pending, token.scope == scope, token.generation == generation else { return [] }
            pending = nil
            return [deliver(token)]
        }
    }

    private mutating func deliverOrSchedule(typed: Bool) -> [Effect] {
        guard let scope else { return [.cancel] }
        let token = Delivery(scope: scope, generation: generation)
        if let delay = PlayerHeaderRules.Search.filterDelay(text: text, typed: typed) {
            pending = token
            return [.cancel, .schedule(token, delay: delay)]
        }
        return [.cancel, deliver(token)]
    }

    private mutating func deliver(_ token: Delivery) -> Effect {
        if text != modelText { replaced.insert(modelText) }
        replaced.remove(text)
        modelText = text
        return .deliver(token, text)
    }
}
