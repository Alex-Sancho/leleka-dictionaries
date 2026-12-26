// Each row of `word` holds a word, its part of speech, gender, number and
// plural, the word and the plural small-lettered too for lookups, and how
// often it is met; each row of `translation`, a word's translations into one
// explanation language; each row of `translated`, one of those translations
// leading back to its word. `meta` holds format, language, edition, extract
// date, revision, source and licence. The revision (`revision`) is what the
// builder made of the extract. Also writing a new file, and translations and
// frequencies into a file that stands.

import Foundation
import SQLite3

/// **A dictionary file — the one place that knows its shape**, for the
/// builder that writes it (`Tools/DictionaryBuilder` compiles this file
/// too) and the app that reads it (`FileDictionary`).
///
/// SQLite, read-only on the device: one row per word with its part of
/// speech and, for a noun, gender, number and plural, by the names the
/// app's rules use ("noun", "feminine", "pluralOnly"); each word and
/// plural also small-lettered for a lookup that ignores letter case;
/// a word's translations in `translation`, a row per word and explanation
/// language; the words by their translations in `translated`; what the file
/// is in `meta` — its format, language, edition, the extract's date, its
/// revision, the source and its licence.
public enum DictionaryFile {
    /// Changes when the shape does so that an app reading the shape before
    /// would misread it; a file of another format is not read. A column or a
    /// table added is no other format: it is only not asked for.
    public static let format = 1

    /// **What the builder made of an extract** — changes when the same
    /// extract would become a different file (2 keeps a preposition apart
    /// from "other word", 3 each closed class — pronoun, numeral,
    /// conjunction, interjection, article, 4 adds the words' translations, 5
    /// their English ones, the words by their translations and how often a
    /// word is met), so a file on a device of the same edition and extract is
    /// known for an older one and replaced (`DictionaryShelf.isCurrent`). A
    /// file or an entry with none is the first.
    public static let revision = 5

    /// One word as the file keeps it.
    public struct Entry: Hashable, Sendable {
        public let word: String
        public let partOfSpeech: String
        public let gender: String?
        public let number: String?
        public let plural: String?

        public init(word: String, partOfSpeech: String, gender: String?, number: String?, plural: String?) {
            self.word = word
            self.partOfSpeech = partOfSpeech
            self.gender = gender
            self.number = number
            self.plural = plural
        }
    }

    /// A word's translations into one explanation language, as the file
    /// keeps them: one text, several joined by " | ", the commonest sense
    /// first. The translations of a word into two languages stand one to
    /// one: at the same place, the same sense.
    public struct Translation: Hashable, Sendable {
        public let word: String
        public let text: String

        public init(word: String, text: String) {
            self.word = word
            self.text = text
        }

        /// What joins several translations in one text.
        static let separator = " | "

