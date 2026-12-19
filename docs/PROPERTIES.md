# Properties panel — design

Goal: edit a note's Properties the way Obsidian does, inside Noot. Fill in `tags` and
`relationships` (links to other notes) that the template starts, picking from existing tags
and notes as you type.

## Why Noot needs its own

[Ray Notes](https://github.com/damyo/ray-notes) is an Obsidian *plugin*, so it can show
Obsidian's own Properties editor (⌘;). That editor gets its suggestions from Obsidian's
metadata cache. Noot is a separate app with no access to either, so it rebuilds the parts it
needs:

| Obsidian has | Noot's version | File |
|---|---|---|
| Properties editor | `Frontmatter`: ordered properties, edits that rewrite only what changed | `Sources/Notes/Obsidian/Properties.swift` |
| Property types (`.obsidian/types.json`) | `PropertyTypes`, `PropertyType`, conversion between types | `Sources/Notes/Obsidian/PropertyTypes.swift` |
| Metadata cache | `VaultCatalog`: notes, tags, keys, values per key | `Sources/Notes/Obsidian/VaultCatalog.swift` |

The core is done and tested (`Tests/NootTests/PropertiesTests.swift`). The panel is built in
`Sources/Notes/UI/PropertiesPanel.swift` and tested in `Tests/NootTests/PropertiesPanelTests.swift`;
see *As built* at the end for where it settles what this spec left open.

## Rules the core keeps

- **The YAML in the note is the only source of truth.** The panel reads it and every edit
  writes it back. Nothing is stored elsewhere.
- **Edits are surgical.** Only the properties that changed are rewritten. Comments, nested
  maps and `|` blocks are kept byte for byte and shown read-only (`Value.raw`).
- **Values are written as Obsidian writes them:**
  - lists as `key:` followed by `  - item` lines;
  - links quoted, as in `"[[Note]]"`;
  - a value that is empty or that YAML would misread (`true`, `a: b`, `#x`) is double-quoted.
- **One edit is one undo step.** `Frontmatter.edit(for: source)` returns a single
  `(range, replacement)`. Apply it with `NoteTextView.performEdit(NoteEditPlan(...))`, so ⌘Z
  undoes it like typing would.

## The panel

A card at the top of the editor, like the Ray Notes screenshot, for filling in the
properties the note's template created. It shows whenever the note has frontmatter. The YAML itself is never shown in Noot: its lines
in the editor are always hidden (not removed), and the caret can't enter them. There is no
"Show source" view; the raw YAML is edited in Obsidian. ⌘; moves focus into the panel (to the
first empty value) and back to the body.

Each row has three parts: **icon**, **key** and **value**.

- **Icon:** the property type's symbol (`PropertyType.symbol`), with the type's name
  (`PropertyType.title`) as its tooltip. It shows the type and doesn't change it: types are
  set in Obsidian only (see Decisions).
- **Key:** a plain label. It can't be renamed or removed in Noot.
- **Value:** depends on the type:

| Type | Editor |
|---|---|
| Text | Single-line field. A `[[link]]` value shows as a link chip; typing `[[` opens note suggestions. |
| List (multitext) | Chips with ✕ and an input after them. Return or a comma adds a chip; ⌫ on an empty input removes the last one. Suggestions are the values other notes give this key (`suggestValues`). Typing `[[` switches to note suggestions (`suggestNotes`), and a picked note is written as `"[[Name]]"`. |
| Tags | Chips without `#`. Suggestions come from `suggestTags`, excluding tags the note already has. |
| Aliases | Like List, without suggestions. |
| Checkbox | Toggle. |
| Number | Field that accepts only numbers. |
| Date / Date & time | Compact `NSDatePicker` plus the text, stored as `YYYY-MM-DD` / `YYYY-MM-DDTHH:mm`. |
| Raw | The value's YAML, dimmed and read-only, with a hint to edit it in Obsidian (⌥⌘O). |

- **Link chips** (`PropertyLink`) show `displayName` (the alias, or the last part of the path).
  Click opens the note in Obsidian. When the target isn't in the catalog
  (`catalog.note(for:)` is nil), the chip is drawn dimmed, as Obsidian shows an unresolved link.
- **Keys:** Tab / ⇧Tab move between values; ↑ ↓ Return choose a suggestion; Esc closes
  suggestions first, then returns to the editor body.

### No property is special

The template will change: properties come and go, and types change in Obsidian. So the panel
never looks at a key's name. Everything a row does follows from two things:

1. **Its type**, from `.obsidian/types.json` (`PropertyTypes`), which picks the editor in the
   table above.
2. **How the vault fills it**, from `VaultCatalog.profile(for:)`, which picks the suggestions:
   - `mostlyLinks`: most values are `[[links]]`, so suggest notes as soon as typing starts,
     without needing `[[`.
   - `isVocabulary`: a small set of values that keep coming back, so offer them on focus,
     before typing.
   - Neither: suggest earlier values only once typing starts, and notes after `[[`.

A property the template adds next month gets the right editor and suggestions on day one,
with no code change. The rows' order is the note's own order (the template's), and nothing is
reordered.

### Worked example: Hans's template today

His stream template has four properties: `type`, `tags`, `relationships`, `source`. The general
rules should give:

| Property | Type (check `types.json`) | What the rules produce |
|---|---|---|
| `type` | Text | `isVocabulary`: his few types are offered on focus. |
| `tags` | Tags | Tag chips, `suggestTags`. |
| `relationships` | List | `mostlyLinks`: link chips, note suggestions while typing. |
| `source` | Text | Neither, usually. A URL shows as a clickable link, and `[[` suggests notes. |

Use this as the acceptance check on his vault, then add a property to a copy of the template
(for example a List of links, and a Checkbox). Make sure both behave without any change to
the code.

On ⌘N the card shows one compact line per row, and the caret starts in the body as now (the
template's `tp.file.cursor()`, or the end). ⌘; jumps to the first empty value.

## Wiring

- **`VaultContext`:**
  - holds `catalog: VaultCatalog` and `types: PropertyTypes`;
  - scans in the background when a vault is connected;
  - rescans when the panel opens if the scan is over a minute old;
  - updates the current note's own entries on save.
- **`NotesCoordinator`:** `frontmatter` is derived from `store.source` (cheap to parse).
  `applyProperties(_ new: Frontmatter)` computes `new.edit(for: source)` and hands it to the
  editor as an edit plan.
- **`NotesView`:** `PropertiesPanel` sits above `NoteEditorView` when the note has frontmatter.
- **`NoteMarkdownStyler`:** frontmatter lines (`markdown.frontmatter`) always get the hidden
  look (0.01 pt clear font) and no block decoration. This replaces today's "properties" code
  block, so the reveal-on-caret behaviour no longer applies to them.
- **`NoteTextView`:** a selection that falls inside the frontmatter range is moved to just after
  it. Find (⌘F) skips matches there.

## Decisions and open questions

- **Noot fills in; the template decides (decided).** The panel shows exactly the properties
  the note already has, which in practice means the ones its template created, and only
  edits their values. There is no *add property*, no rename and no remove, and a note
  without frontmatter shows no panel. `Frontmatter.set` refuses a key the note doesn't
  have, and `edit(for:)` never adds a frontmatter block. Changing which properties exist is
  done in the template, or in Obsidian.
- **Property types are set in Obsidian only (decided).** Types are read from
  `.obsidian/types.json` (falling back to Obsidian's built-ins and a guess from the value),
  never changed, and `types.json` is never written.
- **Note names that are ambiguous** (the same name in two folders): write the shortest path
  that is unique, as Obsidian does. `VaultCatalog.notes` has the paths to work it out.

## As built

- **Ambiguous names** are written as the note's full vault path (`[[Work/Plan]]`), which is what
  Obsidian's "shortest" format falls back to and what `catalog.note(for:)` resolves exactly.
- **Keyboard:** Tab past the last value returns to the text; ⇧Tab stops at the first. Checkbox
  and raw rows are skipped by ⌘; and Tab (a checkbox is clicked).
- **Focus offers the whole vocabulary:** until something is typed, the value on show is not a
  query, so every other value in use is offered.
- **Saving:** a text value is written when its field lets go (Return, Tab, Esc, a click away),
  so one field edit is one undo step; chips, checkboxes and dates are written at once.
- **Catalog:** `VaultCatalog` keeps what each note contributed, so `update` swaps one note's
  entries after a 1.5 s pause in typing. Link anchors like `[1](#2e74e9c1afb3)` are not tags.
- **Find (⌘F)** runs through Noot's own `NSTextFinder`, whose client hands the hidden YAML over as
  one segment of unmatchable characters with a search boundary after it. Incremental search stays
  off, as it was with NSTextView's built-in finder (with it on, Find Next selects nothing).
