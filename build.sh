#!/bin/bash
#
# Makes Leleka's Ukrainian or Romanian dictionary file, as the app's own
# build does.
#
#   ./build.sh uk
#   ./build.sh ro <raw-wiktextract-data.jsonl.gz>
#
# Ukrainian is made from VESUM's package in `source/` alone. Romanian is
# made from the English Wiktionary's Romanian entries first – kaikki.org's
# extract of the English Wiktionary (kaikki.org/dictionary/rawdata.html,
# about 3 GB; Leleka's file used the extract of 30 October 2026) – and
# LanguageTool's Romanian dictionary in `source/`, which adds the words
# the English Wiktionary lacks; then the words' translations into English
# and Ukrainian in `translations/`, and how often the words are met in
# `frequency/`, are written into the file.
#
# Needs macOS with Xcode or its command line tools (swiftc, SQLite,
# compression_tool). Writes `out/<language>.sqlite` and
# `out/<language>.sqlite.lzma`, the file compressed as Leleka carries it;
# the files in `dictionary/` are the ones Leleka downloads. A Ukrainian
# file made again holds the same words; it differs in what its `meta`
# table records – the date ("changes") and the builder's revision, 3 in
# Leleka's file, made before translations – and has an empty table for
# translations and an empty column for how often a word is met. A Romanian
# one differs in the dates, and where a later Wiktionary extract differs.
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/out"
LANGUAGE="${1:-}"
mkdir -p "$OUT"

echo "▸ building the tools"
xcrun swiftc -O "$HERE/tools/MorfologikDump/main.swift" -o "$OUT/dump"
xcrun swiftc -O "$HERE"/tools/DictionaryBuilder/*.swift -o "$OUT/build"

case "$LANGUAGE" in
  uk)
    echo "▸ reading VESUM's automaton"
    unzip -p "$HERE/source/morfologik-ukrainian-lt-6.6.9.jar" org/languagetool/resource/uk/ukrainian.dict > "$OUT/ukrainian.dict"
    "$OUT/dump" "$OUT/ukrainian.dict" | "$OUT/build" uk vesum "$OUT/uk.sqlite" 2025-06-10
    ;;
  ro)
    EXTRACT="${2:-}"
    [ -f "$EXTRACT" ] || { echo "✗ give the English Wiktionary's extract: ./build.sh ro <raw-wiktextract-data.jsonl.gz>"; exit 2; }
    echo "▸ reading the English Wiktionary's Romanian, then LanguageTool's automaton"
    PIPES="$(mktemp -d)"
    trap 'rm -rf "$PIPES"' EXIT
    mkfifo "$PIPES/en" "$PIPES/lt"
    gzip -dc "$EXTRACT" > "$PIPES/en" &
    "$OUT/dump" "$HERE/source/romanian.dict" > "$PIPES/lt" &
    "$OUT/build" ro en+languagetool-ro "$OUT/ro.sqlite" 2026-10-30 "$PIPES/en" "$PIPES/lt"
    wait
    echo "▸ writing the translations and how often the words are met"
    for explanation in en uk; do
      compression_tool -decode -a lzma -i "$HERE/translations/ro-$explanation.tsv.lzma" | "$OUT/build" translations "$explanation" "$OUT/ro.sqlite"
    done
    compression_tool -decode -a lzma -i "$HERE/frequency/ro.tsv.lzma" | "$OUT/build" frequencies "$OUT/ro.sqlite"
    ;;
  *)
    sed -n '6,7p' "$0"; exit 2
    ;;
esac

rm -f "$OUT/$LANGUAGE.sqlite.lzma"
compression_tool -encode -a lzma -i "$OUT/$LANGUAGE.sqlite" -o "$OUT/$LANGUAGE.sqlite.lzma"
echo "▸ $OUT/$LANGUAGE.sqlite, $OUT/$LANGUAGE.sqlite.lzma"
