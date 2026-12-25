import AppKit
import DataLabCore
import SwiftUI

/// The two moving bars of the output meter. Plain layers that the model moves directly, because laying out a SwiftUI view
/// 30 times a second takes many times the power.
struct LevelBars: NSViewRepresentable {
    let model: Model
    /// The bars side by side and rising, or else on two lines and going right.
    let upright: Bool
    /// Read where the bars are made, so a new theme draws them again in its colors.
    var theme = Look.shared.theme

    final class Bars: NSView {
        var upright = true
        private var fills: [CAGradientLayer] = [], covers: [CALayer] = []
        private var shown = [silenceFloor, silenceFloor], drawn = [-1.0, -1.0]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for _ in 0..<2 {
                let fill = CAGradientLayer(), cover = CALayer()
                fills.append(fill); covers.append(cover)
                layer?.addSublayer(fill); fill.addSublayer(cover)
            }
            setAccessibilityElement(true); setAccessibilityRole(.levelIndicator); setAccessibilityLabel("Output level")
        }
        required init?(coder: NSCoder) { fatalError() }
        override func accessibilityValue() -> Any? { "\(level(shown.max()!)) dB" }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func color(_ low: CGColor, _ hot: CGColor, _ top: CGColor, _ empty: CGColor) {
            still {
                for (fill, cover) in zip(fills, covers) {
                    fill.colors = [low, low, hot, top]; fill.locations = [0, 0.7, 0.9, 1]
                    fill.startPoint = .zero; fill.endPoint = upright ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 0)
                    cover.backgroundColor = empty
                }
            }
        }
        override func layout() {
            super.layout()
            still {
                for (i, fill) in fills.enumerated() {
                    fill.frame = upright ? CGRect(x: Double(i) * 20, y: 0, width: 16, height: bounds.height)
                                         : CGRect(x: 0, y: bounds.height - 7 - Double(i) * 9, width: bounds.width, height: 7)
                }
            }
            drawn = [-1, -1]
            move()
        }
        func show(_ left: Double, _ right: Double) { shown = [left, right]; move() }

        /// The part of each bar over its level is covered up.
        private func move() {
            let long = Double(upright ? bounds.height : bounds.width)
            let ends = shown.map { (long * max(0, min(1, ($0 + 54) / 54)) * 2).rounded() / 2 }
            guard ends != drawn else { return }
            drawn = ends
            still {
                for (cover, end) in zip(covers, ends) {
                    cover.frame = upright ? CGRect(x: 0, y: end, width: 16, height: long - end) : CGRect(x: end, y: 0, width: long - end, height: 7)
                }
            }
        }
        private func still(_ change: () -> Void) {
            CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Bars {
        let bars = Bars()
        bars.upright = upright
        model.bars.add(bars)
        return bars
    }
    func updateNSView(_ bars: Bars, context: Context) {
        bars.color(NSColor(Color.even).cgColor, NSColor(Color.hot).cgColor, NSColor(Color.veryHot).cgColor, NSColor(Color.inset).cgColor)
    }
}

/// A loudness that changes while playing. It lies over a blank of the same height, so new numbers never lay out the panel again.
struct LiveLevel: View {
    let model: Model
    let value: KeyPath<Model, Double>
    var alignment = Alignment.leading
    var body: some View {
        Text(" ").frame(maxWidth: .infinity).overlay(alignment: alignment) { Now(model: model, value: value) }
    }
    private struct Now: View {
        let model: Model
        let value: KeyPath<Model, Double>
        var body: some View { Text(level(model[keyPath: value])).lineLimit(1).minimumScaleFactor(0.7) }
    }
}
