<p align="center">
  <img src="docs/icon.png" width="128" alt="Noot icon">
</p>

<h1 align="center">Noot</h1>

<p align="center">Floating markdown scratchpad for macOS, Raycast Notes style.<br>Double-tap <kbd>⌘</kbd> anywhere and start typing.</p>

<p align="center">
  <img src="docs/screenshot.png" width="720" alt="Noot panel">
</p>

## Features

- **Frosted floating panel** — stays above every window and on all Spaces, and never steals focus from the app you're in
- **Live markdown** — syntax markers hide once rendered and reveal on the caret line, Obsidian-style; headings, bold/italic/strikethrough, inline code, fenced blocks, quotes, links
- **Tasks that work** — clickable checkboxes, auto-continued lists on enter, typing `[]` at line start becomes a task item
- **⌘P switcher** — search every note by title or content, arrow keys + enter
- **⌘K actions** — new, duplicate, copy, delete (to Trash), zoom
- **Formatting toolbar** with the shortcuts you expect (⌘B, ⌘I, ⌘E, ⌥⌘1–3…)
- **Daily note** (⇧⌘D) and **clipboard quick-capture** (⌥⌘C → Inbox note, without opening the panel)
- **Images & files** — paste or drag-drop into a note; the file is copied to `~/Noot/assets/` and linked in markdown, click the link to open, ⌘Y to Quick Look
- **`#tags`** — highlighted in every note; click one to see all notes with that tag (or type `#tag` in ⌘P)
- **Link paste** — paste a URL over selected text to get `[text](url)`
- **⌘F** find bar with incremental search
- **Plain files** — every note is a `.md` file in `~/Noot`; no database, no lock-in, no permission prompts
- Menu bar controls for a configurable opening shortcut, a temporary shortcut pause, icon visibility, and open at login
- **Auto-update** — checks GitHub daily and upgrades itself (via `brew upgrade` for brew installs); toggle off in the menu

One Swift file, ~2000 lines, zero dependencies.

## Obsidian vault mode

Point Noot at an Obsidian vault (menu bar → **Obsidian Vault → Choose Vault…**) and it
becomes a floating front door to that vault instead of `~/Noot`:

- **Notes go where Obsidian's Unique note creator puts them.** Folder, name format
  (`YYYYMMDDHHmm` by default) and template are read from `.obsidian/zk-prefixer.json`,
  so ⌘N in Noot makes the same note ⌘N-in-Obsidian would. Two notes in one minute get
  `… 2.md` instead of colliding.
- **Your template, filled in.** Core Templates variables (`{{title}}`, `{{date}}`,
  `{{time}}`, `{{date:FORMAT}}`, using the date/time formats from `templates.json`) and
  the everyday Templater tags (`tp.date.now/today/tomorrow/yesterday`, `tp.file.title`,
  `tp.file.creation_date`, `tp.file.folder`, `tp.file.cursor` — the caret starts there).
  Anything else, including `<%* … %>` scripts, is left as written.
- **Attachments land in your attachments folder** (`attachmentFolderPath` from
  `app.json`: vault root, `./`, `./sub` or a fixed folder). Paste a screenshot and it is
  saved as `Pasted image YYYYMMDDHHmmss.png`; paste or drop files from Finder and they
  are copied in. The link is written the way Obsidian would: `![[…]]` or `![](…)`
  depending on "Use [[Wikilinks]]", shortest/relative/absolute per "New link format".
- **Images render inline.** A line that is only `![[photo.png]]`, `![[photo.png|300]]`
  or `![](photo.png)` shows the picture; put the caret on it to see and edit the source.
- **Properties stay out of the way.** Leading YAML frontmatter draws as a quiet block and
  never becomes the note's title in ⌘P.
- `[[Wiki links]]` read as links and open in Obsidian; **⌥⌘O** opens the current note in
  Obsidian; ⌥⌘C clipboard capture becomes a new note in the stream.
- **Untouched new notes are trashed** when you move to another note, so ⌘N never leaves
  empty templated notes behind (toggle in the menu).

