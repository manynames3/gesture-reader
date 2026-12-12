import Foundation
import PDFKit
import CryptoKit
import SwiftUI

struct Book: Codable, Identifiable {
    let id: String
    let title: String
    let author: String
    var pages: Int
    var page = 0
    var bookmarks: Set<Int> = []
    var opened = Date()
}

@MainActor final class Library: ObservableObject {
    @Published var books = [Book]()
    @Published var issue: String?
    @Published var busy = false
    let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "GestureReader")) {
        self.root = root
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var storage = root
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try storage.setResourceValues(attributes)
            let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            for url in files where url.pathExtension == "pdf" {
                let id = url.deletingPathExtension().lastPathComponent
                if let saved = try? JSONDecoder().decode(Book.self, from: Data(contentsOf: metadata(id))),
                   saved.id == id {
                    books.append(saved)
                } else if let pdf = PDFDocument(url: url) {
                    books.append(Book(id: id, title: "Recovered PDF", author: "", pages: pdf.pageCount))
                }
            }
            books.sort { $0.opened > $1.opened }
        } catch { issue = error.localizedDescription }
    }

    func path(_ id: String) -> URL { root.appending(path: id + ".pdf") }
    private func metadata(_ id: String) -> URL { root.appending(path: id + ".json") }

    func save(_ book: Book) {
        if let i = books.firstIndex(where: { $0.id == book.id }) { books[i] = book }
        else { books.append(book) }
        books.sort { $0.opened > $1.opened }
        do {
            try JSONEncoder().encode(book).write(to: metadata(book.id), options: .atomic)
        } catch { issue = error.localizedDescription }
    }

    func remove(_ book: Book) {
        do {
            try FileManager.default.removeItem(at: path(book.id))
            try? FileManager.default.removeItem(at: metadata(book.id))
            books.removeAll { $0.id == book.id }
        } catch { issue = error.localizedDescription }
    }

    func add(_ urls: [URL]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        for url in urls {
            do {
                let root = self.root
                let book = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard let pdf = PDFDocument(data: bytes), pdf.isLocked || pdf.pageCount > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let id = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                    let target = root.appending(path: id + ".pdf")
                    if !FileManager.default.fileExists(atPath: target.path) {
                        try bytes.write(to: target, options: .atomic)
                    }
                    let attr = pdf.documentAttributes
                    return Book(id: id, title: attr?[PDFDocumentAttribute.titleAttribute] as? String
                        ?? url.deletingPathExtension().lastPathComponent,
                        author: attr?[PDFDocumentAttribute.authorAttribute] as? String ?? "", pages: pdf.pageCount)
                }.value
                if !books.contains(where: { $0.id == book.id }) { save(book) }
            } catch { issue = url.lastPathComponent + ": " + error.localizedDescription }
        }
    }
}
