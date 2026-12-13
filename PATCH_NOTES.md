# Search window redesign

Unzip over the project root (paths are RBWM/...). Replaces 5 files, adds 1.

NEW      RBWM/Models/SearchModel.swift          search state + lifecycle (streaming, cancel, debounce)
REPLACED RBWM/Services/SearchService.swift      streaming engine (same public API + `stream`)
REPLACED RBWM/Views/Shell/SearchPanelView.swift text box + "Global" toggle + results table
EDITED   RBWM/App/AppCommands.swift             "Search in New Window" uses the focused folder; no broadcast
EDITED   RBWM/Models/ShortcutRegistry.swift     adds searchWindow = Cmd+Option+F (Cmd+Shift+F was taken)
EDITED   RBWM/Views/Shell/MainView+Composition.swift  removes the 4 broadcast handlers (open-search/rename/trash/duplicate)

Removed notification names: rbwmOpenSearchWindow, rbwmRenameRequest, rbwmTrashRequest,
rbwmDuplicateRequest. If another file references them, delete that reference.

Behaviour: default = the folder that opened the window + subfolders; Global = Spotlight (whole Mac).
Names only, all terms must match, case/diacritic-insensitive. Hidden files follow the existing
"rbwm.showHidden" setting. Limit 5,000 results in the window (20,000 for the browser's inline search).
Not compiled (no Swift toolchain where this was made); syntax-checked only.
