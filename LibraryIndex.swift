import Foundation

/// Text is normalized once per library refresh, not once per keystroke.
struct LibraryIndex {
    let clips: [Clip]
    private let text: [String: String]
    init(_ clips: [Clip]) {
        self.clips = clips.sorted {
            if $0.song != $1.song { return $0.song.localizedStandardCompare($1.song) == .orderedAscending }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        text = clips.reduce(into: [:]) { $0[$1.path] = Self.fold($1.song + " " + $1.title) }
    }
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func matches(_ clip: Clip, query: String) -> Bool {
        let haystack = fold(clip.song + " " + clip.title)
        return fold(query).split(separator: " ").allSatisfy { haystack.contains($0) }
    }
    func results(query: String, scope: Int, favorites: Set<String>, recent: [String]) -> [Clip] {
        let words = Self.fold(query).split(separator: " ")
        let ranks = recent.enumerated().reduce(into: [String:Int]()) { if $0[$1.element] == nil { $0[$1.element] = $1.offset } }
        let result = clips.filter { clip in
            (scope != 1 || favorites.contains(clip.path)) && (scope != 2 || ranks[clip.path] != nil) &&
            words.allSatisfy { (text[clip.path] ?? "").contains($0) }
        }
        return scope == 2 ? result.sorted { ranks[$0.path,default: Int.max] < ranks[$1.path,default: Int.max] } : result
    }
}

func libraryIndexTests() {
    let clips = [Clip(title: "10 · Intro riff",song: "Master of Puppets",path: "/10",duration: 10),
                 Clip(title: "2 · Verse riff",song: "Master of Puppets",path: "/2",duration: 12),
                 Clip(title: "Solo",song: "Cliffs of Döver",path: "/solo",duration: 9)]
    let index = LibraryIndex(clips)
    func paths(_ q: String, _ scope: Int = 0, _ favorites: Set<String> = [], _ recent: [String] = []) -> [String] {
        index.results(query: q,scope: scope,favorites: favorites,recent: recent).map(\.path)
    }
    precondition(paths("RIFF puppets") == ["/2","/10"])
    precondition(paths("dover solo") == ["/solo"])
    precondition(paths("",1,["/2","/missing"]) == ["/2"])
    precondition(paths("",2,[],["/10","/missing","/solo","/10"]) == ["/10","/solo"])
    precondition(paths("solo",1,["/2"]).isEmpty)
    precondition(paths("riff",2,[],["/10","/solo","/2"]) == ["/10","/2"])
    precondition(LibraryIndex([]).results(query: "",scope: 0,favorites: [],recent: []).isEmpty)
    print("PASS: multiword search, case/diacritic folding, natural section order, favorites, recent ordering/deduplication, combined filters and empty library")
}
