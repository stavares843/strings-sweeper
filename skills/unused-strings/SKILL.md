---
name: unused-strings
description: Find and remove unused localization keys in an iOS or macOS project (.strings, .stringsdict, .xcstrings). Use when the user asks to clean up, audit or find unused, dead or stale localized strings, translation keys or String Catalog entries.
---

# Unused localization keys

You find localization keys that the project no longer uses and remove the ones the user approves. The `strings-sweeper` CLI does the scanning and the file editing. Your job is the part it cannot do: deciding the keys it marks as unsure by reading the code.

Never edit `.strings`, `.stringsdict` or `.xcstrings` files by hand. All removals go through `strings-sweeper --remove`, which writes a `.bak` backup, keeps comments and formatting, and refuses to write a file that would not parse.

## 1. Get the tool

Check `command -v strings-sweeper`. If it is missing, ask the user which install they prefer, then run it:

- Mint: `mint install stavares843/strings-sweeper`
- From source: clone https://github.com/stavares843/strings-sweeper into a temporary folder, run `swift build -c release`, and use `.build/release/strings-sweeper` from there.

Building needs Xcode or a Swift 5.9 or newer toolchain.

## 2. Find the localization files

Unless the user named files, find them yourself and skip build output and dependencies (`.build`, `DerivedData`, `Pods`, `Carthage`, `node_modules`, `.git`):

- `*.strings` inside `*.lproj` folders, except Interface Builder files keyed by object IDs (for example `Main.strings` next to `Main.storyboard`, with keys like `"abc-12-xyz.text"`). Leave those out and say why.
- `*.stringsdict` and `*.xcstrings`.

Include every language, not only the base one. A key removed from `en.lproj` but left in `fr.lproj` is still dead weight.

Pick `--project`: the folder that contains all the code that can use these keys, including app extensions, widgets and local packages. Keys used only by code outside `--project` look unused. If targets live in different folders, use their common parent.

Check that the working tree is clean (`git status`). If it is not, tell the user and suggest committing first, so the removal is one reviewable diff.

## 3. Run a dry run

```sh
strings-sweeper --project <PROJECT> --json <FILE ...>
```

Exit status 1 only means unused keys were found. Exit status 2 is an error: show it and stop.

The JSON has `project`, `sourceFiles` and `files`. Each file has `path`, `used`, `unused`, `unsure`, `ignored`, `removed`, `removedUnsure` and `backup`.

If `sourceFiles` is 0 or suspiciously low for the project, `--project` is wrong. Fix it before going on, because every key would look unused.

## 4. Check the unused keys

`unused` means the key never appears as a whole string literal in the scanned files. Before trusting that, do a quick search for each unused key across the whole repository (not only `--project`), including places the scanner does not read:

- Other targets or packages outside `--project`.
- JSON, YAML or other resources that hold keys (for example a server-driven or config-driven list of keys).
- Keys assembled from parts, such as `"settings." + section`, or enum raw values used as keys (`case title = "screen_title"` counts as a literal, but `rawValue`-built keys from other strings do not).
- Code generated at build time, such as SwiftGen or R.swift output, if the generated files are not checked in. In that case look for the generated accessor name (for example `L10n.Settings.title` for `settings.title`).

Move any key you find in use out of the removal list and note where it is used.

## 5. Decide the unsure keys

`unsure` keys do not appear as plain literals, but an interpolated literal could produce them. For example `Text("Hello \(name)")` looks up `"Hello %@"`, and `NSLocalizedString("color_\(name)", comment: "")` could look up `"color_red"`.

For each unsure key, find the interpolated literals that could produce it and read the surrounding code:

- What values can the interpolated part take? Follow it to an enum, a switch, a constant list, a model field or the server.
- If the possible values are known and closed (for example an enum with cases `red` and `blue`), the key is used only if its value is one of them. `color_green` is dead if there is no `green` case.
- If the value comes from outside the code (server data, user input, a remote config), the key must stay. Say so.
- A format key like `"Hello %@"` matched by `Text("Hello \(name)")` is used: SwiftUI builds exactly that key.

Classify each unsure key as **used** (keep), **dead** (safe to remove) or **unknown** (keep). When in doubt, keep it.

## 6. Report and ask

Show one table per localization file, or one combined table when the files share keys across languages:

| Key | Status | Evidence |
| --- | --- | --- |
| `old_onboarding_title` | unused | no reference anywhere in the repo |
| `color_green` | dead (was unsure) | `Color.swift:12`: `enum Swatch { case red, blue }`, built as `"color_\(swatch)"` |
| `promo_%@` | keep (unsure) | `Promo.swift:40`: value comes from the server response |

Then the counts: how many keys would be removed per file, and how many stay because they are used, unsure or unknown.

Ask the user which keys to remove. Default to all **unused** keys still in the list plus the unsure keys you classified as **dead**. Do not remove anything until they answer.

## 7. Remove

Pass every file again in one run. Unused keys are removed by `--remove`. Each approved dead unsure key needs its own `--remove-unsure KEY`:

```sh
strings-sweeper --project <PROJECT> --remove --json \
  --remove-unsure color_green \
  <FILE ...>
```

To keep an unused key the user wants to keep, add `--ignore <the key>`; it matches by prefix, so pick a value that matches only that key, or use a shared prefix if several keys should stay.

`--remove-unsure` refuses keys that are not unsure, which protects against typos. If the run exits with status 2, show the error and stop.

## 8. Verify

- Run the dry run again. Each file's `unused` should be empty, except keys the user chose to keep.
- `plutil -lint` every changed `.strings` and `.stringsdict` file, and check every changed `.xcstrings` file parses as JSON.
- If the project builds from the command line (`xcodebuild -list` works), offer to build it. Do not run long builds without asking.
- Show `git diff --stat` and tell the user where the `.bak` backups are. Offer to delete the backups once they are happy with the diff.

## Notes

- `.xcstrings` files are rewritten with sorted keys and `" : "` spacing, like Xcode writes them. Warn the user if the diff shows formatting changes.
- A comment above a removed `.strings` entry is kept. Offer to remove comments that now describe nothing.
- Never remove keys from files the user did not ask about, and never touch Interface Builder object ID files.
