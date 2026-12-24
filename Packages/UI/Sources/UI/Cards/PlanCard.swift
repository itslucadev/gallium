import Core
import Session
import SwiftUI

/// What Gallium is going to do. Each step is crossed out as soon as it is done.
struct PlanCard: View {
    let plan: TaskPlan
    /// Gallium is working on it right now.
    let isRunning: Bool
    let close: () -> Void

    var body: some View {
        let done = plan.steps.count(where: \.isDone)
        let current = isRunning ? plan.steps.firstIndex { !$0.isDone } : nil
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(spacing: Space.small) {
                Text(ui: "plan.title").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(ui: "plan.progress \(done) \(plan.steps.count)")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer(minLength: Space.small)
                SymbolButton(symbol: "xmark", label: .ui("card.close"), size: 26, action: close)
                    .accessibilityIdentifier("plan.close")
            }
            .padding(.leading, Space.large)
            .padding(.trailing, 10)
            .padding(.top, 10)
            FittingScrollView(maxHeight: CardMetrics.maxTextHeight) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                        PlanRow(step: step, isCurrent: index == current)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.large)
                .padding(.bottom, Space.large)
            }
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan")
    }
}

private struct PlanRow: View {
    let step: PlanStep
    let isCurrent: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: step.isDone ? "checkmark.circle.fill" : isCurrent ? "circle.dotted.circle" : "circle")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(step.isDone || isCurrent ? AnyShapeStyle(Color.amberInk) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(verbatim: step.text)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(step.isDone ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .textRenderer(CrossingOut(progress: step.isDone ? 1 : 0))
        }
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.45), value: step.isDone)
        .animation(.touch, value: isCurrent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: step.text))
        .accessibilityValue(Text(ui: step.isDone ? "plan.done" : isCurrent ? "plan.now" : "plan.open"))
    }
}

/// Draws a line through the text, from the first word to the last, also over several lines.
private struct CrossingOut: TextRenderer {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
        guard progress > 0 else { return }
        let lines = layout.map(\.typographicBounds)
        var left = lines.reduce(0) { $0 + $1.width } * progress
        for line in lines where left > 0 {
            let y = line.origin.y - line.ascent * 0.32
            var path = Path()
            path.move(to: CGPoint(x: line.origin.x, y: y))
            path.addLine(to: CGPoint(x: line.origin.x + min(line.width, left), y: y))
            context.stroke(path, with: .style(.secondary), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            left -= line.width
        }
    }
}
