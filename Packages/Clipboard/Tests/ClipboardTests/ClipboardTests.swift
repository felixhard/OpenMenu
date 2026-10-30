import Testing
import Foundation
import AppKit
@testable import Clipboard

@Test func textItemMatchesQuery() {
    let item = ClipboardItem(id: UUID(), kind: .text, text: "Hello World",
                             imageFileName: nil, filePaths: nil,
                             appName: "Safari", bundleID: nil, date: Date())
    #expect(item.matches("hello"))
    #expect(item.matches("safari"))
    #expect(!item.matches("zzz"))
}

@Test func contentKeyDistinguishesKinds() {
    let text = ClipboardItem(id: UUID(), kind: .text, text: "a", imageFileName: nil,
                             filePaths: nil, appName: nil, bundleID: nil, date: Date())
    let file = ClipboardItem(id: UUID(), kind: .file, text: "a", imageFileName: nil,
                             filePaths: ["/tmp/a"], appName: nil, bundleID: nil, date: Date())
    #expect(text.contentKey != file.contentKey)
}

@Test func concealedPasteboardContentIsSensitive() {
    let types: [NSPasteboard.PasteboardType] = [
        .string,
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
    ]
    #expect(ClipboardMonitor.isSensitive(types: types))
}

@Test func transientPasteboardContentIsSensitive() {
    let types = [NSPasteboard.PasteboardType("org.nspasteboard.TransientType")]
    #expect(ClipboardMonitor.isSensitive(types: types))
}

@Test func ordinaryPasteboardContentIsNotSensitive() {
    #expect(!ClipboardMonitor.isSensitive(types: [.string, .rtf, .png]))
    #expect(!ClipboardMonitor.isSensitive(types: nil))
}

@Test func historyFilesAreOwnerOnly() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = ClipboardStore(directory: dir)
    store.addText("secret", app: nil)
    store.addImage(Data([0]), app: nil)

    func mode(_ url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! Int
    }
    #expect(try mode(dir) == 0o700)
    #expect(try mode(dir.appendingPathComponent("clipboard.json")) == 0o600)
    let blob = try #require(store.imageBlobURL(for: store.items[0]))
    #expect(try mode(blob) == 0o600)
}
