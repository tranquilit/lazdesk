# Coding style

LazDesk uses Free Pascal in ObjFPC mode. Its Pascal source layout and declaration
comments follow the conventions found in mORMot2, particularly the public
interfaces in `mormot.net.tunnel.pas` and the coding guidance in `CLAUDE.md` at
revision `883701d6ac32a7d4394298538bcc5638abc50e49`.

This is a repository convention inspired by mORMot2, not a claim that Free
Pascal has a single mandatory formatting standard. Match existing identifiers
and surrounding conventions. Do not rename exported types, native ABI symbols,
fields, parameters or method names solely to change their capitalization.

## Pascal layout

- Indent by two spaces; do not use tabs for indentation.
- Prefer one unit per line in `uses` clauses, preserving order and conditional
  compilation. Keep grouped formal parameters where they improve readability.
- Put `begin`, `end`, `try`, `except`, `finally` and `repeat` on their own lines.
  Align a block with its controlling statement and indent its body by two spaces.
- Prefer one executable statement per line. Put local `var`, `const` and `type`
  declarations in their own sections.
- Use spaces around assignment and binary operators, after commas and after a
  declaration colon. Avoid padding the inside of parentheses or array indexes.
- Separate routine implementations and unrelated type declarations with blank
  lines. Wrap long declarations at meaningful argument or expression boundaries.
- Preserve compiler directives, evaluation order, calling conventions,
  visibility, strings, conditional branches and the order of declarations.

For example, the transport contract is documented directly in its interface:

```pascal
  /// Reliable, ordered messages. Receive is nonblocking; Send may block on
  // an adapter's documented I/O timeout. lsOk = accepted, not delivered.
  ILdTransport = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1C}']
    /// Submit a complete ordered message; lsOk means accepted, not necessarily delivered.
    function Send(const Data: RawByteString): TLdStatus;
    /// Retrieve one message without waiting for network data; lsAgain indicates no available
    // message.
    function Receive(out Data: RawByteString): TLdStatus;
```

## Declaration documentation

Write concise English `///` comments immediately before public types,
constants, functions, procedures, constructors, destructors and properties.
Use `//` for a continuation, and `// -` for an additional contract point,
precondition or warning. Include the relevant units, return statuses, ownership,
thread requirements, lifetime or failure behavior when they are not obvious.
Document important internal limits and nontrivial internal contracts as well.

Avoid repeating the signature or describing the implementation line by line.
An interface should establish a contract; implementation comments should explain
why a particular constraint exists, especially for revocation, cryptographic
validation, concurrent access, memory ownership and native ABI compatibility.
Do not delete those comments just to reduce the line count. Keep identifiers,
assertions and type structure expressive. Avoid adding comments to obvious local
variables or every trivial private helper. Keep new documentation in ASCII when
practical, preserving existing source text and upstream notices.

## Native and generated code

C, C++ and Objective-C sources follow `native/.clang-format`, not Pascal rules.
Maintain native ABI declarations and licensing notices. The formatting tool below
covers Pascal units, programs and include files under `src`, `applications`,
`examples`, `tests`, `benchmarks` and `packages`. It does not rewrite native or
Python code, project XML, or generated documentation snapshots. Regenerate
snapshots from the authoritative sources instead of editing them by hand.

## Checks and maintenance

```sh
python tools/format_pascal.py
python tools/format_pascal.py --check
python tools/check_api_docs.py
python -m unittest discover -s tests -p 'test_*.py'
python tools/check_sources.py --mormot /path/to/mORMot2-master
python tools/generate_developer_api.py
python tools/build_docs_offline.py
python tools/check_developer_docs.py
```

`format_pascal.py` is a conservative layout normalizer, not a complete Pascal
parser or compiler. It verifies the complete non-whitespace token stream,
including comments and directives, before writing. It leaves complex
conditional/multiline constructs to the author; review the resulting diff.
`check_api_docs.py` inventories recognized interface declarations using the
repository's layout; it does not prove complete semantic documentation coverage.
CI checks both tools. Compile and execute the relevant Pascal and native tests
before approving a change; layout and declaration checks alone cannot prove
correctness.
