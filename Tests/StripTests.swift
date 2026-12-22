import Testing
import UIKit
@testable import Shorthand

@MainActor
struct StripTests {
    /// Closed, open in portrait, and open in landscape.
    nonisolated static let widths: [CGFloat] = [466, 669, 951]

    @Test(arguments: widths, [true, false])
    func keepsControlsTogetherAndOffTheFold(width: CGFloat, onLeft: Bool) {
        for (showsGlobe, avoids) in [(true, false), (false, false), (false, true)] {
            let strip = StripView(frame: CGRect(x: 0, y: 0, width: width, height: StripView.height))
            strip.controlsOnLeft = onLeft
            strip.showsGlobe = showsGlobe
            strip.avoidsSystemButtons = avoids
            strip.layoutIfNeeded()

            let controls = [strip.mic, strip.returnKey, strip.delete] + (showsGlobe ? [strip.globe] : []) as [UIView]
            let shown = controls + [strip.status]
            for (index, view) in shown.enumerated() {
                #expect(strip.bounds.contains(view.frame))
                for other in shown[(index + 1)...] { #expect(!view.frame.intersects(other.frame)) }
            }
            for control in controls {
                #expect(onLeft ? control.frame.maxX < width / 2 : control.frame.minX > width / 2)
                #expect(control.frame.width >= 44 && control.frame.height >= 44)
            }
            // From the edge inward, so the globe is never at the far end.
            let centers = controls.map { onLeft ? $0.frame.midX : width - $0.frame.midX }
            #expect(centers == centers.sorted())
            #expect(strip.status.frame.width > 150)
            #expect(strip.status.textAlignment == (onLeft ? .left : .right))
            if avoids {
                // Where iOS draws its own globe and mic.
                #expect(shown.allSatisfy { $0.frame.minX >= 50 && $0.frame.maxX <= width - 50 })
            }
        }
    }

    @Test func levelRisesWithLoudness() {
        #expect(AudioLevel.normalized([]) == 0)
        #expect(AudioLevel.normalized([0, 0]) == 0)
        let quiet = AudioLevel.normalized([0.01, -0.01]), loud = AudioLevel.normalized([0.1, -0.1])
        #expect(0 < quiet && quiet < loud && loud < 1)
        #expect(AudioLevel.normalized([1, -1]) == 1)
    }
}
