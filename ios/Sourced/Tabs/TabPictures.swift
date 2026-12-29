import Observation
import UIKit

/// Small pictures of pages, for their cards. Taken when a page is left and kept
/// on disk; losing one only means the card is drawn instead.
@MainActor
@Observable
final class TabPictures {
    private var images: [UUID: UIImage] = [:]
    @ObservationIgnored private let folder: URL
    /// Writes, reads and removals of one file must happen in order.
    @ObservationIgnored private let disk = DispatchQueue(label: "tab-pictures", qos: .utility)

    /// Wide enough for a card on the sharpest screens.
    private static let pixelWidth: CGFloat = 600

    init(folder: URL) { self.folder = folder }

    subscript(id: UUID) -> UIImage? { images[id] }

    /// Takes the page as it is now, from below the status bar to where its
    /// card is cut off.
    func take(of tab: BrowserTab, height: CGFloat) {
        // A page still loading, or not on screen, has nothing to show.
        guard let view = tab.pageView, view.window != nil, view.bounds.width > 0,
              let state = tab.model?.state, state != .idle, state != .loading else { return }
        let size = CGSize(width: view.bounds.width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.pixelWidth / size.width
        format.opaque = true
        var drawn = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let frame = view.bounds.offsetBy(dx: 0, dy: -view.safeAreaInsets.top)
            drawn = view.drawHierarchy(in: frame, afterScreenUpdates: false)
        }
        guard drawn else { return }
        images[tab.id] = image
        let url = url(tab.id)
        disk.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? image.jpegData(compressionQuality: 0.8)?.write(to: url, options: .atomic)
        }
    }

    func load(_ id: UUID) async {
        guard images[id] == nil else { return }
        let url = url(id)
        let image: UIImage? = await withCheckedContinuation { done in
            disk.async {
                done.resume(returning: UIImage(contentsOfFile: url.path)?.preparingForDisplay())
            }
        }
        if let image, images[id] == nil { images[id] = image }
    }

    func remove(_ id: UUID) {
        images[id] = nil
        let url = url(id)
        disk.async { try? FileManager.default.removeItem(at: url) }
    }

    /// Lets go of a picture that scrolled away, once there are many. It can be
    /// read back.
    func release(_ id: UUID) {
        if images.count > 16 { images[id] = nil }
    }

    func releaseAll() { images = [:] }

    /// Forgets every picture, on disk as well.
    func removeAll() {
        images = [:]
        keepOnly([])
    }

    /// Clears out pictures of tabs that no longer exist.
    func keepOnly(_ ids: Set<UUID>) {
        let folder = folder
        let names = Set(ids.map { $0.uuidString + ".jpg" })
        disk.async {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where !names.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func url(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".jpg") }
}
