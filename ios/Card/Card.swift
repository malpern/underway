import ActivityKit
import SwiftUI
import WidgetKit

@main struct UnderwayCards: WidgetBundle { var body: some Widget { UnderwayCard() } }

struct UnderwayCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CardAttributes.self) { context in
            VStack(alignment: .leading) { Text(context.state.title).font(.headline); Text(context.state.line).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
                .foregroundStyle(.white).activityBackgroundTint(.black)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.title) }
            } compactLeading: { Image(systemName: "circle.dashed") } compactTrailing: {
                Text("\(context.state.step + 1) of \(context.state.steps.count)")
            } minimal: { Image(systemName: "circle.dashed") }
        }
    }
}
