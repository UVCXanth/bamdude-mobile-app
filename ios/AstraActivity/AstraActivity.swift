import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AstraActivityBundle: WidgetBundle {
  var body: some Widget { FarmActivity() }
}

private let mint = Color(red: 0.40, green: 0.89, blue: 0.77)
private let violet = Color(red: 0.77, green: 0.68, blue: 1)
private let amber = Color(red: 1, green: 0.74, blue: 0.45)

private struct FarmActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FarmAttributes.self) { context in
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("BamDude", systemImage: "cube").foregroundStyle(mint)
          Spacer()
          TimeStamp(context: context)
        }
        .font(.subheadline.weight(.semibold))
        Counts(context: context)
      }
      .padding(16)
      .activityBackgroundTint(Color(red: 0.07, green: 0.08, blue: 0.11))
      .activitySystemActionForegroundColor(mint)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          ViewThatFits(in: .horizontal) {
            Label("BamDude", systemImage: "cube")
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
            Image(systemName: "cube")
              .accessibilityLabel("BamDude")
          }
          .foregroundStyle(mint)
        }
        DynamicIslandExpandedRegion(.trailing) {
          TimeStamp(context: context)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Counts(context: context).padding(.top, 4)
        }
      } compactLeading: {
        Signal(context: context)
      } compactTrailing: {
        if context.isStale {
          Text("—").foregroundStyle(amber)
        } else {
          Text("\(context.state.printing)").monospacedDigit()
            .accessibilityLabel(context.state.ukrainian == true ? "Друк \(context.state.printing)" : "Printing \(context.state.printing)")
        }
      } minimal: {
        Signal(context: context)
      }
      .keylineTint(context.isStale || context.state.attention > 0 ? amber : mint)
    }
  }
}

private struct Signal: View {
  let context: ActivityViewContext<FarmAttributes>

  var body: some View {
    if context.isStale {
      Image(systemName: "clock.badge.exclamationmark").foregroundStyle(amber)
        .accessibilityLabel(context.state.ukrainian == true ? "Застарілі дані" : "Stale data")
    } else if context.state.attention > 0 {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(amber)
        .accessibilityLabel(context.state.ukrainian == true ? "Увага \(context.state.attention)" : "Attention \(context.state.attention)")
    } else if context.state.ready > 0 {
      Image(systemName: "checkmark.circle.fill").foregroundStyle(violet)
        .accessibilityLabel(context.state.ukrainian == true ? "Готово \(context.state.ready)" : "Ready \(context.state.ready)")
    } else {
      Image(systemName: "cube.fill").foregroundStyle(mint)
        .accessibilityLabel(context.state.ukrainian == true ? "Друк \(context.state.printing)" : "Printing \(context.state.printing)")
    }
  }
}

private struct TimeStamp: View {
  let context: ActivityViewContext<FarmAttributes>

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "clock")
      Text(context.state.checkedAt, style: .time)
    }
    .font(.caption.weight(.medium))
    .foregroundStyle(context.isStale ? amber : Color.white.opacity(0.8))
    .accessibilityElement(children: .combine)
  }
}

private struct Counts: View {
  let context: ActivityViewContext<FarmAttributes>

  var body: some View {
    if context.isStale {
      Label(context.state.ukrainian == true ? "Дані застаріли. Відкрийте BamDude для оновлення." : "Data is stale. Open BamDude to refresh.",
            systemImage: "arrow.clockwise")
        .font(.subheadline).foregroundStyle(amber)
        .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      HStack(spacing: 6) {
        metric(context.state.ukrainian == true ? "Друк" : "Printing", context.state.printing, mint)
        metric(context.state.ukrainian == true ? "Готово" : "Ready", context.state.ready, violet)
        metric(context.state.ukrainian == true ? "Увага" : "Attention", context.state.attention, amber)
        metric(context.state.ukrainian == true ? "Офлайн" : "Offline", context.state.offline, .white)
      }
    }
  }

  private func metric(_ title: String, _ number: Int, _ tint: Color) -> some View {
    VStack(spacing: 3) {
      Text("\(number)").font(.title2.bold()).monospacedDigit().foregroundStyle(tint)
      Text(title).font(.caption).foregroundStyle(.white.opacity(0.86))
    }
    .lineLimit(1).minimumScaleFactor(0.7)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 5)
    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title) \(number)")
  }
}