        /// A kept text's translations apart, in their order.
        static func parted(_ text: String) -> [String] {
            text.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    /// How often a word is met.
    public struct Frequency: Hashable, Sendable {
        public let word: String
        public let timesAMillion: Double

        public init(word: String, timesAMillion: Double) {
            self.word = word
            self.timesAMillion = timesAMillion
        }

        /// As the file keeps it: hundredths of the logarithm, for one word
        /// is commoner than another by how many times, not by how much.
        var kept: Int {
            Int((100 * log10(1 + timesAMillion)).rounded())
        }
    }

    static let schema = """
        create table meta(key text primary key, value text);
        create table word(word text not null, key text not null, part text not null, gender text, number text, plural text, plural_key text, frequency integer);
        create index word_key on word(key);
        create index word_plural on word(plural_key);
        """ + translationSchema

    /// Apart from the rest, for a file made without it.
    static let translationSchema = """
        create table if not exists translation(word text not null, key text not null, language text not null, text text not null);
        create index if not exists translation_key on translation(key, language);
        """

    /// The words by their translations: `word` – the row of the word's first
    /// reading, `place` – the translation's among the word's.
    static let translatedSchema = """
        create table translated(language text not null, key text not null, word integer not null, place integer not null,
                                primary key(language, key, word, place)) without rowid;
        """

    /// The small-lettered form a lookup goes by.
    static func key(_ text: String) -> String {
        text.lowercased()
    }

    /// The form a translation is looked for by: small letters, a hyphen a
    /// space, one kind of apostrophe – two dictionaries write "ice-cream"
    /// and "ice cream", "п’ять" and "п'ять".
    static func translationKey(_ text: String) -> String {
        String(key(text).map { character in
            switch character {
            case "-", "‑": " "
            case "’", "ʼ": "'"
            default: character
            }
        })
    }

    /// Writes a new file — the builder's; one already there is replaced.
    public static func write(_ entries: [Entry], to path: String, meta: [String: String]) throws {
        try? FileManager.default.removeItem(atPath: path)
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else { throw Failure("cannot open \(path)") }
        defer { sqlite3_close(db) }
        try run(db, "begin; " + schema)
        try insert(db, "insert into meta values(?, ?)", rows: meta.sorted { $0.key < $1.key }.map { [$0.key, $0.value] })
        try insert(db, "insert into word values(?, ?, ?, ?, ?, ?, ?, null)", rows: entries.map {
            [$0.word, key($0.word), $0.partOfSpeech, $0.gender, $0.number, $0.plural, $0.plural.map(key)]
        })
        try run(db, "commit; vacuum;")
    }

    /// Writes an explanation language's translations into a file that
    /// stands, in place of those it held for that language, and brings its
    /// revision to the builder's. A translation of a word the file lacks is
    /// left out; how many were written is returned. A file that records its
    /// changes, as the LGPL asks, records this one with `date`.
    @discardableResult
    public static func add(_ translations: [Translation], in language: String, to path: String, date: Date = .now) throws -> Int {
        try change(path, noting: "translations", on: date) { db in
            let words = try firstReadings(db)
            let kept = translations.filter { words[$0.word] != nil }
            try insert(db, "delete from translation where language = ?", rows: [[language]])
            try insert(db, "insert into translation values(?, ?, ?, ?)", rows: kept.map {
                [$0.word, key($0.word), language, $0.text]
            })
            return kept.count
        }
    }

    /// Writes how often the words are met into a file that stands, in place
    /// of what it held; the rest as with translations.
    @discardableResult
    public static func add(_ frequencies: [Frequency], to path: String, date: Date = .now) throws -> Int {
        try change(path, noting: "frequencies", on: date) { db in
            let words = try firstReadings(db)
            let kept = frequencies.compactMap { one in words[one.word].map { (row: $0, one.kept) } }
            try run(db, "update word set frequency = null")
            try insert(db, "update word set frequency = ? where rowid = ?", rows: kept.map { [String($0.1), $0.row] })
            return kept.count
        }
    }

    /// **One change of a file that stands**: its body, the revision and the
    /// note in one transaction, the file compacted, and the words by their
    /// translations made anew – last, for they name words by their rows, and
    /// compacting a file may number its rows anew.
    private static func change(_ path: String, noting what: String, on date: Date, _ body: (OpaquePointer) throws -> Int) throws -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Failure("cannot open \(path)")
        }
        defer { sqlite3_close(db) }
        try run(db, "begin; drop table if exists translated; " + translationSchema)
        if try !rows(db, "select name from pragma_table_info('word')").contains(["frequency"]) {
            try run(db, "alter table word add column frequency integer")
        }
        let written = try body(db)
        try insert(db, "insert or replace into meta values('revision', ?)", rows: [[String(revision)]])
        let note = "\(what) added"
        try insert(db, "update meta set value = value || '; ' || ? where key = 'changes' and instr(value, ?) = 0",
                   rows: [[note + " " + date.formatted(.iso8601.year().month().day()), note]])
        try run(db, "commit; vacuum; begin; " + translatedSchema)
        try insert(db, "insert or ignore into translated values(?, ?, ?, ?)", rows: try wordsByTranslation(db))
        try run(db, "commit")
        return written
    }

    /// The rows of `translated`, in its key's order.
    private static func wordsByTranslation(_ db: OpaquePointer) throws -> [[String?]] {
        let words = try firstReadings(db)
        return try rows(db, "select language, text, word from translation").flatMap { row -> [[String]] in
            guard let language = row[0], let text = row[1], let word = row[2].flatMap({ words[$0] }) else { return [] }
            return Translation.parted(text).enumerated().map { [language, translationKey($1), word, String($0)] }
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// Each word's first row.
    private static func firstReadings(_ db: OpaquePointer) throws -> [String: String] {
        try rows(db, "select word, min(rowid) from word group by word").reduce(into: [:]) { readings, row in
            if let word = row[0] { readings[word] = row[1] }
        }
    }

    /// A question's rows.
    private static func rows(_ db: OpaquePointer, _ sql: String) throws -> [[String?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(statement) }
        var rows: [[String?]] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        return rows
    }

    private static func run(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
    }

    private static func insert(_ db: OpaquePointer, _ sql: String, rows: [[String?]]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(statement) }
        for row in rows {
            for (index, value) in row.enumerated() {
                if let value {
                    sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
                } else {
                    sqlite3_bind_null(statement, Int32(index + 1))
                }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure(String(cString: sqlite3_errmsg(db))) }
            sqlite3_reset(statement)
        }
    }

    /// SQLite copies a bound text at once.
    static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
