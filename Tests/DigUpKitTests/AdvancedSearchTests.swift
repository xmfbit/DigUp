import Foundation
import Testing
@testable import DigUpKit

@Suite struct AdvancedSearchTests {
    @Test func editingTheSidebarPreservesTextAndQuotes() {
        let raw = #"FileType:.PDF,md in:"~/My Notes" train “Design Agent” filetype:pdf in:~/Books"#
        let query = SearchQuery(raw)
        #expect(query.extensions == ["pdf", "md"])
        #expect(query.folders == ["~/My Notes", "~/Books"])
        #expect(query.text == "train Design Agent")
        #expect(query.phrases == ["Design Agent"])
        #expect(query.freeText == "train")
        let cleared = query.replacingFilters(extensions: [], folders: [])
        #expect(cleared == "train “Design Agent”")
        let restored = SearchQuery(cleared).replacingFilters(extensions: query.extensions, folders: query.folders)
        #expect(SearchQuery(restored).folders == query.folders)
        #expect(SearchQuery(restored).extensions == query.extensions)
        let path = #"/notes/"QDA" papers"#
        #expect(SearchQuery(query.replacingFilters(extensions: [], folders: [path])).folders == [path])
        #expect(SearchQuery(#""filetype:pdf in:~" "#).phrases == ["filetype:pdf in:~"])
        #expect(SearchQuery(#""design"#).phrases.isEmpty)
        #expect(SearchQuery("https://example.com foo:bar").text == "https://example.com foo:bar")
    }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DigUpTests-\(UUID().uuidString)")

    func add(_ store: IndexStore, _ id: UInt64, _ path: String, _ body: String,
             vector: [Float]? = nil) throws -> Int64 {
        let kind: FileKind = path.lowercased().hasSuffix(".pdf") ? .pdf : .doc
        let file = try store.insert(Candidate(path: path, kind: kind, size: 42, mtime: Double(id), inode: id, device: 1))
        try store.addSegment(file: file, kind: kind == .pdf ? .page : .chunk, modality: .text,
                             loc: 1, text: body, vector: vector)
        return file
    }

