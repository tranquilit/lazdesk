# Developer documentation — build and maintenance

The English documentation lives in `developer-docs/`. The public API reference is tied to the exact v0.4.1 source snapshot, including asynchronous remote recording, desktop worker, grouped shortcuts, optional clipboard sync and timing counters.

## Build the requested MkDocs Material site

```sh
python -m pip install -r requirements-docs.txt
python tools/generate_developer_api.py
python -m mkdocs build --strict
python -m mkdocs serve
```

Open the address printed by `mkdocs serve`. Build output is `site/`; `use_directory_urls: false` makes pages individually addressable. This can be hosted on any static host. MkDocs search may require serving over HTTP rather than opening a file directly. No external deployment is performed by this project.

## Included offline HTML site

MkDocs and Material could not be installed in the delivery environment (package resolution/download unavailable). The delivered `site/` was therefore generated from the same Markdown and navigation with `tools/build_docs_offline.py`. This is a separate, explicitly labelled offline renderer, **not an actual Material build**. Open `site/index.html` directly; local search, code copy and page links are implemented without requiring a web server. Browser interaction and visual layout could not be verified because Chromium navigation was blocked by environment policy. The Markdown, Material configuration and dependency pins are ready for a real build, but that build has not been validated here. Running `mkdocs build --strict` replaces the fallback with the actual Material site.

Rebuild the fallback if needed:

```sh
python -m pip install -r requirements-docs-offline.txt
python tools/generate_developer_api.py
python tools/build_docs_offline.py
python tools/check_developer_docs.py
```

## Update the reference

1. Update the authored section of each `developer-docs/reference/*.md` after reviewing implementation changes.
2. Run `python tools/generate_developer_api.py` to refresh exact interface excerpts, source-linked implementation evidence, checksums and copies of example projects.
3. Update guides, options, limitations and the roadmap; regenerate the site and check links. The extracted status/exception inventory is supplemental, not exhaustive control-flow analysis.
4. Compile and execute the relevant Pascal tests on supported targets. Source inspection is not compilation or platform certification.

The `assets/` directory contains exact copies for offline reference, not a second editable implementation. Edit `src/`, `examples/` or `applications/` and regenerate. Compile example projects from the complete repository, not from an isolated website download.
