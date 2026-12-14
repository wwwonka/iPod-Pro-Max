extension PageStorage {
    public var warningText: String { warning.map { "⚠︎ " + $0 } ?? "" }
}

extension PageStorage.Legend {
    public var detailText: String? { detail.map { "(\($0))" } }
}
