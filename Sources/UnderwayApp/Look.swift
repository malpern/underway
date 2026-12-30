import SwiftUI
#if os(macOS)
import UnderwayCore
#endif

// Shared with the iPhone app.

/// Black and white while work goes on. Color only ever means something:
/// questions and approvals are amber, successes use a green tick.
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

/// A status label, never a button. Opening a row does not grant permission.
struct RequestBadge: View {
    let request: Work.Request
    var body: some View {
        Text(request.rawValue)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Tint.amber, in: .capsule)
            .fixedSize(horizontal: false, vertical: true)
    }
}
