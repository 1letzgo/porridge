import ImageIO
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Porridge

/// "Import Photo": pictures from the photo library come as data, are written to files named like a scan and then
/// taken in like picked files (`PhotoImport`, `ShareImport.add(files:)`).
@MainActor
final class PhotoImportTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_796_400_000)

    /// A 2 × 2 picture of the given type, as its bytes.
    private func picture(_ type: UTType) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testNamesArePhotoWithTheDateAndANumberAfterTheFirst() {
        let stamp = date.formatted(date: .abbreviated, time: .shortened).replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "/", with: "-")
        XCTAssertEqual(PhotoImport.fileName(date: date, extension: "HEIC"), "Photo \(stamp).heic")
        XCTAssertEqual(PhotoImport.fileName(date: date, index: 1, extension: "png"), "Photo \(stamp) 2.png")
        XCTAssertEqual(PhotoImport.fileName(date: date, extension: ""), "Photo \(stamp).jpg")
        XCTAssertFalse(PhotoImport.fileName(date: date, extension: "jpg").contains(":"))
    }

    func testPicturesAreWrittenWithTheirOwnTypeAndWhatIsNoPictureIsLeftOut() throws {
        let urls = PhotoImport.temporaryFiles([try picture(.png), Data("no picture".utf8), try picture(.jpeg)], date: date)
        addTeardownBlock { PhotoImport.discard(urls) }
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls.map(\.pathExtension), ["png", "jpeg"])
        XCTAssertTrue(urls[0].lastPathComponent.hasPrefix("Photo "))
        XCTAssertTrue(urls[1].deletingPathExtension().lastPathComponent.hasSuffix(" 2"))
        XCTAssertTrue(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        PhotoImport.discard(urls)
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls[0].deletingLastPathComponent().path))
    }

    func testPickedPhotosBecomeImageEntriesInTheChosenBowl() throws {
        let context = try TestStore.context()
        let processing = ProcessingService(container: context.container)
        let bowl = NoteFolder(name: "Holiday")
        context.insert(bowl)
        let urls = PhotoImport.temporaryFiles([try picture(.png), try picture(.jpeg)], date: date)
        let first = try XCTUnwrap(ShareImport.add(files: urls, project: bowl.id.uuidString, context: context, processing: processing))
        PhotoImport.discard(urls)

        let notes = try context.fetch(FetchDescriptor<Note>())
        addTeardownBlock { @MainActor in notes.flatMap(\.storedFileNames).forEach(AudioStore.delete) }
        XCTAssertEqual(notes.count, 2)
        XCTAssertTrue(notes.allSatisfy { $0.projectIDs == [bowl.id.uuidString] && $0.source == .share })
        XCTAssertTrue(notes.allSatisfy { $0.attachments.map(\.kind) == [.image] })
        // The files were copied into the store before the temporary ones went away.
        XCTAssertTrue(notes.allSatisfy { $0.attachments.allSatisfy(AttachmentStore.exists) })
        XCTAssertTrue(first.title.hasPrefix("Photo "))
        XCTAssertTrue(first.isImage)
    }
}
