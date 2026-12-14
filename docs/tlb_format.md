# TLB / TLCB binary format

The binary encoding of timelines (`.tlb`) and collections (`.tlcb`): the
same schema types and file views as the TLA text format
(`src/opentimelineio/serialization/file_views.zig`), written by reflection
(`tlb_reflect.zig`) on top of the byte primitives in `tlb_wire.zig`.  The
codec is `binary.zig`.  This document is the specification of format
version 2.

Version 1 files were FlatBuffers.  They cannot be read
(`error.LegacyFlatBuffersFormat`): regenerate them from their TLA text or
OTIO source (`otiocat in.tla out.tlb`).

## File layout

```
offset  size  content
0       4     magic: "OTLB" (timeline) or "TLCB" (collection)
4       4     format version, u32 big-endian (2)
8       8     metadata offset, u64 big-endian: where the metadata segment
              starts, or 0 if there is none
16      ...   the document: a struct block (see below)
...     ...   the metadata segment (a metadata object), if any
```

- The document runs from byte 16 to the metadata offset (or to the end of
  the file if the offset is 0).  A metadata offset that is 16 or less, or
  that is not inside the file, is treated as "no metadata segment".
- Readers that do not want metadata never touch the metadata segment.
- A reader rejects: a file shorter than the header, a wrong magic number
  (`InvalidData`), the FlatBuffers format (magic `OTFB`, or collections with
  format version 1: `LegacyFlatBuffersFormat`), and any other format version
  than 2 (`UnsupportedVersion`).

## Wire primitives

All integers are unsigned LEB128 varints (at most 10 bytes) unless stated.

| Kind | Encoding |
|------|----------|
| unsigned integer | varint |
| signed integer | zigzag (`(n << 1) ^ (n >> 63)`), then varint |
| bool | varint 0 or 1 |
| `f64` (and `f32`, widened) | 8 bytes, little-endian IEEE 754 (NaN and infinities included) |
| string / bytes | varint length, then the bytes |
| block | varint length, then that many bytes |

Varints need not be canonical when reading (the writer always emits the
shortest form).

## Values

Values are encoded by type, with no type information in the stream:

| Type | Encoding |
|------|----------|
| bool, integers | as above (integers up to 64 bits) |
| float | 8 bytes |
| enum | varint: the index of the tag in the enum's declaration order |
| optional (outside a struct field) | varint 0 (null), or 1 followed by the value |
| string (`[]const u8`) | length-prefixed bytes |
| list (slice) | varint count, then the items |
| fixed array | the items, without a count |
| pointer | the value it points to |
| union | varint tag index (declaration order), then the payload (nothing for `void`) |
| struct | a block of fields (see below) |
| metadata value | tagged tree (see below) |

### Structs

A struct is a block (varint length, then the body).  The body is a sequence
of fields, each a varint **key** followed by the value:

```
key = field index << 2 | wire type
```

- The field index is the position of the field in the struct declaration
  (of the *file view* type, where the format defines one).
- Wire type 0 (varint): bool, integers, enums.  The value is a varint.
- Wire type 1 (fixed64): floats.  The value is 8 bytes.
- Wire type 2 (length-delimited): everything else.  The value is a varint
  length followed by that many bytes.  Strings and structs are already
  length-prefixed; lists, arrays, unions and metadata are wrapped in a
  block.
- Wire type 3 is invalid.

Rules:

- A field that is null (optional) or at its declared default is omitted;
  a field not present reads as its default (or null).  A required field
  (no default, not optional) that is missing is an error (`MissingField`).
- Fields may appear in any order; a field that appears twice is an error
  (`DuplicateField`).  Writers emit them in index order.
- **Unknown fields are skipped** (by wire type), so a document written by a
  newer version that appended fields can be read by this one.  A known field
  with the wrong wire type is an error (`InvalidValue`).
- Optional fields hold the inner value directly (no presence byte).

### Metadata values

`std.json.Value` restricted to object, array, string, integer, float, bool
and null (never `number_string`).  Encoded as a varint tag followed by:

| Tag | Value | Payload |
|-----|-------|---------|
| 0 | null | none |
| 1 | false | none |
| 2 | true | none |
| 3 | integer | zigzag varint |
| 4 | float | 8 bytes |
| 5 | string | length-prefixed bytes |
| 6 | array | varint count, then the values |
| 7 | object | varint count, then (length-prefixed key, value) pairs, in order; keys are unique |

## Document and metadata segment

The document is a struct block (`TimelineDoc` or `CollectionDoc` in
`binary.zig`):

- timeline: `schema_version` (u32), `name`, `tracks`,
  `discrete_space_partitions`, `markers`
- collection: `schema_version` (u32), `name`, `description`, `children`

`schema_version` is the field with index 0, so a reader can read it before
anything else (`tlb_reflect.root_field_varint`) and report a newer document
as such.

Clips and markers carry their metadata by content hash (`metadata_hash`)
or inline (see `file_views.zig`).  Unlike TLA, where the hash is a string of
16 hex digits, TLB stores it as a `u64` varint (at most 10 bytes instead of
17).  The metadata segment, when there is one, is a metadata object (tag 7)
mapping each hash, as its 16 lowercase hex digit string, to its value;
entries that no clip or marker references are the root timeline's or
collection's own metadata (`metadata_map.zig`).

## Evolution and the layout freeze

Field indices and enum/union tag indices are positions in the declarations,
so the layout is **append-only**: appending a field to a struct, or a tag to
an enum or union, keeps older files readable.  Moving, removing, inserting in
the middle, or changing the type of a field breaks every existing file and
needs a format/schema version bump.

`src/opentimelineio/serialization/tlb_layout.golden.txt` records the index,
name and wire type of every field of every reachable type; the test
`tlb: the binary layout of every type is frozen (append-only)` compares the
current layout (`tlb_reflect.layout`) with it.  Update the golden file only
for appended fields.

The schema version of the document root (`versioning.CURRENT_SCHEMA_VERSION`)
and `binary.OLDEST_READABLE_SCHEMA_VERSION` decide which documents are
readable; older versions cannot be written as TLB.

## Reading hostile input

Readers treat the file as untrusted (`tlb_wire.Reader`):

- every length and count is checked against the bytes that remain before
  anything is allocated (a list of `n` items needs at least `n` bytes);
- varints longer than 10 bytes, or that do not fit in 64 bits, are rejected;
- nesting is limited to `MAX_DEPTH` (256) levels: every struct block, every
  wrapped field (list, array, union, metadata) and every list or metadata
  container counts one, so a composition inside a composition costs about
  three, and roughly 80 levels of nested compositions can be read;
- a list's items are parsed one at a time and the list grows with them (a
  count in the file only has to fit the remaining bytes), and the space
  reserved up front for metadata arrays and objects is capped at 1024
  entries;
- blocks are read through their own bounded reader, so a value cannot run
  past the block that contains it, and a block that is not consumed
  completely is an error (`TrailingData`);
- a document must be consumed completely.

Strings in a parsed document point into the input; the codec deep-copies the
result so that it owns its memory.
