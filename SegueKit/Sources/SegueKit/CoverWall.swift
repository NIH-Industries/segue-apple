import Foundation

/// Which album is in each square of a wall of covers, and which comes next.
/// None is there twice, unless there are too few to go round.
public struct CoverWall: Sendable {
    /// Squares big enough to cover the whole of a space, with as little as possible over the edges.
    public struct Grid: Equatable, Sendable {
        public let columns: Int
        public let rows: Int
        public let side: Double
        public var count: Int { columns * rows }

        public init(width: Double, height: Double, side wanted: Double) {
            guard width > 0, height > 0, wanted > 0 else { (columns, rows, side) = (0, 0, 0); return }
            // Anything near enough to the size wanted will do.
            let fewest = max(1, Int((width / (wanted * 1.25)).rounded(.up)))
            let most = max(fewest, Int(width / (wanted * 0.8)))
            let choices = (fewest...most).map { columns in
                let rows = max(1, Int((height * Double(columns) / width).rounded()))
                return (columns, rows, max(width / Double(columns), height / Double(rows)))
            }
            func spilt(_ choice: (Int, Int, Double)) -> Double { Double(choice.0 * choice.1) * choice.2 * choice.2 }
            (columns, rows, side) = choices.min { spilt($0) < spilt($1) }!
        }
    }

    public private(set) var squares: [Track] = []
    private let albums: [Track]
    private var columns = 1
    /// Shuffled, and dealt from until it runs out, so every album has its turn.
    private var deck: [Track] = []

    /// Takes one track from each album.
    public init(albums: [Track] = []) { self.albums = albums }

    public var isEmpty: Bool { albums.isEmpty }

    /// Leaves the squares there already as they are.
    public mutating func fill(_ grid: Grid) {
        columns = max(grid.columns, 1)
        guard !albums.isEmpty else { return }
        squares = Array(squares.prefix(grid.count))
        while squares.count < grid.count { squares.append(deal(for: squares.count)) }
    }

    /// Puts another album in one of the squares, other than those that are to be left alone.
    public mutating func swap(except kept: Set<Int> = []) {
        guard albums.count > 1, let index = squares.indices.filter({ !kept.contains($0) }).randomElement() else { return }
        squares[index] = deal(for: index)
    }

    private mutating func deal(for index: Int) -> Track {
        let showing = Set(squares.map(\.key))
        if albums.contains(where: { !showing.contains($0.key) }) { return deal { !showing.contains($0.key) } }
        // All of them are there, so at least not the same one again or next to itself.
        var near = [index, index - columns, index + columns]
        if index % columns > 0 { near.append(index - 1) }
        if (index + 1) % columns > 0 { near.append(index + 1) }
        let avoided = Set(near.filter(squares.indices.contains).map { squares[$0].key })
        let current = squares.indices.contains(index) ? squares[index].key : nil
        if albums.contains(where: { !avoided.contains($0.key) }) { return deal { !avoided.contains($0.key) } }
        return deal { $0.key != current }
    }

    private mutating func deal(where suits: (Track) -> Bool) -> Track {
        if !deck.contains(where: suits) { deck = albums.shuffled() }
        return deck.remove(at: deck.firstIndex(where: suits) ?? 0)
    }
}
