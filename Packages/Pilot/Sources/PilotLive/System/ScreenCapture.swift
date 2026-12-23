import CoreGraphics
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

/// A picture of one display.
struct CapturedDisplay: Sendable {
    let image: CGImage
    /// The display in points, from the top left corner of the main display.
    let frame: CGRect
}

/// Seam over ScreenCaptureKit.
protocol ScreenCapturing: Sendable {
    /// Checks the permission without asking for it.
    var isPermitted: Bool { get }
    /// The display that shows most of `area`, or the main one. Windows of this process and of the apps in `hidden`
    /// (lower-case bundle identifiers) are left out.
    func capture(around area: CGRect?, hiding hidden: Set<String>) async throws -> CapturedDisplay
}

struct LiveScreenCapture: ScreenCapturing {
    /// Longest side in pixels. Enough to read text, small enough to send often.
    private static let longestSide = 1440.0

    var isPermitted: Bool { CGPreflightScreenCaptureAccess() }

    func capture(around area: CGRect?, hiding hidden: Set<String>) async throws -> CapturedDisplay {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        func overlap(_ display: SCDisplay) -> CGFloat {
            let shared = display.frame.intersection(area ?? CGDisplayBounds(CGMainDisplayID()))
            return shared.isNull ? 0 : shared.width * shared.height
        }
        guard let display = content.displays.max(by: { overlap($0) < overlap($1) }) else {
            throw CaptureError.noDisplay
        }
        let excluded = content.applications.filter {
            $0.processID == getpid() || hidden.contains($0.bundleIdentifier.lowercased())
        }
        let scale = min(1, Self.longestSide / max(display.frame.width, display.frame.height))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(display.frame.width * scale)
        configuration.height = Int(display.frame.height * scale)
        configuration.showsCursor = false
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedDisplay(image: image, frame: display.frame)
    }
}

enum CaptureError: Error { case noDisplay, noImage }

extension CGImage {
    func jpeg(quality: Double = 0.7) throws -> Data {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CaptureError.noImage }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, self, options)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.noImage }
        return data as Data
    }
}
