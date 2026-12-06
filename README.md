<p align="center">
<img width="608" alt="strings-sweeper logo" src="https://github.com/stavares843/strings-sweeper/assets/29093946/f66656ed-49e8-499d-add0-ee967c98d864">
</p>

<p align="center">Find and optionally remove unused localization keys in iOS and macOS projects.</p>

<p align="center">
   <a href="/LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg?style=flat" /></a>
   <a href="https://swiftpackageindex.com/stavares843/strings-sweeper"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstavares843%2Fstrings-sweeper%2Fbadge%3Ftype%3Dswift-versions" alt="Swift versions" /></a>
   <a href="https://swiftpackageindex.com/stavares843/strings-sweeper"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstavares843%2Fstrings-sweeper%2Fbadge%3Ftype%3Dplatforms" alt="Platforms" /></a>
</p>

## What it does

`strings-sweeper` reads your localization files, scans your project's source files for string literals, and sorts every key into one of three groups:

- **used**: the key appears as a whole string literal somewhere in the project.
- **unused**: the key does not appear anywhere. These are the ones `--remove` deletes.
- **unsure**: the key does not appear as a plain literal, but an interpolated literal could produce it. For example `Text("Hello \(name)")` looks up `"Hello %@"`, and `NSLocalizedString("color_\(name)", comment: "")` could look up `"color_red"`. These are reported but never removed.

Supported localization files: `.strings`, `.stringsdict` and `.xcstrings` (String Catalogs).

Scanned source files: `.swift`, `.m`, `.mm`, `.h`, `.storyboard`, `.xib` and `.plist` (keys and values of `Info.plist` and similar count as used, so `InfoPlist.strings` works). The folders `.build`, `DerivedData`, `Pods`, `Carthage`, `node_modules` and `.git` are skipped.

By default it only lists keys. Nothing is changed unless you pass `--remove`.

## Install

Build from source (needs Xcode or a Swift 5.9+ toolchain):

```sh
git clone https://github.com/stavares843/strings-sweeper.git
cd strings-sweeper
swift build -c release
cp .build/release/strings-sweeper /usr/local/bin/
```

