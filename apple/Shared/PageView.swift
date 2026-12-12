import PDFKit
import SwiftUI

#if os(macOS)
typealias PlatformView = NSViewRepresentable
#else
typealias PlatformView = UIViewRepresentable
#endif

struct PageView: PlatformView {
    let viewer: PDFView
    let document: PDFDocument
    let page: Int

    func makeView() -> PDFView {
        viewer.displayMode = .singlePage
        viewer.displaysPageBreaks = false
        viewer.autoScales = true
        viewer.backgroundColor = .black
        viewer.document = document
        if let target = document.page(at: page) { viewer.go(to: target) }
        return viewer
    }

    #if os(macOS)
    func makeNSView(context: Context) -> PDFView { makeView() }
    func updateNSView(_ view: PDFView, context: Context) {}
    #else
    func makeUIView(context: Context) -> PDFView { makeView() }
    func updateUIView(_ view: PDFView, context: Context) {}
    #endif
}
