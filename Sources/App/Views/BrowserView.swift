import SwiftUI
import UIKit
import UniformTypeIdentifiers
import AVFoundation

/// Navigateur de samples : dossiers ajoutés une fois, tap = préécoute, 2e tap = charge sur le pad,
/// ◀ ▶ = charge le voisin, ★ = favoris.
struct BrowserView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var browser: SampleBrowser
    @Environment(\.dismiss) private var dismiss

    /// nil = favoris
    @State private var root: UUID?
    @State private var dir = ""
    @State private var entries: [SampleBrowser.Entry] = []
    @State private var selected: String?
    @State private var filter = ""
    @State private var autoPreview = UserDefaults.standard.object(forKey: "browserAuto") as? Bool ?? true
    @State private var addFolder = false
    @State private var pickFiles = false
    @State private var peaks: [Float] = []
    @State private var favMode = false

    private var accent: Color { state.accent.color }
    private var pad: Int { state.selectedPad }

    private struct Item: Identifiable, Equatable {
        let root: UUID
        let path: String
        let name: String
        let isDir: Bool
        var id: String { root.uuidString + "/" + path }
    }

    private var items: [Item] {
        let all: [Item]
        if favMode {
            all = browser.favs.map { Item(root: $0.root, path: $0.path, name: ($0.path as NSString).lastPathComponent, isDir: false) }
        } else if let root {
            all = entries.map { Item(root: root, path: $0.path, name: $0.name, isDir: $0.isDir) }
        } else {
            all = []
        }
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return f.isEmpty ? all : all.filter { $0.isDir || $0.name.lowercased().contains(f) }
    }

    private var files: [Item] { items.filter { !$0.isDir } }
    private var current: Item? { files.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                sources
                if favMode || root != nil {
                    pathRow
                    TextField("filter", text: $filter)
                        .font(Theme.mono(12))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(8)
                        .termBox()
                    list
                    footer
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .background(Theme.background)
            .navigationTitle("browse → \(state.padLabel(pad))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Theme.background)
        .onAppear(perform: start)
        .onDisappear { browser.stopPreview() }
        .sheet(isPresented: $addFolder) {
            FolderPicker { url in
                if let id = browser.addRoot(url) { open(root: id, dir: "") }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $pickFiles) {
            AudioPicker(directory: state.importDirectory) { urls in
                state.importFiles(urls)
                dismiss()
            }
            .ignoresSafeArea()
        }
        .onChange(of: selected) { loadPeaks() }
    }

    // MARK: sources

    private var sources: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(browser.roots) { r in
                    PillButton(title: r.name, on: !favMode && root == r.id, accent: accent) { open(root: r.id, dir: "") }
                        .contextMenu {
                            Button("remove", role: .destructive) {
                                browser.removeRoot(r.id)
                                if root == r.id { root = nil; entries = [] }
                            }
                        }
                }
                PillButton(title: "★", on: favMode, accent: accent) {
                    favMode = true
                    selected = nil
                }
                PillButton(title: "+", accent: accent) { addFolder = true }
                PillButton(title: "files…", accent: accent) { pickFiles = true }
            }
        }
    }

    private var pathRow: some View {
        HStack(spacing: 8) {
            Button {
                guard !favMode, !dir.isEmpty else { return }
                open(root: root, dir: (dir as NSString).deletingLastPathComponent)
            } label: {
                Text("‹").font(Theme.mono(13, .medium)).padding(.horizontal, 10).frame(height: 28)
                    .foregroundStyle(!favMode && !dir.isEmpty ? Theme.text : Theme.lineStrong)
                    .termBox(Theme.lineStrong)
            }
            .buttonStyle(.plain)
            Text(favMode ? "★" : ([root.map(browser.rootName) ?? ""] + (dir.isEmpty ? [] : [dir])).joined(separator: " / "))
                .font(Theme.mono(12)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.head)
            Spacer()
        }
    }

    // MARK: liste

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item).id(item.id)
                    }
                }
            }
            .termBox()
            .onAppear { if let s = selected { proxy.scrollTo(s, anchor: .center) } }
            .onChange(of: selected) { if let s = selected { withAnimation { proxy.scrollTo(s) } } }
        }
    }

    private func isLoaded(_ item: Item) -> Bool {
        guard let src = state.browserSource(pad) else { return false }
        return src.root == item.root && src.path == item.path
    }

    private func row(_ item: Item) -> some View {
        let on = item.id == selected
        return Button {
            tap(item)
        } label: {
            HStack(spacing: 8) {
                Text(isLoaded(item) ? "●" : " ").frame(width: 12)
                Text((browser.isFav(root: item.root, path: item.path) ? "★ " : "") + item.name + (item.isDir ? " /" : ""))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if !item.isDir, let d = browser.duration(root: item.root, path: item.path) {
                    Text(String(format: "%.2f s", d)).font(Theme.mono(10)).foregroundStyle(on ? Theme.onAccent : Theme.dim)
                }
            }
            .font(Theme.mono(12))
            .foregroundStyle(on ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(on ? accent : Theme.background)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: bas

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(current.map { (browser.previewing == $0.id ? "▶ " : "") + $0.name } ?? "—")
                    .font(Theme.mono(12)).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let c = current, let d = browser.duration(root: c.root, path: c.path) {
                    Text(String(format: "%.2f s", d)).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                }
            }
            MiniWave(peaks: peaks, color: accent).frame(height: 40)
            HStack(spacing: 6) {
                bigButton("◀") { step(-1) }.frame(width: 72)
                bigButton(current.map(isLoaded) == true ? "● on \(state.padLabel(pad))" : "load → \(state.padLabel(pad))",
                          filled: true) { if let c = current { load(c) } }
                bigButton("▶") { step(1) }.frame(width: 72)
            }
            HStack(spacing: 6) {
                PillButton(title: "auto ▶", on: autoPreview, accent: accent) {
                    autoPreview.toggle()
                    UserDefaults.standard.set(autoPreview, forKey: "browserAuto")
                    if !autoPreview { browser.stopPreview() }
                }
                PillButton(title: "★", on: current.map { browser.isFav(root: $0.root, path: $0.path) } ?? false, accent: accent) {
                    if let c = current { browser.toggleFav(root: c.root, path: c.path) }
                }
                Spacer()
            }
        }
        .padding(10)
        .termBox()
        .padding(.bottom, 8)
    }

    private func bigButton(_ title: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.mono(13, .bold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(filled ? Theme.onAccent : Theme.text)
                .background(filled ? accent : Theme.background)
                .termBox(filled ? accent : Theme.lineStrong)
        }
        .buttonStyle(.plain)
    }

    // MARK: actions

    private func start() {
        if let src = state.browserSource(pad) {
            open(root: src.root, dir: (src.path as NSString).deletingLastPathComponent)
            selected = src.root.uuidString + "/" + src.path
            return
        }
        if let last = UserDefaults.standard.string(forKey: "browserLastRoot").flatMap(UUID.init(uuidString:)),
           browser.roots.contains(where: { $0.id == last }) {
            open(root: last, dir: UserDefaults.standard.string(forKey: "browserLastDir") ?? "")
        } else if let first = browser.roots.first {
            open(root: first.id, dir: "")
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { addFolder = true }
        }
    }

    private func open(root id: UUID?, dir newDir: String) {
        guard let id else { return }
        favMode = false
        root = id
        dir = newDir
        filter = ""
        entries = browser.list(root: id, dir: newDir)
        if entries.isEmpty, !newDir.isEmpty, browser.rootURL(id) != nil {
            // dossier disparu : on remonte à la racine
            dir = ""
            entries = browser.list(root: id, dir: "")
        }
        selected = nil
        UserDefaults.standard.set(id.uuidString, forKey: "browserLastRoot")
        UserDefaults.standard.set(dir, forKey: "browserLastDir")
    }

    private func tap(_ item: Item) {
        if item.isDir {
            open(root: item.root, dir: item.path)
        } else if selected == item.id {
            load(item)
        } else {
            selected = item.id
            if autoPreview { browser.preview(root: item.root, path: item.path) }
        }
    }

    private func step(_ delta: Int) {
        let f = files
        guard !f.isEmpty else { return }
        let i = f.firstIndex { $0.id == selected } ?? (delta > 0 ? -1 : 0)
        let next = f[(i + delta + f.count) % f.count]
        selected = next.id
        load(next)
    }

    private func load(_ item: Item) {
        state.loadFromBrowser(root: item.root, path: item.path, pad: pad)
        UISelectionFeedbackGenerator().selectionChanged()
        if autoPreview { browser.preview(root: item.root, path: item.path) }
    }

    private func loadPeaks() {
        peaks = []
        guard let c = current, let url = browser.fileURL(root: c.root, path: c.path) else { return }
        let key = selected
        DispatchQueue.global(qos: .userInitiated).async {
            var p: [Float] = []
            if let f = try? AVAudioFile(forReading: url), f.length > 0,
               let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(min(f.length, 48_000 * 60))),
               (try? f.read(into: buf)) != nil {
                p = SampleIO.peaks(AudioData(buffer: buf), bins: 160)
            }
            DispatchQueue.main.async { if selected == key { peaks = p } }
        }
    }
}

/// Forme d'onde simple (crêtes symétriques).
struct MiniWave: View {
    let peaks: [Float]
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty else { return }
            let w = size.width / CGFloat(peaks.count)
            for (i, p) in peaks.enumerated() {
                let h = max(1, CGFloat(min(1, p)) * size.height)
                ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: (size.height - h) / 2, width: max(1, w - 1), height: h)),
                         with: .color(color.opacity(0.85)))
            }
        }
    }
}

/// Choix d'un dossier dans Fichiers (ajouté une fois au navigateur).
struct FolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}
