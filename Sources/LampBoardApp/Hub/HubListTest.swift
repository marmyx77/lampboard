import AppKit
import LampBoardCore

/// The list's own picture and pages, for the tests (fake home only).
@MainActor
enum HubListTest {

    /// The Hub as it is now, at twice its points, beside the test's own files.
    static func picture(_ name: String) -> Bool {
        guard TeamAction.isName(name), let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 600 })?.contentView else { return false }
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: AppConfig.homeDirectory.appendingPathComponent(".lampboard/" + name))) != nil
    }

    /// The rows a machine sends by the page: put away, expired, stopped.
    static func pages(_ wish: Any) -> Bool {
        guard let rows = HubInboxTestMachine.decode([RegistroInboxJSON.RowPayload].self, wish) else { return false }
        HubInboxTestMachine.shared.kept = rows
        return true
    }
}
