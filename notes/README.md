# Notes

News shown on the Updates page, such as a distribution's weekly post. A notes module stands on its own: it knows no package manager, and no package manager knows it.

`example-notes` is a template to copy, built with `-Dexamples=true`. `sync-notes` is the real one for Solus.

## A module

A folder here with a `meson.build` is built. It adds its library to `notes_deps` and its register function to `notes_registrars`. That function hands a `NotesProvider` to `BackendRegistry.register_notes`.

## The contract (`lib/notes.vala`)

| Member of `NotesProvider` | What it says |
| --- | --- |
| `id` | Remembers the switch in the settings; never change it |
| `title`, `description` | The switch in Preferences → Updates |
| `is_available ()` | Whether the notes are for this system. Asked once, at start; look at the system (`Environment.get_os_info`), not at package managers |
| `timing ()` | `ALWAYS`: news on its own, shown with or without updates (the default). `WITH_SYSTEM_UPDATES`: only while the distribution's own packages have updates. `WITH_UPDATES_OF`: only while one of the groups in `updates_of ()` has updates |
| `updates_of ()` | With `WITH_UPDATES_OF`: ids of update groups, usually a backend's id, e.g. `{ "apt" }`. Just names, so the module still depends on no backend; if it isn't there, neither is the card |
| `fetch_notes ()` | The card, or null for none. Never throws. Asked on every reload, so cache downloads |

What the app does with it: one switch and one card per provider, in the order they register. The card has a title, a short text that opens to the whole one, and links.
