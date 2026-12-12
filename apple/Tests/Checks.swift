import Foundation
import PDFKit

@main struct Checks {
    @MainActor static func main() async throws {
        for fps in [8, 12, 15, 20] {
            for degrees in [3.0, 8, 12, 25] {
                var d = Detector(.head, degrees)
                var i = 0
                func sample(_ x: Double?) -> Int {
                    defer { i += 1 }
                    return d.push(x, time: Double(i) / Double(fps))
                }
                for _ in 0..<12 { precondition(sample(4) == 0) }
                for sign in [1, 1, -1, -1, 1, -1] {
                    let angles = [0.5, 1, 1, 1, 0, 0]
                    let results = angles.map { sample(4 + $0 * Double(sign) * (degrees + 1)) }
                    precondition(results == [0, 0, sign, 0, 0, 0])
                }
                precondition(sample(24) == 0 && sample(24) == 0 && sample(4) == 0)
                precondition(sample(14) == 0 && sample(nil) == 0 && sample(14) == 0)
            }
            var palm = Detector(.palm, 8)
            var tick = 0
            for sign in [1, -1, -1, 1] {
                let motion = [-0.08, 0, 0.08, 0.16, 0.22, 0.12, 0, 0]
                let turns = motion.map { x in
                    tick += 1
                    return palm.push(0.5 + Double(sign) * x, time: Double(tick) / Double(fps))
                }.filter { $0 != 0 }
                precondition(turns == [sign])
            }
            var quiet = Detector(.head, 8)
            var hand = Detector(.palm, 8)
            for t in 0..<(600 * fps) {
                let time = Double(t) / Double(fps)
                precondition(quiet.push(t % 200 == 40 ? 10 : sin(time) * 3, time: time) == 0)
                precondition(hand.push(0.5 + cos(time) * 0.025, time: time) == 0)
            }
        }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let library = Library(root: root)
        let file = URL(fileURLWithPath: "tests/fixtures/reader-corpus.pdf")
        let original = try Data(contentsOf: file)
        await library.add([file, file])
        precondition(library.books.count == 1)
        var book = library.books[0]
        precondition(book.pages >= 100)
        book.page = 7
        book.bookmarks = [2, 7]
        library.save(book)
        let restored = Library(root: root)
        precondition(restored.books.first?.page == 7 && restored.books.first?.bookmarks == [2, 7])
        restored.remove(book)
        let after = try Data(contentsOf: file)
        precondition(after == original && Library(root: root).books.isEmpty)
        try FileManager.default.removeItem(at: root)
        print("Passed: tilt, swipe, noise, import, deduplication, restore, bookmarks, removal")
    }
}
