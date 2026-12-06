import SwiftUI

/// Écran d'accueil : reprendre, ouvrir ou créer un projet.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @State private var projects: [AppState.ProjectEntry] = []
    @State private var askNew = false
    @State private var newName = ""
    @State private var renaming: AppState.ProjectEntry?
    @State private var renameText = ""
    @State private var deleting: AppState.ProjectEntry?

    private var accent: Color { state.accent.color }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PO·XL").font(Theme.mono(28, .heavy)).foregroundStyle(Theme.text)
                    Text("sampler_").font(Theme.mono(12)).foregroundStyle(accent)
                }
                Spacer()
                DancerView()
            }
            .padding(12)
            .termBox()

            if let last = projects.first(where: { $0.id == state.lastProjectID }) ?? projects.first {
                Button { state.openProject(last.id) } label: {
                    HStack {
                        Text("> reprendre").font(Theme.mono(13, .heavy))
                        Spacer()
                        Text(last.name).font(Theme.mono(13)).lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .foregroundStyle(Theme.onAccent)
                    .background(accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button {
                newName = ""
                askNew = true
            } label: {
                Text("+ nouveau projet")
                    .font(Theme.mono(13, .bold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Theme.text)
                    .termBox(Theme.lineStrong)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text("projets · \(projects.count)").font(Theme.mono(11)).foregroundStyle(Theme.dim)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(projects) { p in
                        row(p)
                    }
                }
                .termBox()
            }
        }
        .padding(14)
        .background(Theme.background.ignoresSafeArea())
        .onAppear { projects = state.listProjects() }
        .alert("nouveau projet", isPresented: $askNew) {
            TextField("nom", text: $newName)
            Button("Annuler", role: .cancel) {}
            Button("Créer") { state.createProject(name: newName) }
        }
        .alert("renommer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("nom", text: $renameText)
            Button("Annuler", role: .cancel) {}
            Button("OK") {
                if let p = renaming { state.renameProject(id: p.id, to: renameText) }
                projects = state.listProjects()
            }
        }
        .confirmationDialog("supprimer \(deleting?.name ?? "") ?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                if let p = deleting { state.deleteProject(id: p.id) }
                projects = state.listProjects()
            }
        }
    }

    private func row(_ p: AppState.ProjectEntry) -> some View {
        Button { state.openProject(p.id) } label: {
            HStack {
                Text(p.name).font(Theme.mono(13, .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text(Self.dateFormat.string(from: p.date)).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(Theme.background)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Renommer") {
                renameText = p.name
                renaming = p
            }
            Button("Dupliquer") {
                state.duplicateProject(id: p.id)
                projects = state.listProjects()
            }
            if p.id != state.projectID {
                Button("Supprimer", role: .destructive) { deleting = p }
            }
        }
    }
}
