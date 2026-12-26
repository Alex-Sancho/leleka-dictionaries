// **How often a language's words are met, read from their file**
// (`Frequency/<language>.tsv.lzma`, unpacked): a line a word — the word as
// the dictionary writes it, a tab, and its times a million
// (`DictionaryFile.Frequency`). A line of any other shape stops the build,
// as a translation's does (`Translations`).

enum Frequencies {
    static func read(_ lines: Lines) -> [DictionaryFile.Frequency] {
        lines.map { line in
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count == 2, !cells[0].isEmpty, let times = Double(cells[1]), times >= 0, times.isFinite else {
                refuse("✗ not a frequency line: \(line)\n")
            }
            return DictionaryFile.Frequency(word: cells[0], timesAMillion: times)
        }
    }
}