With [Mint](https://github.com/yonaskolb/Mint):

```sh
mint install stavares843/strings-sweeper
```

## Usage

```
strings-sweeper [--project PATH] [--remove] [--remove-unsure KEY ...] [--ignore PREFIX ...] [--json] <file ...>
```

| Option | What it does |
| --- | --- |
| `--project PATH` | Folder to scan for source files. Defaults to the current directory, so either run it from your project root or pass this. |
| `--remove` | Remove the unused keys. Each file is saved as `FILE.bak` first. |
| `--remove-unsure KEY` | With `--remove`, also remove this unsure key, once you have checked that nothing builds it. Refuses keys that are not unsure. Can be repeated. |
| `--ignore PREFIX` | Skip keys starting with `PREFIX`, for keys built at runtime. Can be repeated. |
| `--json` | Print the result as JSON. |

Examples:

```sh
# List unused keys in one file
strings-sweeper --project MyApp MyApp/en.lproj/Localizable.strings

# Check several files, ignoring keys built at runtime
strings-sweeper --project MyApp --ignore toast_ \
  MyApp/en.lproj/Localizable.strings MyApp/Localizable.stringsdict MyApp/Localizable.xcstrings

# Remove the unused keys (review the list first)
strings-sweeper --project MyApp --remove MyApp/en.lproj/Localizable.strings

# Machine-readable output
strings-sweeper --project MyApp --json MyApp/en.lproj/Localizable.strings
```

Pass every language file you want cleaned. Each one is checked against the same source scan.

### Exit status

- `0`: no unused keys left (none found, or all removed with `--remove`)
- `1`: unused keys found, so you can fail a CI step with it
- `2`: an error, such as a file that does not parse

### Example output

```
$ strings-sweeper --project App App/en.lproj/Localizable.strings App/Localizable.xcstrings
Scanned 6 source files in App

App/en.lproj/Localizable.strings (18 keys)
  used: 12
  unused (3):
    title
    toast_actions_x
    unused_key
  unsure, kept (3):
    Hello %@
    dyn_blue
    dyn_red

App/Localizable.xcstrings (2 keys)
  used: 1
  unused (1):
    cat_unused

Run again with --remove to delete the unused keys.
```

### How removal works

- `.strings`: keys are read with `PropertyListSerialization`, the same parser Foundation uses at runtime. Only the lines of the removed entries are cut. Comments, other entries, the text encoding and the trailing newline stay as they were. A comment that sat above a removed entry is kept too, so you may want to delete it by hand.
- `.stringsdict`: the plist is rewritten as XML without the removed keys.
- `.xcstrings`: the JSON is rewritten with sorted keys and `" : "` spacing, like Xcode writes it. Expect a small diff if your file was formatted differently.

After removing, the result is parsed again. If it does not contain exactly the expected keys, nothing is written. `--remove` also refuses to run when no source files were found, since every key would look unused.

## Limitations

It is a text scan, not a compiler, so check the list before removing anything and keep your files in version control.

- Keys built at runtime that do not come from an interpolated literal (for example `NSLocalizedString(prefix + name, comment: "")` or keys loaded from JSON) look unused. Use `--ignore` for them.
- Interpolated literals with almost no fixed text, like `"\(a)_\(b)"`, are not used to mark keys as unsure, because they would match nearly everything.
- A key mentioned inside a comment counts as used.
- Any string literal counts, not only ones passed to `NSLocalizedString`, `String(localized:)` or `Text`. A key that happens to equal some other string in your code counts as used.
- Storyboards and xibs are scanned for attribute values and text. Interface Builder's own per-file `.strings` (keyed by object IDs, like `Main.strings`) are not a good fit for this tool.
- Multi-line `"""` literals and raw `#"..."#` strings are not treated specially.
- Keys used only by other targets or packages outside `--project` look unused. Point `--project` at the folder that contains all of them.

## Similar tools

- **Xcode String Catalogs** (`.xcstrings`): Xcode extracts keys from your code when it builds and marks keys it no longer finds as stale. It does not delete them for you. If your project already uses String Catalogs, that may be all you need. `strings-sweeper` can still list or remove the stale keys from the command line or CI.
- [Localinter](https://github.com/ByteriX/Localinter), [go-xc-strings](https://github.com/phillippbertram/go-xc-strings), [StringsLint](https://github.com/dral3x/StringsLint) and [LocalizeCleaner](https://github.com/Salmik/LocalizeCleaner) solve similar problems with different trade-offs. Have a look at them if this one does not fit your project.

## Claude Code plugin

The `unused-strings` plugin runs `strings-sweeper` for you and handles the part a text scan cannot: keys built at runtime. For each unsure key, Claude reads the code that builds it (for example `"color_\(swatch)"` and the `Swatch` enum) and decides whether the key can still be produced. Nothing is removed until you approve the list.

### Install

```
/plugin marketplace add stavares843/strings-sweeper
/plugin install unused-strings@strings-sweeper
```

### Use

Run `/unused-strings`, or ask something like "which localized strings are unused?". To check only some files, pass them: `/unused-strings App/en.lproj/Localizable.strings`.

<p align="center">
  <img width="720" alt="Example run of /unused-strings on a sample project: strings-sweeper finds 18 unused keys, Claude checks them across the repo and reads the code behind the 6 unsure keys, then shows each key with its evidence and asks before removing" src="docs/unused-strings.gif"/>
</p>

### What it does

1. Installs `strings-sweeper` if it is missing (asks first), finds every localization file in every language, and picks the project folder to scan.
2. Runs a dry run and double checks each unused key against the whole repository, including generated code and resources the scanner does not read.
3. Reads the code behind each unsure key and marks it used, dead or unknown.
4. Shows a table with the evidence for each key and asks which ones to remove.
5. Removes the approved keys with `--remove` and `--remove-unsure`, then checks every changed file still parses and shows the diff.

## Upgrading from the single-file script

Earlier versions were a single `strings-sweeper.swift` script that you copied into your project and ran with `swift strings-sweeper.swift --lang FILE`. That script has been replaced by this package. `--lang FILE` is now just `FILE`, and the default is a dry run.

## Development

```sh
swift test
```

Repo layout:

```
Sources/StringsSweeperKit/        the library (parsing, scanning, removal)
Sources/strings-sweeper/          the command line tool
Tests/StringsSweeperKitTests/     tests and the fixture project
skills/unused-strings/SKILL.md    what the Claude Code plugin does
commands/unused-strings.md        the /unused-strings command
.claude-plugin/                   plugin and marketplace manifests
```

The tests use the fixture project in `Tests/StringsSweeperKitTests/Fixtures`.

## License

MIT, see [LICENSE](LICENSE).
