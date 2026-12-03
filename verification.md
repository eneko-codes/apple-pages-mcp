# Manual verification against real Pages

Everything below runs against **your real Pages**, which is why no agent may run it (see
the hard rule in `CLAUDE.md`). Work through it yourself, in order.

```bash
npx @modelcontextprotocol/inspector ./.build/release/apple-pages-mcp
```

## 0 — Before you start

Note what is currently open in Pages (`pages_list_documents`, once permission is granted below)
so you know what was there before this script touched anything. Every disposable document
this script creates starts its body with `ZZTest` and, if saved, is saved under a name
starting `ZZTest-` — never reuse that prefix for anything you want to keep.

## 1 — Permission plumbing

| Step | Call | Expected |
|---|---|---|
| Quit Pages entirely | — | — |
| Call `pages_status` | `pages_status` | Reports "NOT RUNNING". Pages does **not** launch. |
| Launch Pages by hand, leave no document open if you can | — | — |
| Call `pages_status` again | `pages_status` | Either "not requested yet" or the Automation dialog appears now: *"apple-pages-mcp" wants to control "Pages Creator Studio"*. Approve it. |
| Call `pages_status` once more | `pages_status` | Reports "RUNNING, automation permitted." |
| Deny path: revoke in System Settings → Privacy & Security → Automation, call any tool | `pages_list_documents` | Refused, names the exact System Settings path to fix it. Re-grant before continuing. |

## 2 — Reading what's open

| Step | Call | Expected |
|---|---|---|
| Open one ordinary document you don't mind reading (not editing) | — | — |
| List open documents | `pages_list_documents` | Shows it: name, page count, `id`, in name order. |
| Read it | `pages_get_document` with that `id` | Plain text body, counts, no markup. For a body longer than the default window the first line is `Body: characters 1–W of N. Pass character_offset=W for the rest.`, W being that window. |
| Read the rest of a long body | `pages_get_document` with `character_offset` set to the value the first line gave | Starts exactly where the first window ended. |
| Read a range of pages | `pages_get_document` with `first_page: 1`, `last_page: 2` | The text of pages 1 and 2 only, under `[page 1]` and `[page 2]` headings, and no later page. The bridge skips pages outside the range without reading them. |
| Ask past the last page | `pages_get_document` with `last_page: 9999` | First line says `last_page=9999 is outside 1–N; N was used.` |
| Read a nonexistent id | `pages_get_document` with `id: "nope"` | Names "nope" in the refusal, suggests `pages_list_documents`. |

A document's `id` can change on its own while the same window stays open — observed live,
right after a save. If a call you expect to work says "no open document has the id", call
`pages_list_documents` again before assuming the document actually closed.

## 3 — Creating and editing a disposable document

| Step | Call | Expected |
|---|---|---|
| Create one | `pages_create_document` with `body: "ZZTest verification fixture."` | New window opens in Pages; response includes the autosave warning. |
| **Immediately** check `~/Library/Mobile Documents/com~apple~Pages/Documents/` (and `~/Documents` if iCloud Desktop & Documents is off) | Finder or `ls` | An `Untitled*.pages` may already exist there within a few seconds — this is Pages autosaving on its own, not this server. Note its name; you'll delete it in §9 regardless of what happens next. |
| Read it back | `pages_get_document` | Body is exactly what was set. |
| Append | `pages_update_document` with `mode: "append"`, `body: "\nSecond line."` | Both lines present, in order. The body is written back as plain text: make some of the first line bold in Pages before this step and check it is no longer bold after it. |
| Replace | `pages_update_document` with `mode: "replace"`, `body: "ZZTest only this now."` | Only the new text remains. |
| Omit `mode` | `pages_update_document` without `mode` | Refused: "Missing required argument 'mode'." |

## 4 — Saving and the never-saved guard

**Read this before trusting a "Saved" response.** Verified live, twice: Pages' own `save`
command can report success while writing nothing at all when redirecting an already-saved
document to a new path — no exception, no `lastError`, file untouched. This server checks
the destination actually exists afterwards and raises a clear error when it doesn't, so a
`pages_save_document` call to a **new path on a document that already has one** fails
rather than reporting a false "Saved" — expect "Pages reported no error, but '…' was not
written" on the first row below. If it ever reports success there without the file
actually appearing, the check is broken.

