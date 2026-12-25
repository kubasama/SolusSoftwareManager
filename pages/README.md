# Pages

Extra views in the sidebar, such as a distribution upgrade. A page module stands on its own: it can ask for the package managers of the system, but depends on no backend.

`example-upgrade` is a template to copy: it upgrades a made-up distribution. It is built with `-Dexamples=true`. There is no page module for Solus.

## A module

A folder here with a `meson.build` is built. It adds its library to `page_deps` and its register function to `page_registrars`. That function hands a `PageProvider` to `PageRegistry.register`. Use `solsm_gtk_dep`, which brings GTK.

## The contract (`lib/gtk/pages.vala`)

| Member of `PageProvider` | What it says |
| --- | --- |
| `id` | Unique among the pages, e.g. `dist-upgrade` |
| `title`, `icon_name` | The row in the sidebar, below the app's own pages |
| `is_available ()` | Whether the page is for this system. Asked once, at start |
| `create (context)` | The widget. Made once; load nothing here |
| `reload ()` | Fills the page. Called when the package lists are loaded, after every update check and after every change |

| Member of `PageContext` | What the app does |
| --- | --- |
| `registry` | The package managers, to look up packages or updates |
| `run_task (task, estimate)` | Confirms and runs a `MaintenanceTask` (`lib/maintenance.vala`) with the progress screen, log and Try Again. True if it succeeded. The restart bar follows if the task's `needs_restart ()` says so |
| `set_badge (text)` | Text next to the page's name in the sidebar |
| `show_error`, `show_toast`, `busy` | Messages, and whether something is running |

Work that needs root belongs in a helper of the module's own, with its own polkit action, as in `backends/eopkg/helper`. The app never runs anything as root for a page.
