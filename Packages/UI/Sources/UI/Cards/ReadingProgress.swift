import SwiftUI

/// How much of a text was on the screen. A jump over the middle does not count.
struct ReadingProgress {
    private var seenTo: CGFloat = 0
    private var height: CGFloat = 0

    /// Takes in what is visible now. True once everything was, from the first line to the last.
    mutating func see(from top: CGFloat, to bottom: CGFloat, of height: CGFloat) -> Bool {
        if height != self.height { (seenTo, self.height) = (0, height) }
        guard height > 0, bottom > top else { return false }
        if top <= seenTo + 1 { seenTo = max(seenTo, bottom) }
        return seenTo >= height - 1
    }
}
