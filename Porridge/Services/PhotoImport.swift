import Foundation
import ImageIO

/// Pictures picked from the photo library ("Import Photo": `PhotosPicker` on the iPhone and iPad, `PHPickerViewController`
/// on the Mac) come as data, not as files: each is written to a file of its own named like a scan ("Photo 4 Dec 2026
/// at 14.32.heic") and then goes the way of a picked file (`ShareImport.add(files:)`, the Mac's `Intake.addFiles`), so
/// it becomes an image entry the same way. The picture is kept as the library has it (HEIC stays HEIC).
enum PhotoImport {
    /// "Photo 4 Dec 2026 at 14.32", with " 2", " 3" … after the first of several picked at once. The names the app
    /// gives files are data: stored in English in every language (`DocumentScanner.fileName`).
    static func fileName(date: Date = Date(), index: Int = 0, extension ext: String) -> String {
        let base = "Photo \(date.formatted(date: .abbreviated, time: .shortened))" + (index > 0 ? " \(index + 1)" : "")
        let clean = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return clean + "." + (ext.isEmpty ? "jpg" : ext.lowercased())
    }

    /// The pictures written to a new folder in the temporary directory, in the order they were picked; data that is
    /// no picture is left out. The caller removes the folder (`discard`) once the files are taken in.
    static func temporaryFiles(_ pictures: [Data], date: Date = Date()) -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Photos/\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return [] }
        var urls: [URL] = []
        for data in pictures where isPicture(data) {
            let url = folder.appendingPathComponent(fileName(date: date, index: urls.count, extension: InlineImages.fileExtension(of: data)))
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        return urls
    }

    /// The bytes are a picture ImageIO can read.
    static func isPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetType(source) != nil && CGImageSourceGetCount(source) > 0
    }

    /// Removes the folders `temporaryFiles` wrote.
    static func discard(_ urls: [URL]) {
        for folder in Set(urls.map { $0.deletingLastPathComponent() }) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
