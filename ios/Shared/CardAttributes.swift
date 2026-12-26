import ActivityKit
import Foundation

/// The one card on the phone. It carries the work that matters most and how much else is going on.
struct CardAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var line: String
        var steps: [String]
        var step: Int
        var state: String
        var others: Int
    }
}