    @Test func scopedBeforeLimitsAndIndependentAcrossQueries() throws {
        let store = try IndexStore(directory: folder)
        let outside = try add(store, 1, "/My Notes-old/foo.pdf", "invoice")
        let wrong = try add(store, 2, "/My Notes/foo.md", "invoice")
        try store.db.transaction {
            for i in 0..<1010 {
                try store.addSegment(file: i.isMultiple(of: 2) ? wrong : outside, kind: .chunk,
                                     modality: .text, text: "invoice")
            }
        }
        _ = try add(store, 3, "/My Notes/sub/foo.PDF", "very long document with invoices and grokipedia")
        _ = try add(store, 4, "/other/foo.txt", "invoice grok")
        let searcher = try Searcher(store: store, loadVectors: false)
        for word in ["invoice", "grok"] {
            let q = #"in:"/My Notes" filetype:pdf "# + word
            #expect(try searcher.search(q, queryVector: nil, limit: 1).map(\.path) == ["/My Notes/sub/foo.PDF"])
        }
        #expect(try searcher.search("filetype:pdf,txt", queryVector: nil, limit: 2).map(\.path)
                == ["/other/foo.txt", "/My Notes/sub/foo.PDF"])
        #expect(try searcher.search("invoice filetype:pdf", queryVector: nil, kinds: [.doc]).isEmpty)
        #expect(try searcher.search("invoice filetype:", queryVector: nil).isEmpty)
        #expect(try searcher.search("invoice in:", queryVector: nil).isEmpty)
        #expect(try searcher.search("filetype:%", queryVector: nil).isEmpty)
        // Only the scoped search expands the missing word to a prefix.
        #expect(try searcher.search("grok", queryVector: nil).map(\.path) == ["/other/foo.txt"])
        store.scope = ["/other"]
        let scoped = try Searcher(store: store)
        #expect(try scoped.search("in:/other in:/My filetype:txt", queryVector: nil).count == 1)
        #expect(try scoped.search("in:/My filetype:txt", queryVector: nil).isEmpty)
        #expect(try store.indexedExtensions() == ["txt"])
    }

    @Test func strictPhrasesAreVerifiedAndCannotBeBypassedByMeaning() throws {
        let store = try IndexStore(directory: folder)
        let vector = FakeEmbedder.vector(for: "strong")
        let target = try add(store, 1, "/notes/a.md", "A generic AI agent. Other words here.", vector: vector)
        try store.addSegment(file: target, kind: .chunk, modality: .text, loc: 2,
                             text: "QDA（Quantization  Design\nAgent）")
        for (i, body) in ["quantization design agents", "quantization-design agent",
                          "design quantization agent", "quantization by design agent",
                          "quantization design agént", "quantization design agentic"].enumerated() {
            _ = try add(store, UInt64(i + 2), "/notes/\(i).md", body, vector: vector)
        }
        _ = try add(store, 10, "/notes/quantization design agent/b.md", "about design")
        _ = try add(store, 11, "/other/B.PDF", "Quantization Design Agent")
        _ = try add(store, 12, "/notes/Quantization Design Agent.txt", "something else")
        let searcher = try Searcher(store: store)
        let quoted = #""quantization design agent""#
        for embedding: [Float]? in [nil, vector] {
            let hits = try searcher.search(quoted + " in:/notes filetype:md", queryVector: embedding,
                                           zGate: -100, prefixLast: true)
            #expect(hits.map(\.path) == ["/notes/a.md"])
            #expect(hits.first?.loc == 2)
            #expect(hits.first?.excerpt?.contains("«Quantization Design Agent»") == true)
            #expect(try searcher.search(quoted + " “generic AI” optional", queryVector: embedding).count == 1)
            #expect(try searcher.search(quoted + " “never present”", queryVector: embedding, zGate: -100).isEmpty)
            #expect(try searcher.search(quoted, queryVector: embedding).count == 3)
            #expect(try searcher.search("topic in:/other filetype:md", queryVector: embedding, zGate: -100).isEmpty)
        }
    }

    @Test func mixedPhrasesKeepLatinWordBoundariesAtEitherEnd() throws {
        let store = try IndexStore(directory: folder)
        _ = try add(store, 1, "/notes/a.md", "我们发布量化设计 AGENT。AI 量化设计工具。")
        _ = try add(store, 2, "/notes/b.md", "我们发布量化设计 Agents。OpenAI 量化设计工具。")
        let searcher = try Searcher(store: store)
        for q in [#""量化设计 Agent""#, #""AI 量化设计""#] {
            let hits = try searcher.search(q, queryVector: nil)
            #expect(hits.map(\.path) == ["/notes/a.md"])
        }
    }

    @Test func punctuationOnlyPhrasesAllowWhitespaceButRequireBothParts() throws {
        let store = try IndexStore(directory: folder)
        _ = try add(store, 1, "/notes/a.md", "section ---\n--- end")
        _ = try add(store, 2, "/notes/b.md", "section --- end")
        let hits = try Searcher(store: store).search(#""---  ---""#, queryVector: nil)
        #expect(hits.map(\.path) == ["/notes/a.md"])
    }

    @Test func punctuationStopwordsAndChineseAreLiteral() throws {
        let store = try IndexStore(directory: folder)
        _ = try add(store, 1, "/notes/a.md", "我们发布量化设计工具。 We design for the agent. C++ (v2).")
        _ = try add(store, 2, "/notes/b.md", "We design the agent. C (v2).")
        let searcher = try Searcher(store: store)
        for q in [#""量化设计""#, #""design for the agent""#, #""C++ (v2)""#, #""for""#] {
            #expect(try searcher.search(q, queryVector: nil).map(\.path) == ["/notes/a.md"])
        }
    }
}
