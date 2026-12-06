# CLAUDE.md

A Swift package and CLI (`strings-sweeper`) that finds and optionally removes unused localization keys in `.strings`, `.stringsdict` and `.xcstrings` files. The repo is also a Claude Code plugin marketplace (`unused-strings` plugin).

## Run the tests

CI (`.github/workflows/ci.yml`) runs on macos-26 for pushes to main and pull requests:

```
swift build
swift test
```

Tests use the fixture project in `Tests/StringsSweeperKitTests/Fixtures`. Swift tools version is 5.9, platform macOS 12.

A second CI job, `mint-install`, runs `mint install <repo>@<commit>` and then `strings-sweeper --help`, to check the Mint install from the README still works.

## Releases

Versions are git tags (v1.0.0, v1.0.1, v1.1.0). There is no release workflow. Users install with `mint install stavares843/strings-sweeper` or build from source. The plugin version is in `.claude-plugin/plugin.json`.

## Rules

- Default is a dry run. Nothing is changed unless `--remove` is passed.
- Unsure keys are never removed, except ones named with `--remove-unsure`.
- `--remove` saves `FILE.bak` first, re-parses the result and writes nothing if the keys do not match. It refuses to run when no source files were found.
- Exit codes: 0 no unused keys left, 1 unused keys found, 2 error.
