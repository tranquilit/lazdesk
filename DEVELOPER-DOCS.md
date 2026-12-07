# Developer documentation

English Markdown sources are in `developer-docs/`, with the exact current public unit interfaces generated from `src/`. Start with [installation](developer-docs/start/install.md), [migration](developer-docs/start/migration.md), [SDK integration](developer-docs/guides/sdk.md) and [performance](developer-docs/technical/performance.md). The [roadmap](developer-docs/technical/roadmap.md) distinguishes implemented and outstanding work.

See [coding style](developer-docs/technical/coding-style.md) for Pascal layout, declaration documentation and the source checks.

```sh
python tools/generate_developer_api.py
python -m pip install -r requirements-docs.txt
python -m mkdocs build --strict
```

For a standalone HTML export without Material use `python tools/build_docs_offline.py`; run `python tools/check_developer_docs.py` to verify the snapshots and links. Generated HTML is a distribution artifact, not an independent editable source.