| Step | Call | Expected |
|---|---|---|
| Save an already-saved ZZTest document to a **new** path under `~/Desktop` | `pages_save_document` with `path: "~/Desktop/ZZTest-verification-2.pages"` | Likely refused honestly (see above) rather than a true save — check whether the file actually appears. If it does, `pages_list_documents` should show the new path. |
| Save with no path, on a document that already has one | `pages_save_document`, no `path` | Requires `confirm=true` (this overwrites the existing file); with `confirm: true`, should succeed and the file's modification date should change. Do it once with unsaved changes and once with none: the second must also succeed, whether or not Pages rewrites the file. |
| Save over a **different**, pre-existing file, no `confirm` | `pages_save_document` with an existing unrelated file's path | Refused: "requires confirm=true". Nothing is overwritten — check the file is untouched. |
| Same, with `confirm: true` | — | **Do not actually run this against a file you care about.** Use a second disposable file instead, to prove the mechanism without real risk. |
| `pages_save_document` with a path, immediately after `pages_create_document`, before any autosave has happened | same | May hang rather than fail — bounded to ~30s by this server's own Apple Event timeout rather than Pages' own ~120s default. If it hangs the full 30s, that is expected per `CLAUDE.md`, not a bug to chase. |
| Create another disposable document and close it with `saving: true`, `confirm: true`, no path ever given | `pages_close_document` | Refused before any event is sent: message explains Pages would show its own save panel. |

## 5 — Exporting

Use the right extension for each format — `pages_export_document` refuses a mismatch upfront,
because Pages' own `exportTo:as:` reports success while writing nothing at all for one —
`pdf`→`.pdf`, `word`→`.docx`, `epub`→`.epub`, `rtf`→`.rtf`, `plain_text`→`.txt`,
`pages09`→`.pages`.

| Step | Call | Expected |
|---|---|---|
| Export the ZZTest document to PDF, under Desktop | `pages_export_document` with `to: "~/Desktop/ZZTest-verification.pdf"`, `format: "pdf"` | File appears; opens as a real PDF. |
| Export with the wrong extension for the format (e.g. `format: "word"`, `to: ".../x.txt"`) | same, mismatched | Refused upfront: "a 'word' export needs a destination ending in '.docx'". |
| Export over the same PDF again, no `confirm` | same call | Refused: "requires confirm=true". |
| Try every format with its correct extension | `format`: each of `pdf`, `word`, `epub`, `rtf`, `plain_text`, `pages09` | Each produces a file of the right kind. Export also reaches a plain `/tmp` path and a brand-new folder under the home directory — wider than Desktop/Documents/Downloads, so do not assume export is confined to those three. |

## 6 — Password-protected documents

Setting a password does not need Pages' own UI — it is a plain scriptable command, which
avoids typing a real password into a dialog for a disposable test fixture:

```applescript
tell application "Pages"
    set d to document id "<the ZZTest document's id>"
    set password "ZZTestPassword123" to d hint "verification test" saving in keychain false
end tell
```

(Note the syntax: `set password "..." to d ...` — not `set <var> to (set password ...)`,
which AppleScript parses as the assignment form and refuses with "parameter specified more
than once".)

| Step | Call | Expected |
|---|---|---|
| Set a password on the ZZTest document (script above, or by hand in Pages) | — | — |
| List and get it through this server | `pages_list_documents`, `pages_get_document` | Listed with a 🔒 marker; `pages_get_document` reports it is locked, no body text. |
| Try to update it | `pages_update_document` | Refused: "password-protected document... refused", explains this server never accepts a password. |
| Try to save and to export it | `pages_save_document`, `pages_export_document` | Same refusal. |
| Try to close it with `saving: true`, `confirm: true` | `pages_close_document` | Same refusal; the document stays open. |
| Remove the password before continuing | `remove password "ZZTestPassword123" from d` | So later steps (closing, cleanup) aren't complicated by it. |
| On a second ZZTest document saved to a file: set a password, close it in Pages, then open its file | `pages_open_document` with its path | Pages shows its password prompt. Leave it: after 45 seconds the call fails with "Pages did not finish opening the file within 45 seconds". Cancel the prompt in Pages; the file is deleted in §9. |

## 7 — Closing

| Step | Call | Expected |
|---|---|---|
| Close the ZZTest document, default `saving` | `pages_close_document` with just `id` | Closes, discarding whatever wasn't saved. No `confirm` needed. |
| Close a **saved** document with `saving: true`, no `confirm` | `pages_close_document` with `saving: true` | Refused: "requires confirm=true". |
| Same, with `confirm: true` | — | Saves and closes. `pages_list_documents` no longer shows it. |

## 8 — Packaging

| Step | Command | Expected |
|---|---|---|
| Build and pack | `bash scripts/pack.sh` | Ends with a `dist/apple-pages-mcp.mcpb` path and size. |
| Check the signature | `codesign -dv dist/../extension/server/apple-pages-mcp` (or re-run and read the printed flags) | `flags=0x2(adhoc)` at minimum — never `linker-signed`. |
| Install the `.mcpb` in Claude Desktop | — | Nine per-tool switches appear, no settings screen. |

## 9 — Clean up

- Delete every file named `ZZTest-*` this script created, on Desktop and anywhere else you
  saved one.
- Check `~/Library/Mobile Documents/com~apple~Pages/Documents/` (and `~/Documents`) one
  more time for any stray `Untitled*.pages` Pages autosaved during this run (see §3), and
  move each to Trash.
- Quit and relaunch Pages if you want a clean window state again.
