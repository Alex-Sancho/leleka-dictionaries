// Each row of `word` holds a word, its part of speech, gender, number and
// plural, the word and the plural small-lettered too for lookups; each row of
// `translation`, a word's translations into one explanation language. `meta`
// holds format, language, edition, extract date, revision, source and
// licence. The revision (`revision`) is what the builder made of the extract.
// Also writing a new file, and translations into a file that stands.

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
/// language; what the file is in `meta` — its format, language, edition,
/// the extract's date, its revision, the source and its licence.
public enum DictionaryFile {
    /// Changes when the shape does; a file of another format is not read.
    public static let format = 1

    /// **What the builder made of an extract** — changes when the same
    /// extract would become a different file (2 keeps a preposition apart
    /// from "other word", 3 each closed class — pronoun, numeral,
    /// conjunction, interjection, article, 4 adds the words' translations),
    /// so a file on a device of the same edition and extract is known for an
    /// older one and replaced (`DictionaryShelf.isCurrent`). A file or an
    /// entry with none is the first.
    public static let revision = 4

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
    /// first.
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

    static let schema = """
        create table meta(key text primary key, value text);
        create table word(word text not null, key text not null, part text not null, gender text, number text, plural text, plural_key text);
        create index word_key on word(key);
        create index word_plural on word(plural_key);
        """ + translationSchema

    /// Apart from the rest, for a file made without it.
    static let translationSchema = """
        create table if not exists translation(word text not null, key text not null, language text not null, text text not null);
        create index if not exists translation_key on translation(key, language);
        """

    /// The small-lettered form a lookup goes by.
    static func key(_ text: String) -> String {
        text.lowercased()
    }

    /// Writes a new file — the builder's; one already there is replaced.
    public static func write(_ entries: [Entry], to path: String, meta: [String: String]) throws {
        try? FileManager.default.removeItem(atPath: path)
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else { throw Failure("cannot open \(path)") }
        defer { sqlite3_close(db) }
        try run(db, "begin; " + schema)
        try insert(db, "insert into meta values(?, ?)", rows: meta.sorted { $0.key < $1.key }.map { [$0.key, $0.value] })
        try insert(db, "insert into word values(?, ?, ?, ?, ?, ?, ?)", rows: entries.map {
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
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Failure("cannot open \(path)")
        }
        defer { sqlite3_close(db) }
        let words = try texts(db, "select word from word")
        let kept = translations.filter { words.contains($0.word) }
        try run(db, "begin; " + translationSchema)
        try insert(db, "delete from translation where language = ?", rows: [[language]])
        try insert(db, "insert into translation values(?, ?, ?, ?)", rows: kept.map {
            [$0.word, key($0.word), language, $0.text]
        })
        try insert(db, "insert or replace into meta values('revision', ?)", rows: [[String(revision)]])
        let note = "translations added " + date.formatted(.iso8601.year().month().day())
        try insert(db, "update meta set value = value || '; ' || ? where key = 'changes' and instr(value, 'translations added') = 0",
                   rows: [[note]])
        try run(db, "commit; vacuum;")
        return kept.count
    }

    /// The first column of a question's rows.
    private static func texts(_ db: OpaquePointer, _ sql: String) throws -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(statement) }
        var texts: Set<String> = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0) { texts.insert(String(cString: text)) }
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        return texts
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
