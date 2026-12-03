# LazDesk Next — Developer guide

**Version 0.3.9 · Free Pascal / Lazarus · protocol 7 · LDREC001/002**

LazDesk Next is a modular toolkit for desktop capture, image processing, remote sessions and recording. Use the individual interfaces or combine them; the reference server and viewer are applications, not required dependencies.

| I want to… | Start here |
|---|---|
| Produce the first image with only Core | [Quick start](start/quick-start.md) |
| Compile packages and examples in Lazarus | [Installation](start/install.md) |
| Build a remote session step by step | [Complete tutorial](guides/full-session.md) |
| Choose the native backend, codec or transport | [Configuration reference](guides/configuration.md) |
| Capture and replay my desktop | [Recording](guides/recording.md) |
| Look up a method or interface | [Component reference](reference/index.md) |
| Diagnose a problem | [Troubleshooting](technical/troubleshooting.md) |

## Architecture in one minute

```text
Capture -> processors -> frame sinks (preview / PPM)
                     \-> encoder -> encoded sinks (LDREC)
Capture -> remote server -> protocol -> transport -> remote client
             ^                                      | decoder / compositor
             | input / clipboard                    v
             +----------------------------------- frame sink / cursor
```

All session orchestration and native resources have an owner thread. Optional workers handle media computation, not native input or LCL calls. Interface references are reference counted; plain classes must be freed by their owner.

> **Development status.** This guide describes the source snapshot, not a certified release. Pascal compilation, native desktop behavior and GUI execution have not been verified in this environment. See [validation and limitations](technical/validation.md). Do not expose the reference services to untrusted networks before independent testing.

## Build and use the website

The repository includes MkDocs Material configuration (`mkdocs.yml`) and pinned documentation requirements. The delivered site is an explicitly labelled offline HTML export; a genuine Material build requires installing the documentation packages. See [validation](technical/validation.md).

## Documentation conventions

- Exact declarations are extracted from `src/lazdesk.*.pas`; code excerpts omit unrelated declarations. Implementation notes identify explicit checks and status results; exceptions from dependencies and custom implementations can still propagate.
- `lsOk` means success of the specific operation, not necessarily delivery, display or native input acceptance. See [statuses and value types](reference/core.md).
- Paths in examples are relative to the repository root unless stated otherwise. The supplied `.lpi` and `.lpr` projects are the complete versions of the short snippets.
