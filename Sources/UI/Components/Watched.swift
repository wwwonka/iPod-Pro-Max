import AppLogic
import SwiftCrossUI

/// Lets a SwiftCrossUI view redraw when a Logic controller changes: `@State var box = Watched(controller, \.didChange)`.
/// Goes away with SwiftCrossUI; native views observe the signal directly.
final class Watched<Value>: SwiftCrossUI.ObservableObject {
    let value: Value
    let didChange = Publisher()
    private var observation: ChangeObservation?

    init(_ value: Value, _ signal: KeyPath<Value, ChangeSignal>) {
        self.value = value
        observation = value[keyPath: signal].observe { [weak self] in self?.didChange.send() }
    }
}
