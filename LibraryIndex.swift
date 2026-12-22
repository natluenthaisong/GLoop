import Foundation

/// One snapshot for both library views. The sidebar follows import order, while
/// the browser sorts sections naturally. Empty searches need no text processing.
final class LibraryIndex {
    private let clips: [Clip]
    private lazy var sorted = clips.sorted {
        if $0.song != $1.song { return $0.song.localizedStandardCompare($1.song) == .orderedAscending }
        return $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }
    private lazy var text = clips.reduce(into: [String: String]()) {
        $0[$1.path] = Self.fold($1.song + " " + $1.title)
    }
    private lazy var byPath = Dictionary(clips.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    private(set) lazy var songs = Set(clips.map(\.song)).sorted()
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let separators = CharacterSet.alphanumerics.inverted

    init(_ clips: [Clip]) { self.clips = clips }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func matching(_ candidates: [Clip], query: String) -> [Clip] {
        guard !query.isEmpty else { return candidates }
        let words = Self.fold(query).split(separator: " ")
        guard !words.isEmpty else { return candidates }
        return candidates.filter { clip in
            let label = text[clip.path] ?? ""
            return words.allSatisfy { label.contains($0) }
        }
    }

    func sidebar(query: String, song: String?) -> [Clip] {
        let candidates = song.map { name in clips.filter { $0.song == name } } ?? clips
        return matching(candidates, query: query)
    }

    func results(query: String, scope: Int, favorites: Set<String>, recent: @autoclosure () -> [String]) -> [Clip] {
        switch scope {
        case 1:
            return matching(sorted.filter { favorites.contains($0.path) }, query: query)
        case 2:
            var seen = Set<String>()
            let ordered = recent().filter { seen.insert($0).inserted }.compactMap { byPath[$0] }
            return matching(ordered, query: query)
        default:
            return matching(sorted, query: query)
        }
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
    precondition(index.sidebar(query: "ＲＩＦＦ  puppets", song: nil).map(\.path) == ["/10", "/2"])
    precondition(index.sidebar(query: "verse", song: "Cliffs of Döver").isEmpty)
    precondition(index.sidebar(query: " · ", song: nil) == clips)
    precondition(index.sidebar(query: "dover", song: "Cliffs of Döver") == [clips[2]])
    print("PASS: multiword search, case/diacritic folding, natural section order, favorites, recent ordering/deduplication, combined filters and empty library")
}
