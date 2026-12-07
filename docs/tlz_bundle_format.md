# TLZ / TLCZ bundle format

A bundle (`.tlz` for a timeline, `.tlcz` for a collection) is a ZIP archive
holding one timeline or collection document and the media it refers to.

This document is the specification that `otio-lint-tlz` enforces and that
the library's reader and writer follow (`bundle.zig`, `bundle_lint.zig`).
If you write a bundle reader or writer in another language, use
`otio-lint-tlz` and the conformance corpus (below) as the ground truth.

## What a conforming bundle is

A **conforming** bundle is exactly what the writer (`bundle.write_to_file`)
produces:

1. The entries are in this order: `version.txt`, the content entry, then
   the media entries.
2. `version.txt` holds the bundle format version (see below).
3. The content entry is the document:
   - in a `.tlz`: `content.tla` (TLA text) or `content.tlb` (TLB binary);
   - in a `.tlcz`: `content.tlca` (TLCA text) or `content.tlcb` (TLCB
     binary).
   There is exactly one.
4. Every other entry is a media file named `media/<name>`: directly under
   `media/` (no subdirectories), with names that are unique even when
   compared ASCII case-insensitively.  There are no other entries and no
   directory entries.
5. Every entry is **stored** (compression method 0, not compressed), is not
   encrypted, has equal compressed and uncompressed sizes, and has a correct
   CRC32 in its headers.
6. The data of different entries is different data: the entries' sizes add
   up to at most the size of the file (a crafted archive can make several
   central directory entries point at the same bytes).
7. There are no extra fields, no entry comments and no archive comment.
8. The archive is a plain single-disk ZIP (no ZIP64), and its local file
   headers agree with the central directory (a local header is where the
   central directory says it is and repeats the same version, flags,
   modification time and date, CRC, sizes and name length).
9. Entry names are safe and usable: at most 1023 bytes, made of components
   of at most 255 bytes separated by `/`; not absolute; no empty, `.` or
   `..` component; no backslash and no NUL byte.

Not constrained, because writers and readers ignore them: the timestamps'
values (only that the headers agree), file attributes, the "version made
by" fields, the data descriptor and UTF-8 flags (the writer sets no flags;
an entry that uses a data descriptor must still carry its CRC and sizes in
its headers).

Media URIs in the content that point into the bundle are written as
`media/<name>`; readers return URIs exactly as stored.

## `version.txt`

Text of the form `MAJOR.MINOR.PATCH` (decimal digits, surrounding
whitespace ignored), at most 64 bytes.  The writer writes `1.0.0`.  A
reader accepts any version whose major number is 1 (minor and patch changes
add things readers may ignore) and rejects another major version
(`UnsupportedVersion`) or a malformed file (`InvalidVersion`).  The version
is judged by the reader, not by a rule: any `1.x.y` conforms.

The document inside carries its own schema version, which is separate.

## Rules and codes

`otio-lint-tlz` reports every violation of these rules, each with a stable
code.  Codes are never reused; new rules get new codes.  `otio-lint-tlz
--list-codes` prints the same list.

| Code | Rule |
|------|------|
| `archive_unreadable` | the file has no readable ZIP structure |
| `zip64` | ZIP64 structures are used |
| `archive_comment` | the archive has a comment |
| `bad_entry_name` | an entry name is unsafe or unusable (absolute, backslash, NUL byte, an empty, '.' or '..' component, too long) |
| `directory_entry` | an entry is a directory |
| `unexpected_entry` | an entry is neither version.txt, the content entry nor under media/ |
| `media_subdirectory` | a media entry is in a subdirectory of media/ |
| `duplicate_media_name` | two media entries have the same name (ASCII case-insensitively) |
| `duplicate_entry` | version.txt appears more than once |
| `missing_version_entry` | there is no version.txt |
| `missing_content_entry` | there is no content entry |
| `multiple_content_entries` | there is more than one content entry |
| `wrong_content_kind` | the content entry is of the other kind (timeline vs. collection) |
| `entry_order` | the entries are not in the order version.txt, content, media |
| `compressed_entry` | an entry is compressed |
| `encrypted_entry` | an entry is encrypted |
| `size_mismatch` | an entry's compressed and uncompressed sizes differ |
| `crc_mismatch` | an entry's data does not match its CRC32 |
| `entry_data_unreadable` | an entry's data cannot be read (truncated, or its local header is outside the file or disagrees with the central directory) |
| `overlapping_entries` | entries share data (their declared sizes add up to more than the file holds) |
| `extra_field` | an entry has an extra field |
| `entry_comment` | an entry has a comment |

