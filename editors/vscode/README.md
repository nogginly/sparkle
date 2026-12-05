# Sparkle for VS Code and VSCodium

Syntax highlighting for `.spk` files. Crystal's grammar draws the shared syntax; a thin layer on top colours Sparkle's own words:

| Words | Coloured where |
|---|---|
| `actor`, `primitive`, `trait`, `interface` | opening a type |
| `on`, `abstract on` | declaring a message handler |
| `<~` and the handler after it | posting a message |
| `iso`, `trn`, `ref`, `val`, `box`, `tag` | after `def`, before a type, after a type parameter's `:`, after `recover`, and as `iso^` |
| `this->` | a viewpoint |
| `consume`, `recover`, `expects`, `guarantees`, `maintains`, `old(…)` | anywhere outside comments and strings |

A capability used as a name, as `tag = 1`, stays a name.

## Install

1. Install the Crystal extension, `crystal-lang-tools.crystal-lang`, from Open VSX (VSCodium) or the Marketplace (VS Code). It supplies the base grammar; without it only Sparkle's own words are coloured.
2. Link this folder into your extensions folder.

   VSCodium:

   ```bash
   ln -s "$PWD/editors/vscode" ~/.vscode-oss/extensions/sparkle-lang
   ```

   VS Code:

   ```bash
   ln -s "$PWD/editors/vscode" ~/.vscode/extensions/sparkle-lang
   ```

3. Reload the window (*Developer: Reload Window*).

Run the command from the repository's root. A link keeps the extension in step with the repository; there is nothing to build.

`make install` also copies the extension to `PREFIX/share/sparkle/editors/vscode` and prints the link to make. A link to that copy survives reinstalls, which replace the directory at the same path.

## Layout

- `syntaxes/sparkle.tmLanguage.json`: the `.spk` grammar, which is Crystal's.
- `syntaxes/sparkle-injection.tmLanguage.json`: Sparkle's rules, injected ahead of Crystal's everywhere outside comments and strings.
- `language-configuration.json`: comments, brackets and indentation, with `actor`, `on` and the other openers indenting as `def` does.

When the language gains a keyword (`docs/step1-spec.md`), add it to the injection grammar.
