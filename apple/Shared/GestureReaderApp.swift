import SwiftUI
import PDFKit
import UniformTypeIdentifiers

let lime = Color(red: 0.83, green: 1, blue: 0.32)

@main struct GestureReaderApp: App {
    var body: some Scene {
        WindowGroup {
            Shelf()
                .tint(lime)
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 620, minHeight: 480)
                #endif
        }
        #if os(macOS)
        .commands { CommandGroup(replacing: .newItem) {} }
        #endif
    }
}

struct Shelf: View {
    @StateObject private var library = Library()
    @State private var query = ""
    @State private var importing = false
    @State private var removing: Book?
    @State private var selected: Book?
    @State private var pdf: PDFDocument?
    @State private var locked: Book?
    @State private var password = ""

    var body: some View {
        Group {
            if let selected, let pdf {
                Reader(book: selected, pdf: pdf, save: library.save) {
                    self.selected = nil
                    self.pdf = nil
                }
            } else {
                NavigationStack {
                    Group {
                        if library.books.isEmpty {
                            VStack(spacing: 20) {
                                Image(systemName: "hand.draw").font(.system(size: 45)).foregroundStyle(lime)
                                Text("Turn the page.\nKeep your hands free.").font(.largeTitle.bold()).multilineTextAlignment(.center)
                                Text("Tilt or swipe right to advance, left to go back.\nYour PDFs and camera stay on this device.")
                                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                                Button("Choose PDFs") { importing = true }.buttonStyle(.borderedProminent)
                                    .foregroundStyle(.black).controlSize(.large)
                            }.padding()
                        } else {
                            List(library.books.filter { query.isEmpty || ($0.title + " " + $0.author).localizedCaseInsensitiveContains(query) }) { book in
                                HStack {
                                    Button { open(book) } label: {
                                        HStack(spacing: 15) {
                                            Image(systemName: "doc.richtext").font(.title).foregroundStyle(lime)
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(book.title).font(.headline).lineLimit(2)
                                                if !book.author.isEmpty { Text(book.author).foregroundStyle(.secondary) }
                                                Text(book.pages == 0 ? "Locked PDF" : "Page \(book.page + 1) of \(book.pages) · \(book.bookmarks.count) saved")
                                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                                ProgressView(value: Double(book.page + 1), total: Double(max(book.pages, 1)))
                                            }
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Button { removing = book } label: { Image(systemName: "trash") }
                                        .buttonStyle(.borderless).accessibilityLabel("Remove " + book.title)
                                }.padding(.vertical, 8)
                            }.searchable(text: $query, prompt: "Title or author")
                        }
                    }.navigationTitle("Gesture Reader")
                    .toolbar {
                        Button { importing = true } label: { Label("Add PDFs", systemImage: "plus") }
                            .keyboardShortcut("o")
                    }
                    .disabled(library.busy)
                    .overlay { if library.busy { ProgressView("Importing…").padding().background(.regularMaterial) } }
                }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                    switch result {
                    case .success(let urls): Task { await library.add(urls) }
                    case .failure(let error): library.issue = error.localizedDescription
                    }
                }
                .alert("Remove this copy?", isPresented: showing($removing)) {
                    Button("Remove", role: .destructive) { if let removing { library.remove(removing) } }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("Your original PDF will stay where it is.") }
                .alert("Unlock PDF", isPresented: showing($locked)) {
                    SecureField("Password", text: $password)
                    Button("Open") {
                        defer { password = "" }
                        if let locked { open(locked, password: password) }
                    }
                    Button("Cancel", role: .cancel) { password = "" }
                }
            }
        }
        .alert("Library", isPresented: showing($library.issue)) {
            Button("OK") {}
        } message: { Text(library.issue ?? "") }
        #if DEBUG
        .task {
            if let path = ProcessInfo.processInfo.environment["GR_TEST_PDF"] {
                await library.add([URL(fileURLWithPath: path)])
                if let first = library.books.first { open(first) }
            }
        }
        #endif
    }

    func open(_ book: Book, password: String? = nil) {
        guard let document = PDFDocument(url: library.path(book.id)) else {
            library.issue = "Unable to open the local copy."
            return
        }
        if document.isLocked {
            guard let password else { locked = book; return }
            guard document.unlock(withPassword: password) else { library.issue = "Incorrect password."; return }
        }
        var updated = book
        updated.pages = document.pageCount
        updated.page = min(book.page, max(0, updated.pages - 1))
        updated.opened = Date()
        library.save(updated)
        pdf = document
        selected = updated
    }
}

func showing<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}
