import AppKit
import SwiftUI

/// The mark of a service that a link leads to, in the color of the text. The marks belong to their owners and are used
/// only to name the place behind the link.
struct BrandMark: View {
    /// Of the square that the path is drawn in.
    let edge: Int
    /// In points, chosen by eye so that all marks look equally heavy.
    let size: CGFloat
    let path: String

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().frame(width: size, height: size).accessibilityHidden(true)
        }
    }

    var image: NSImage? {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(edge) \(edge)" width="\(edge)" height="\(edge)">\
            <path fill-rule="evenodd" d="\(path)"/></svg>
            """
        let image = NSImage(data: Data(svg.utf8))
        image?.isTemplate = true
        return image
    }

    /// GitHub
    static let github = BrandMark(
        edge: 16, size: 15,
        path: """
            M8 0c4.42 0 8 3.58 8 8a8.013 8.013 0 0 1-5.45 7.59c-.4.08-.55-.17-.55-.38 0-.27.01-1.13.\
            01-2.2 0-.75-.25-1.23-.54-1.48 1.78-.2 3.65-.88 3.65-3.95 0-.88-.31-1.59-.82-2.15.08-.2.\
            36-1.02-.08-2.12 0 0-.67-.22-2.2.82-.64-.18-1.32-.27-2-.27-.68 0-1.36.09-2 .27-1.53-1.03\
            -2.2-.82-2.2-.82-.44 1.1-.16 1.92-.08 2.12-.51.56-.82 1.28-.82 2.15 0 3.06 1.86 3.75 3.6\
            4 3.95-.23.2-.44.55-.51 1.07-.46.21-1.61.55-2.33-.66-.15-.24-.6-.83-1.23-.82-.67.01-.27.\
            38.01.53.34.19.73.9.82 1.13.16.45.68 1.31 2.69.94 0 .67.01 1.3.01 1.49 0 .21-.15.45-.55.\
            38A7.995 7.995 0 0 1 0 8c0-4.42 3.58-8 8-8Z
            """)

    /// X
    static let x = BrandMark(
        edge: 24, size: 14,
        path: """
            M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835\
            L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z
            """)

    /// LinkedIn
    static let linkedIn = BrandMark(
        edge: 24, size: 13.5,
        path: """
            M22.225 0H1.771C.792 0 0 .774 0 1.729v20.542C0 23.227.792 24 1.771 24h20.451C23.2 24 24 \
            23.227 24 22.271V1.729C24 .774 23.2 0 22.222 0ZM7.119 20.452H3.555V9h3.564ZM5.337 7.433a\
            2.062 2.062 0 1 1 0-4.13 2.062 2.062 0 0 1 0 4.13ZM20.447 20.452h-3.554v-5.569c0-1.328-.\
            027-3.037-1.852-3.037-1.853 0-2.136 1.445-2.136 2.939v5.667H9.351V9h3.414v1.561h.046c.47\
            7-.9 1.637-1.85 3.37-1.85 3.601 0 4.267 2.37 4.267 5.455Z
            """)
}
