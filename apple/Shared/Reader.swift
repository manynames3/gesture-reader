import SwiftUI
import PDFKit

struct Reader: View {
    @State var book: Book
    let pdf: PDFDocument
    let save: (Book) -> Void
    let close: () -> Void
    @State private var viewer = PDFView()
    @StateObject private var camera = Camera()
    @AppStorage("method") private var mode = Method.head
    @AppStorage("angle") private var angle = 8.0
    @AppStorage("reverse") private var reverse = false
    @Environment(\.scenePhase) private var phase
    @State private var setup = false
    @State private var resume = false
    @State private var focus = false
    @State private var jump = 1
    @State private var query = ""
    @State private var searchError = false

    var body: some View {
        VStack(spacing: 0) {
            if !focus {
                HStack {
                    Button { camera.stop(); close() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Library")
                    Text(book.title).font(.headline).lineLimit(1)
                    Spacer()
                    Button {
                        if !book.bookmarks.insert(book.page).inserted { book.bookmarks.remove(book.page) }
                        save(book)
                    } label: { Image(systemName: book.bookmarks.contains(book.page) ? "bookmark.fill" : "bookmark") }
                    .accessibilityLabel("Toggle bookmark")
                    Button {
                        resume = camera.enabled
                        camera.stop()
                        jump = book.page + 1
                        setup = true
                    } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Reader settings")
                }.padding(12)
            }
            PageView(viewer: viewer, document: pdf, page: book.page)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: viewer)) { _ in
                    // Defer to avoid publishing during representable creation.
                    DispatchQueue.main.async { syncPage() }
                }
            HStack(spacing: 12) {
                Button { move(-1) } label: { Image(systemName: "arrow.left").frame(minWidth: 30, minHeight: 36) }
                    .disabled(book.page == 0).accessibilityLabel("Previous page").keyboardShortcut(.leftArrow, modifiers: [])
                Text("\(book.page + 1) / \(pdf.pageCount)").monospacedDigit().font(.callout)
                Button { move(1) } label: { Image(systemName: "arrow.right").frame(minWidth: 30, minHeight: 36) }
                    .disabled(book.page + 1 >= pdf.pageCount).accessibilityLabel("Next page").keyboardShortcut(.rightArrow, modifiers: [])
                Spacer(minLength: 0)
                Button {
                    if camera.enabled { camera.stop() } else { start() }
                } label: {
                    Label(camera.enabled ? camera.hint : "Gestures", systemImage: camera.enabled ? "video.fill" : "video.slash")
                        .font(.caption.bold()).lineLimit(2).minimumScaleFactor(0.8).padding(8)
                        .foregroundStyle(camera.enabled ? Color.black : lime)
                        .background(camera.enabled ? lime : Color.white.opacity(0.12), in: Capsule())
                }.accessibilityLabel(camera.enabled ? "Disable gestures, " + camera.hint : "Enable gestures")
                Button { focus.toggle(); viewer.autoScales = true } label: {
                    Image(systemName: focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }.accessibilityLabel(focus ? "Exit performance mode" : "Performance mode")
            }.padding(10)
        }
        .buttonStyle(.borderless)
        .onDisappear { camera.stop() }
        .onChange(of: phase) { _, current in
            if current == .background || (current == .inactive && camera.hint != "Starting…") {
                camera.stop()
            }
        }
        .sheet(isPresented: $setup, onDismiss: {
            if resume && phase == .active { start() }
            resume = false
        }) { settings }
        .alert("Camera", isPresented: showing($camera.error)) { Button("OK") {} }
            message: { Text(camera.error ?? "") }
    }

    var settings: some View {
        NavigationStack {
            Form {
                Section("Hands-free reading") {
                    Picker("Control", selection: $mode) {
                        ForEach(Method.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    if mode == .head {
                        Text("Tilt amount · \(Int(angle))°")
                        Slider(value: $angle, in: 3...25, step: 1).accessibilityLabel("Tilt amount")
                        Text("Look straight ahead when enabling gestures. Return to center between turns.")
                    } else {
                        Text("Swipe sideways with an open palm. Center or lower your hand between turns.")
                    }
                    Toggle("Reverse direction", isOn: $reverse)
                    Text(reverse ? "Left advances · Right goes back" : "Right advances · Left goes back")
                    Toggle("Enable gestures when closed", isOn: $resume)
                }
                Section("Navigation") {
                    Stepper("Page \(jump)", value: $jump, in: 1...max(pdf.pageCount, 1))
                    Button("Go to page \(jump)") { go(jump - 1); setup = false }
                    TextField("Search PDF", text: $query)
                    Button("Find next") {
                        let match = pdf.findString(query, fromSelection: viewer.currentSelection, withOptions: .caseInsensitive)
                            ?? pdf.findString(query, fromSelection: nil, withOptions: .caseInsensitive)
                        if let match {
                            viewer.setCurrentSelection(match, animate: false)
                            viewer.go(to: match)
                            syncPage()
                            setup = false
                        } else { searchError = true }
                    }.disabled(query.isEmpty)
                    if searchError { Text("No matches found") }
                    Button("Fit whole page") { viewer.autoScales = true; setup = false }
                }
                if !book.bookmarks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(book.bookmarks.sorted(), id: \.self) { page in
                            Button("Page \(page + 1)") { go(page); setup = false }
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Reader settings")
                .toolbar { Button("Done") { setup = false } }
        }
        #if os(macOS)
        .frame(width: 450, height: 500)
        #endif
    }

    func start() {
        camera.start(mode, degrees: angle) { direction in
            if phase == .active && !setup { move(reverse ? -direction : direction) }
        }
    }
    func move(_ step: Int) {
        guard let current = viewer.currentPage else { return }
        go(pdf.index(for: current) + step)
    }
    func go(_ index: Int) {
        guard index >= 0, index < pdf.pageCount, let page = pdf.page(at: index) else { return }
        viewer.go(to: page)
        syncPage()
    }
    func syncPage() {
        guard let current = viewer.currentPage else { return }
        let index = pdf.index(for: current)
        if index >= 0 && index < pdf.pageCount && index != book.page {
            book.page = index
            save(book)
        }
    }
}