Every setting can be overridden from the same menu (notes folder, name format, template,
attachments folder); "Use Obsidian's Settings" clears the overrides. Noot re-reads the
vault's settings as it goes, so changes made in Obsidian apply without a restart.

## Install

Requires macOS 13+.

```sh
brew install --cask connect-kai/tap/noot
xattr -dr com.apple.quarantine /Applications/Noot.app
```

(The `xattr` line is needed because the app is ad-hoc signed, not notarized — Homebrew 6 removed the `--no-quarantine` flag. Right-click → Open works too.)

Or build from source:

```sh
git clone https://github.com/connect-kai/noot.git
cd noot
./build-app.sh
open ~/Applications/Noot.app
```

Accessibility permission is optional and Noot does not request it at launch:

- **Accessibility** — needed for the global double-tap (System Settings → Privacy & Security → Accessibility). ⌥⌘N works without it.

Use “Enable ⌘⌘ (Accessibility)…” in Noot's menu to open the settings. Global
double-tap starts after access is granted and stops when access is revoked.

The app is ad-hoc signed, so an update or local rebuild can invalidate an earlier
Accessibility grant. If double-tap only works inside Noot, quit Noot, remove its
old entry from Accessibility, add `/Applications/Noot.app` (or
`~/Applications/Noot.app` for a source build), and enable it again. Then reopen
Noot. Use the same app copy when granting access and launching it.

## Keys

| Key | Action |
|---|---|
| double-tap (defaults to ⌘⌘) or configurable shortcut (defaults to ⌥⌘N) | Toggle panel (global) |
| ⌥⌘C | Capture clipboard to Inbox (global) |
| ⌘P | Switch / search notes |
| ⌘K | Actions |
| ⌘N / ⇧⌘D | New note / daily note |
| ⌘B ⌘I ⌘E ⌘⇧X | Bold, italic, code, strikethrough |
| ⌥⌘1/2/3 | Headings |
| ⌘⇧8 / ⌘⇧T / ⌘⇧L | Bullet / task / link |
| ⌘= / ⌘- | Zoom |
| ⌘F / ⌘G | Find in note / find next |
| ⌘Y | Quick Look attachment under caret |
| ⌘⇧M | Code mode: raw monospaced text, no Markdown styling or auto-formatting |
| ⌘D / ⌃⇧L | Select word, add next occurrence / select all occurrences (typing then edits every selection) |
| ⌥⌘↑ ⌥⌘↓ / ⇧⌥I | Add cursor above / below; a cursor at the end of every selected line |
| ⌥-click / middle-drag | Add a caret / a caret on every line crossed; ⌥-drag / ⌘-drag select columns / several ranges |
| ⌘K → Sequence 1, 2, 3… / a, b, c… / Paste Lines to Cursors | Text Pastry: fill each cursor with the next number, letter, or clipboard line |
| ⌘L / ⌘⇧K | Select line / delete line |
| ⌥↑ ⌥↓ / ⌥⇧↑ ⌥⇧↓ | Move line / copy line |
| ⌘↩ / ⌘⇧↩ | Insert line below / above |
| ⌘X / ⌘C with no selection | Cut / copy the whole line |
| ⌃J / ⌘/ / ⌘U | Join lines / toggle comment (`<!-- -->`, `//` in code mode) / cursor undo |
| ⌥⌘F / ⌥Z | Find and replace / word wrap |
| ⌘K → Sort Lines, Trim Trailing Whitespace, Uppercase, Lowercase | Whole note, or the selected lines |
| esc / ⌘W | Hide panel |

The menu-bar menu can record a different opening shortcut, switch the double-tap
modifier (⌘⌘, ⌥⌥, ⌃⌃, ⇧⇧, or off), or pause all opening shortcuts until Noot quits. “Show in Menu Bar” and “Open at Login” are saved
choices. If you hide the menu-bar icon, open Noot and right-click its top
toolbar to reopen the same menu and restore it.

## Hacking

Everything is in `Sources/main.swift`. The icon is generated code too: `swift gen-icon.swift out.png` (see `build-app.sh` for the `.icns` pipeline).

Not affiliated with Raycast — just a fan of their Notes UX.

## License

MIT
