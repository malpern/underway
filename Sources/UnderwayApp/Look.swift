import SwiftUI

// Shared with the iPhone app.

/// Black and white while work goes on. Color only ever means something:
/// amber needs the person, green is ready.
enum Tint {
    static let amber = Color(red: 1, green: 0.70, blue: 0.25)
    static let green = Color(red: 0.30, green: 0.84, blue: 0.53)
}

/// One part of the ring.
struct Arc: Shape {
    let index: Int, count: Int
    var isOpenEnded = false
    func path(in rect: CGRect) -> Path {
        let slice = 360 / Double(count)
        let gap = isOpenEnded ? 0 : count == 1 ? 0 : min(16, slice * 0.24)
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                    startAngle: .degrees(Double(index) * slice + gap - 90), endAngle: .degrees(Double(index + 1) * slice - gap - 90), clockwise: false)
        return path
    }
}
