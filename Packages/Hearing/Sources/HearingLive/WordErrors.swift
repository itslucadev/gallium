import Foundation

/// How much of a known text was understood wrongly. For the live test and the tests with real models.
package enum WordErrors {
    /// Wrong, missing and additional words for each word that was said.
    package static func rate(_ heard: String, _ said: String) -> Double {
        let (a, b) = (words(said), words(heard))
        var row = Array(0...b.count)
        for (i, word) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, other) in b.enumerated() {
                let old = row[j + 1]
                row[j + 1] = min(old + 1, row[j] + 1, diagonal + (word == other ? 0 : 1))
                diagonal = old
            }
        }
        return Double(row[b.count]) / Double(max(a.count, 1))
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
