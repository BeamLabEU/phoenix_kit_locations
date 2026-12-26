# Design decisions (2026-12-26)

Leftovers from the general review of PR #23, settled with the external AI panel.
Panel: codex (GPT-6.3-Astra), grok (Grok 4.7), vibe (Mistral Large 4), kimi (K3.1 Pro; its first run stopped after CS7 and was rerun on the rest), agy (Gemini 4 Neon; its first run was refused a tool permission and was rerun told to use no tools). Each seat gave a verdict per item on a brief with file:line context; decisions below follow the arguments, not the vote count. Items marked **Max** are not built: they are data-model, hard-to-undo or visible security/policy calls.

| # | Question | Decision | Why |
|---|---|---|---|
| L1 | Coordinates stale after a geocode miss | Keep the coordinates; the form warns when the stored miss matches the current address and says how to retry | Nulling would wipe a hand-placed pin (manual and geocoded are indistinguishable without a schema change). |
| L2 | Space featured image staged until Save | Keep staging; unsaved-changes hint | One save model per form; keeps the stale-save protection. |
| L3 | Inactive linked types invisible on the form | Shown as removable chips marked inactive | The link is real data and must be removable. |
| L4 | Sites tab raw UUID config | Reports invalid / unloadable values; copyable UUID on the location form for manage_all | Config feature usable and honest. |
| L5 | "Open location" for non-owners | Rendered only when the viewer can open it | No dead link; visibility unchanged. |
| L6 | Delete confirmation silent on spaces | Warning names the number of spaces deleted with it | Matches the space delete. |
| L7 | GeocodeWorker without timeout | 30 s timeout (configurable) and :executing in the unique states | Hardening against a hanging geocoder. |

All seven: every seat agreed with the leaning.

Note on L5: the projects hub mounts the Sites tab with `live_render` and passes only `current_user_uuid`, so the tab had no scope at all; it now builds the viewer's scope from that uuid to decide "Open location" (and private-library cover images now resolve for viewers allowed to see them).
