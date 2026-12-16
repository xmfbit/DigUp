import AppKit
import DigUpKit
import SwiftUI

/// Editing the operators in the field and using the controls are two ways to edit one query.
struct SearchFilters: View {
    @Bindable var search: SearchModel
    let app: AppController
    @State private var indexedTypes: [String] = []

    private var query: SearchQuery { search.parsed }
    private var common: [String] {
        search.isCode ? ["py", "swift", "cpp", "js", "ts", "go"] : ["pdf", "md", "txt", "docx", "png", "jpg"]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Advanced Search").font(.headline)
                Spacer()
                Button("Reset") { search.setFilters(types: [], folders: []) }
                    .buttonStyle(.link)
                    .disabled(!query.hasFilters)
                    .help("Clear file types and folders")
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    section("File types", icon: "doc.on.doc")
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(common + query.extensions.filter { !common.contains($0) }, id: \.self) { ext in
                            let active = query.extensions.contains(ext)
                            Button { toggle(ext) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: active ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                    Text(ext.isEmpty ? "…" : ext.uppercased())
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                    let other = indexedTypes.filter { !common.contains($0) && !query.extensions.contains($0) }
                    if !other.isEmpty {
                        Menu("More file types") {
                            ForEach(other, id: \.self) { ext in
                                Button(ext.uppercased()) { toggle(ext) }
                            }
                        }
                        .controlSize(.small)
                    }
                    Divider()
                    section("Folders", icon: "folder")
                    if query.folders.isEmpty {
                        Text("All indexed folders").foregroundStyle(.secondary)
                    } else {
                        ForEach(query.folders, id: \.self) { path in
                            HStack(spacing: 6) {
                                Text(path.isEmpty ? "…" : path)
                                    .lineLimit(1).truncationMode(.middle).help(path)
                                Spacer(minLength: 0)
                                Button {
                                    search.setFilters(types: query.extensions, folders: query.folders.filter { $0 != path })
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain).help("Remove folder")
                            }
                        }
                    }
                    Button {
                        app.pickFolders(for: search.field?.window, prompt: "Search Here") { urls in
                            guard !urls.isEmpty else { return }
                            var folders = query.folders.filter { !$0.isEmpty }
                            for url in urls {
                                let path = tildePath(url.path)
                                if !folders.contains(path) { folders.append(path) }
                            }
                            search.setFilters(types: query.extensions, folders: folders)
                        }
                    } label: {
                        Label("Choose Folders…", systemImage: "folder.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    Text("Includes indexed files in subfolders. Your indexing settings stay the same.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    section("Search tips", icon: "lightbulb")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("filetype:pdf,md")
                        Text("in:~/Downloads")
                        Text(verbatim: "\"exact phrase\"")
                    }
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 12))
        .frame(width: 210)
        .background(Color.primary.opacity(0.025))
        .task(id: search.isCode) {
            let types = await app.engine.indexedExtensions(code: search.isCode)
            if !Task.isCancelled { indexedTypes = types }
        }
    }

    private func section(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 12, weight: .semibold))
    }

    private func toggle(_ ext: String) {
        var types = query.extensions.filter { !$0.isEmpty && $0 != ext }
        if !query.extensions.contains(ext) { types.append(ext) }
        search.setFilters(types: types, folders: query.folders)
    }
}
