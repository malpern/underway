import ActivityKit
import Foundation

/// The one card on the phone. Its content comes sealed, so Apple carries it without reading it.
struct CardAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var box: Data
        var card: Card? { CardKey.seal.flatMap { try? $0.open(Card.self, from: box) } }
    }
}
