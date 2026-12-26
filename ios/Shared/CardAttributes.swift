import ActivityKit
import Foundation

/// The one card on the phone. Its content comes sealed, so Apple carries it without reading it.
struct CardAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var box: Data

        init(box: Data) { self.box = box }
        var card: Card? { Mac.paired.flatMap { try? $0.seal.open(Card.self, from: box, .card) } }
    }
}
