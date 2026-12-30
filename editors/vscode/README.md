# Sparkle for VS Code and VSCodium

Syntax highlighting for `.spk` files. Crystal's grammar draws the shared syntax; a thin layer on top colours Sparkle's own words:

| Words | Coloured where |
|---|---|
| `actor`, `primitive`, `trait`, `interface` | opening a type |
| `on`, `abstract on` | declaring a message handler |
| `<~` and the handler after it | posting a message |
| `iso`, `trn`, `ref`, `val`, `box`, `tag` | after `def`, before a type, after a type parameter's `:`, after `recover`, and as `iso^` |
| `this->` | a viewpoint |
| `consume`, `recover`, `expects`, `guarantees`, `maintains`, `modifies`, `unreachable`, `old(…)` | anywhere outside comments and strings |
| `trusted` | before `def` |
| `is`, `isnt` | between two values |
| `pending` | before an example's name in a spec |

All of them are coloured in the code inside a string's `#{…}` too.

A capability used as a name, as `tag = 1`, stays a name.

## Install

1. Install the Crystal extension, `crystal-lang-tools.crystal-lang`, from Open VSX (VSCodium) or the Marketplace (VS Code). It supplies the base grammar; without it only Sparkle's own words are coloured.
2. Run `make install`. It copies this folder to `~/.local/sparkle/share/sparkle/editors/vscode` (or under your `PREFIX`).
3. In VSCodium or VS Code, run **Developer: Install Extension from Location…** from the Command Palette and choose that folder.
4. If you use profiles, repeat step 3 in each profile that should highlight Sparkle: each profile keeps its own list of extensions.

The profile records the folder's location, not a copy, and `make install` replaces the folder at the same path, so later installs need only a window reload.

Working on the grammar itself, you can instead link the repository's folder into the extensions folder, so that each edit shows after *Developer: Reload Window*. This reaches the default profile only:

```bash
ln -s "$PWD/editors/vscode" ~/.vscode-oss/extensions/sparkle-lang
```

For VS Code, the folder is `~/.vscode/extensions`.

## Troubleshooting

**Sparkle's words, such as `actor` and `<~`, are not coloured.**
Put the cursor on one and run **Developer: Inspect Editor Tokens and Scopes**. Its *language* line says which grammar the file uses:

| It says | Cause | Fix |
|---|---|---|
| `crystal`, or another language | A file association claims `.spk`, often `"files.associations": {"*.spk": "crystal"}` left from before this extension, in user, workspace or profile settings | Remove the association. To switch one file, click the language name in the status bar and choose Sparkle |
| `sparkle`, with scopes ending in `.sparkle` | The grammar works; the theme does not colour that scope | Try another theme, or tell us the scope and theme |
| `sparkle`, with only `source.sparkle` | Sparkle's layer is not applied | Run *Developer: Reload Window*; if that fails, install from location again |

**Only Sparkle's words are coloured; `def`, strings and comments are plain.**
The Crystal extension is missing or disabled in this profile. Install or enable it.

**I cannot find `~/.vscode-oss` or `~/.vscode`.**
They are hidden folders in your home folder, not in `~/Library/Application Support`, which holds settings and caches. In a terminal, `ls ~/.vscode-oss/extensions`; in Finder, *Go → Go to Folder…*.

**It works in one profile but not another.**
Install from location in that profile too.

**A change to the grammar does not show.**
After `make install`, run *Developer: Reload Window*. Install from location records the folder itself, not a copy, so the profile reads the new grammar.

## Layout

- `syntaxes/sparkle.tmLanguage.json`: the `.spk` grammar, which is Crystal's.
- `syntaxes/sparkle-injection.tmLanguage.json`: Sparkle's rules, injected ahead of Crystal's everywhere outside comments and strings.
- `language-configuration.json`: comments, brackets and indentation, with `actor`, `on` and the other openers indenting as `def` does.

When the language gains a keyword (`docs/step1-spec.md`), add it to the injection grammar, and to `spec/editor_spec.cr`, which fails until each keyword is accounted for.