Problems of different entries are all reported; some problems prevent
others from being seen (with no readable ZIP structure there are no entries
to check).

## The library's reader is more lenient

`bundle.read_from_file` accepts bundles that are not conforming, so that a
bundle repacked by another tool still reads.  Besides the version rule
above, it:

- accepts extra entries, any entry order, comments and extra fields, wrong
  CRCs (CRCs are not verified), duplicate or case-colliding media names and
  media in subdirectories (but see below for extraction);
- rejects, as `InvalidTlzArchive`: a compressed or encrypted entry, an
  unsafe or unusable entry name (the same rule as above), a declared size
  that its data cannot hold (and entries whose declared sizes together
  exceed the file's size), a central directory that overlaps the end
  record, a ZIP64 locator or an entry header outside the file, and a
  truncated or malformed archive;
- checks local headers only for the entries it reads (`version.txt` and the
  content, and every entry when extracting), so a media entry whose local
  header disagrees with the central directory goes unnoticed unless the
  bundle is extracted;
- rejects a missing `version.txt` (`InvalidVersion`) and a missing content
  entry of the right kind (`NoContentFile`);
- when extracting (`extract_to_directory`), also rejects duplicate names,
  names that differ only in ASCII case, and a name used both as a file and
  as a directory, and does not overwrite existing files.

A conforming bundle is accepted by this library's reader; a bundle the
reader accepts is not necessarily conforming.  `otio-lint-tlz` reports both
verdicts.  A reader in another language should accept every conforming
bundle; how lenient it is beyond that is up to it.

## `otio-lint-tlz`

```
otio-lint-tlz [--json] [--quiet] [--list-codes] file.tlz [file.tlcz ...]
```

- Text output: one line per file (`conforming`, or `not conforming` and
  the problems, each with its code, entry and detail), then the reader's
  verdict if it rejects the bundle (with line and column for a text
  document that does not parse).
- `--json`: an array with one object per file:
  `{ "file", "conforming", "problems": [{ "code", "entry", "detail" }],
  "reader": { "accepts", "error", "line", "column" } }`.
- Exit code: 0 if every file conforms, 1 if one does not, 2 for a usage
  error or a file that cannot be read.
- A bundle **conforms** if it has no problems and the reader accepts it.

## Conformance corpus

`test_files/tlz_conformance/` holds small bundles, one per rule and some
valid ones, and `expected.txt` listing for each: the file, whether it
conforms (`yes`/`no`), the codes it violates (comma separated, or `-`), and
the reader's verdict (`accepts` or `rejects:<error>`).

To test another implementation:
- a **linter** must report exactly the listed codes for every file;
- a **reader** must accept every file whose `conforming` column is `yes`;
  for the other files, accepting or rejecting is its choice (the `reader`
  column records what this library's reader does);
- a **writer** must produce bundles that `otio-lint-tlz` reports as
  conforming.

The corpus is generated by `src/opentimelineio/serialization/tlz_corpus.zig`
(`zig build run-gen-tlz-corpus`), and a test keeps the checked-in files in
sync with the generator and with what the linter says.  The `expected.txt`
codes of the non-conforming files come from the generator's table, not from
the linter's output.
