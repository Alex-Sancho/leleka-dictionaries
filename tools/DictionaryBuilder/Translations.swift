// **A language's translations read from their file**
// (`Translations/<language>-<explanation language>.tsv.lzma`, unpacked): a
// line a word — the word as the dictionary writes it, a tab, and its
// translations (`DictionaryFile.Translation`). A line of any other shape
// stops the build, so a damaged file never becomes a smaller dictionary.

enum Translations {
    static func read(_ lines: Lines) -> [DictionaryFile.Translation] {
        lines.map { line in
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count == 2, !cells[0].isEmpty, !cells[1].isEmpty else {
                refuse("✗ not a translation line: \(line)\n")
            }
            return DictionaryFile.Translation(word: cells[0], text: cells[1])
        }
    }
}
