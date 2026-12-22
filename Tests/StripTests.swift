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

    private func strip(onLeft: Bool) -> StripView {
        let strip = StripView(frame: CGRect(x: 0, y: 0, width: 466, height: StripView.height))
        strip.controlsOnLeft = onLeft
        strip.layoutIfNeeded()
        return strip
    }

    @Test func swipeMovesControlsThatWay() {
        let strip = strip(onLeft: true)
        var saved: [Bool] = []
        strip.onSideChange = { saved.append($0) }
        strip.swipe(toLeft: true)
        #expect(strip.mic.frame.midX < 233 && saved.isEmpty)
        strip.swipe(toLeft: false)
        #expect(strip.mic.frame.midX > 233)
        strip.swipe(toLeft: true)
        #expect(strip.mic.frame.midX < 233)
        #expect(saved == [false, true])
    }

    @Test(arguments: [DictationSession.Phase.starting, .recording, .transcribing])
    func swipeDoesNothingWhileDictating(phase: DictationSession.Phase) {
        let strip = strip(onLeft: true)
        strip.mic.phase = phase
        strip.swipe(toLeft: false)
        #expect(strip.controlsOnLeft)
    }

    /// The mic and delete act on touch-down, so a swipe can't start on a key.
    @Test func swipeStartsOnlyInTheEmptySpace() {
        let strip = strip(onLeft: true)
        for key in [strip.mic, strip.returnKey, strip.delete, strip.globe] as [UIView] {
            #expect(!strip.canSwipe(from: CGPoint(x: key.frame.midX, y: 25)))
        }
        #expect(strip.canSwipe(from: CGPoint(x: strip.status.frame.midX, y: 25)))
        #expect(strip.canSwipe(from: CGPoint(x: 463, y: 25)))
    }

    @Test func levelRisesWithLoudness() {
        #expect(AudioLevel.normalized([]) == 0)
        #expect(AudioLevel.normalized([0, 0]) == 0)
        let quiet = AudioLevel.normalized([0.01, -0.01]), loud = AudioLevel.normalized([0.1, -0.1])
        #expect(0 < quiet && quiet < loud && loud < 1)
        #expect(AudioLevel.normalized([1, -1]) == 1)
    }
}
