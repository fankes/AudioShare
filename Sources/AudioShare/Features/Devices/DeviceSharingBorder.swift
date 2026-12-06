import SwiftUI

struct DeviceSharingBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let colors: [Color] = [
        Color(red: 0.74, green: 0.51, blue: 0.95),
        Color(red: 0.96, green: 0.73, blue: 0.92),
        Color(red: 0.55, green: 0.62, blue: 1),
        Color(red: 1, green: 0.40, blue: 0.47),
        Color(red: 1, green: 0.73, blue: 0.44),
        Color(red: 0.78, green: 0.53, blue: 1),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: self.reduceMotion)) { context in
            let phase = self.reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 12) / 12 * 2 * Double.pi
            let gradient = AngularGradient(stops: self.stops(phase: phase), center: .center)
            let shape = RoundedRectangle(cornerRadius: 8)

            ZStack {
                shape.strokeBorder(gradient, lineWidth: 9)
                    .blur(radius: 6)
                    .opacity(0.3)
                shape.strokeBorder(gradient, lineWidth: 5)
                    .blur(radius: 3)
                    .opacity(0.5)
                shape.strokeBorder(gradient, lineWidth: 2)
                    .blur(radius: 0.8)
                    .opacity(0.7)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func stops(phase: Double) -> [Gradient.Stop] {
        var stops = [Gradient.Stop(color: self.colors[0], location: 0)]
        for index in 1 ..< self.colors.count {
            let position = Double(index) / Double(self.colors.count)
            let displacement = 0.1 * sin(phase + Double(index) * Double.pi / 3)
            stops.append(Gradient.Stop(color: self.colors[index], location: position + displacement))
        }
        stops.append(Gradient.Stop(color: self.colors[0], location: 1))
        return stops
    }
}
