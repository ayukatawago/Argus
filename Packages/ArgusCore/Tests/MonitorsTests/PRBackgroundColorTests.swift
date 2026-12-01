import Foundation
import Testing

@testable import Monitors

struct PRBackgroundColorTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pr-colors-\(UUID().uuidString).json")
    }

    @Test func roundTrips() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        PRBackgroundColorFile.save([1: .red, 22: .blue], to: url)
        #expect(PRBackgroundColorFile.load(from: url) == [1: .red, 22: .blue])
    }

    @Test func missingFileIsEmpty() {
        #expect(PRBackgroundColorFile.load(from: tempURL()).isEmpty)
    }

    @Test func prunesAbsentIDs() {
        #expect(PRBackgroundColorFile.pruned([1: .red, 2: .green], keeping: [2]) == [2: .green])
    }
}
