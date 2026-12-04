import AppKit
import PhotosUI
import UniformTypeIdentifiers

/// "Import Photo" on the Mac: the system's photo picker as a sheet on the window. It runs outside the app and needs no
/// access to the library. Several at once, in the order picked, each kept as the library has it (HEIC stays HEIC);
/// the pictures are handed back as data (`PhotoImport` writes them to files for `Intake.addFiles`).
@MainActor
final class PhotoLibraryPicker: NSObject, PHPickerViewControllerDelegate {
    /// The picker on screen keeps its delegate (a weak reference of the picker) alive until it is done.
    private static var current: PhotoLibraryPicker?
    private let done: ([Data]) -> Void

    private init(done: @escaping ([Data]) -> Void) {
        self.done = done
    }

    static func present(from content: NSViewController, done: @escaping ([Data]) -> Void) {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 0
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = PhotoLibraryPicker(done: done)
        current = delegate
        picker.delegate = delegate
        content.presentAsSheet(picker)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(nil)
        Self.current = nil
        guard !results.isEmpty else { return }
        let providers = results.map(\.itemProvider)
        let done = done
        Task { @MainActor in
            var pictures: [Data] = []
            for provider in providers {
                if let data = await Self.load(provider) { pictures.append(data) }
            }
            done(pictures)
        }
    }

    /// The picture's own bytes: the first image type the provider has (HEIC, JPEG, PNG …), else any image.
    private static func load(_ provider: NSItemProvider) async -> Data? {
        let type = provider.registeredContentTypes.first { $0.conforms(to: .image) } ?? .image
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
