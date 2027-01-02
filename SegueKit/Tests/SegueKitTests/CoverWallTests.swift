import Testing
@testable import SegueKit

@Suite struct CoverWallTests {
    private func albums(_ count: Int) -> [Track] { (0..<count).map { Track(id: Int64($0), key: "\($0)/1.mp3") } }
    private func grid(_ columns: Int, _ rows: Int) -> CoverWall.Grid {
        CoverWall.Grid(width: Double(columns) * 100, height: Double(rows) * 100, side: 100)
    }

    @Test(arguments: [(393.0, 700.0), (1032, 1376), (1376, 1032), (2560, 1440), (400, 90), (50, 900)])
    func coversTheWholeSpaceWithLittleToSpare(width: Double, height: Double) {
        let grid = CoverWall.Grid(width: width, height: height, side: 150)
        let (across, down) = (Double(grid.columns) * grid.side, Double(grid.rows) * grid.side)
        #expect(across >= width - 0.01 && down >= height - 0.01)
        #expect(across < width + grid.side && down < height + grid.side)
    }

    @Test func hasNoSquaresWithoutRoomOrAlbums() {
        #expect(CoverWall.Grid(width: 0, height: 10, side: 100).count == 0)
        var wall = CoverWall()
        wall.fill(grid(3, 3))
        wall.swap()
        #expect(wall.squares.isEmpty)
    }

    @Test(arguments: [12, 13, 40]) func neverShowsAnAlbumTwiceWhenThereAreEnough(count: Int) {
        var wall = CoverWall(albums: albums(count))
        wall.fill(grid(4, 3))
        for _ in 0..<200 {
            #expect(Set(wall.squares.map(\.key)).count == 12)
            // With one for each square, there is nothing to change to.
            if count > 12 { wall.swap() }
        }
    }

    @Test func changesOneSquareAtATimeAndGivesEveryAlbumATurn() {
        var wall = CoverWall(albums: albums(40))
        wall.fill(grid(4, 3))
        var seen = Set(wall.squares.map(\.key))
        for _ in 0..<60 {
            let before = wall.squares
            wall.swap()
            #expect(zip(before, wall.squares).filter { $0.key != $1.key }.count == 1)
            seen.formUnion(wall.squares.map(\.key))
        }
        #expect(seen.count == 40)
    }

    @Test func repeatsWhenThereAreTooFewButNotSideBySide() {
        var wall = CoverWall(albums: albums(10))
        wall.fill(grid(8, 6))
        #expect(wall.squares.count == 48 && Set(wall.squares.map(\.key)).count == 10)
        for _ in 0..<200 {
            for index in wall.squares.indices {
                if index % 8 < 7 { #expect(wall.squares[index].key != wall.squares[index + 1].key) }
                if index < 40 { #expect(wall.squares[index].key != wall.squares[index + 8].key) }
            }
            wall.swap()
        }
    }

    @Test(arguments: [1, 2]) func managesWithHardlyAny(count: Int) {
        var wall = CoverWall(albums: albums(count))
        wall.fill(grid(3, 3))
        for _ in 0..<20 { wall.swap() }
        #expect(wall.squares.count == 9)
    }

    @Test func leavesSomeAloneAndKeepsTheRestWhenResized() {
        var wall = CoverWall(albums: albums(40))
        wall.fill(grid(4, 3))
        let first = wall.squares
        for _ in 0..<50 { wall.swap(except: Set(1..<12)) }
        #expect(wall.squares.dropFirst().map(\.key) == first.dropFirst().map(\.key))
        wall.swap(except: Set(0..<12))
        let before = wall.squares.map(\.key)
        wall.fill(grid(5, 3))
        #expect(wall.squares.count == 15 && Array(wall.squares.map(\.key).prefix(12)) == before)
        wall.fill(grid(2, 2))
        #expect(wall.squares.map(\.key) == Array(before.prefix(4)))
    }
}
