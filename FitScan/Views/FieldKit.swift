import SwiftUI

/// Field surfaces, instrument type and shared controls. All type scales with Dynamic Type.
enum Field {
    static let accent = Color.accentColor
    static let graphite = Color(red: 0.055, green: 0.112, blue: 0.135)
    static let mint = Color(red: 0.40, green: 0.93, blue: 0.83)
    static let amber = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.76, blue: 0.32, alpha: 1)
            : UIColor(red: 0.55, green: 0.29, blue: 0.01, alpha: 1)
    })
    static let canvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.048, green: 0.069, blue: 0.08, alpha: 1)
            : UIColor(red: 0.945, green: 0.961, blue: 0.963, alpha: 1)
    })
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let inset: CGFloat = 20
    static let gap: CGFloat = 12
    static let radius: CGFloat = 18
    static let reading = Font.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit()
    static let caption = Font.subheadline.weight(.medium)
}

extension View {
    func fieldPanel(dark: Bool = false) -> some View {
        self.padding(Field.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(dark ? Field.graphite : Field.surface,
                        in: RoundedRectangle(cornerRadius: Field.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Field.radius, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.13), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    func fieldBackground() -> some View {
        scrollContentBackground(.hidden).background(Field.canvas.ignoresSafeArea())
    }

    func fieldBar() -> some View {
        padding(.horizontal, Field.inset).padding(.vertical, Field.gap)
            .background(.regularMaterial)
    }
}

struct FieldButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(scheme == .dark ? Field.graphite : Color.white)
            .background(Field.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Scale marks connect the workspace and measurement screens without implying a measured length.
struct FieldScale: View {
    var body: some View {
        Canvas { context, size in
            var ticks = Path()
            for i in 0...40 {
                let x = size.width * CGFloat(i) / 40
                ticks.move(to: CGPoint(x: x, y: size.height))
                ticks.addLine(to: CGPoint(x: x, y: i.isMultiple(of: 5) ? 0 : size.height * 0.63))
            }
            context.stroke(ticks, with: .foreground, lineWidth: 1)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

struct FieldNotice: View {
    let text: String
    var warning = false

    var body: some View {
        Label(text, systemImage: warning ? "exclamationmark.triangle.fill" : "info.circle")
            .font(Field.caption)
            .foregroundStyle(warning ? Field.amber : Field.accent)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }
}
