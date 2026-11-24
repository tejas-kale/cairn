# What Deepwell's library records about finished items

Research for [issue #5](https://github.com/tejas-kale/cairn/issues/5). Sources: Deepwell's own code and docs at
`~/Code/deepwell` (read on 2026-11-24). Paths below are relative to that repo.

## Answer

Cairn can find every Deepwell item and tell whether it is finished (`status: done`), but **Deepwell does not record
when an item was finished**. The only date in an item's file is `captured_at`. For a dated look-back history,
Deepwell needs to write a `finished_at` field when an item becomes `done`. Cairn can read the library either by
sharing Deepwell's iCloud container (same team) or through a user-picked, security-scoped bookmark of
`iCloud Drive › Deepwell`.

## Where the library lives

- The library is `Documents/` of the iCloud container `iCloud.com.tejaskale.deepwell`, on disk
  `~/Library/Mobile Documents/iCloud~com~tejaskale~deepwell/Documents`, shown in Finder as **iCloud Drive › Deepwell**
  (`docs/storage.md:9-11`; `spec.md:58-59`; `Packages/DeepwellCore/Sources/DeepwellLibrary/LibraryFolderStore.swift:42`).
- The container is public: `NSUbiquitousContainerIsDocumentScopePublic = true`, name "Deepwell", any folder level
  (`Apps/Deepwell/Info.plist:21-29`).
- If iCloud is signed out on the Mac, Deepwell falls back to `~/Library/Application Support/Deepwell/Library`
  **inside Deepwell's own sandbox container**, and moves it into iCloud once iCloud returns (`docs/storage.md:20-23`;
  `LibraryFolderStore.swift:63-68`). Cairn cannot see that fallback.
- Layout: one Markdown file per item, written flat in the library root as `<yyyy-MM-dd>-<slug>-<id8>.md`, where the
  date is the capture date in UTC (`Packages/DeepwellCore/Sources/DeepwellLibrary/ItemFileWriter.swift:6-28`; callers
  pass the root: `DeepwellCapture/CaptureInbox.swift:55`, `DeepwellMagazines/MagazineService.swift:155`). The indexer
  walks the whole tree for `.md` files and skips every dot-folder (`DeepwellIndex/LibrarySync.swift:50-65`), so a
  reader should do the same.
- Not items: `issues/` (magazine originals), `<item>.narration/` folders, `pronunciations.yml`, and `.deepwell/`
  (`menu.json`, `tag-ops.jsonl`) (`spec.md:65`, `spec.md:71`, `docs/storage.md:42-43`, `docs/storage.md:70-82`).
- The SQLite index is per device in Deepwell's Application Support, never in iCloud, and is only a cache rebuilt
  from the Markdown files (`spec.md:72-73`; `DeepwellIndex/LibraryIndex.swift:65-83`). Cairn should read the
  Markdown, not the index.

## What each item's front matter holds

The `Item` struct "is exactly the frontmatter of the item's Markdown file"
(`Packages/DeepwellCore/Sources/DeepwellModel/Item.swift:16-32`). `FrontmatterCodec.encode` writes keys in this order
(`DeepwellModel/FrontmatterCodec.swift:16-34`):

| Key | Format | Always present? | Notes |
|---|---|---|---|
| `id` | quoted string (lowercase UUID) | yes | stable identity; use this, not the path |
| `type` | `article`, `youtube`, `podcast`, `magazine-article` | yes | `Item.swift:3-8` |
| `title` | quoted string | yes | may be empty |
| `source_url` | quoted URL | no | absent for magazine articles |
| `author` | quoted string | yes (may be `""`) | empty decodes to nil |
| `captured_at` | ISO 8601 (`withInternetDateTime`) | yes | the **only** date; fractional seconds also accepted on read (`FrontmatterCodec.swift:213-225`) |
| `word_count` / `duration_minutes` | integer | one or the other, optional | reading vs. listening/watching length |
| `tags` | flow list of quoted strings | yes | the topics, 1-4 from the tagger (`spec.md:80-81`); hand-edited block lists also parse |
| `status` | `unread`, `reading`, `done` | yes (missing reads as `unread`) | `Item.swift:10-14`, `FrontmatterCodec.swift:76-77` |
| `progress` | number 0-1 | yes | `done` forces 1 |
| `issue_id` | quoted string | magazine articles only | links to the issue in `issues/` |
| extras | raw YAML lines | optional | `summary` (`ItemSummary.swift:8`), `new_tags` (`NewTagFlag.swift:9`), `needs_transcript` (`NeedsTranscript.swift:14`), `processing_by`/`processing_at` (`ProcessingClaim.swift:11,50`) |

Unknown keys are preserved verbatim on every rewrite (`Item.swift:30-32`; `FrontmatterCodec.swift:96-108`), so a new
key added later survives older builds and hand edits.

There is no separate read/watched flag: `status` covers all four types. `done` means read, watched or listened to.

## Is "finished" recorded?

Finished **state**, yes; finished **date**, no.

- `status: done` is set three ways: scrolling past 97% (`DeepwellIndex/ItemFileUpdater.swift:8`, `:21-29`), the
  reader's status picker (`ItemFileUpdater.swift:56-62`; `Apps/Deepwell/ReaderView.swift:80`, `:169`), and audio
  playback ending (`Apps/Deepwell/ReaderView.swift:126`). Automatic progress never undoes `done`
  (`ItemFileUpdater.swift:24`), but the picker can set it back to `reading` or `unread`.
- None of these writes a timestamp. A search of `Packages`, `Apps`, `Extensions`, `docs` and `spec.md` for
  `finished_at`, `completed_at`, `done_at`, `read_at`, `updated_at` and similar finds nothing.
- File modification time is **not** a usable proxy: tagging, tag curation and `LibrarySync.heal` all rewrite item
  files after the fact (`docs/storage.md:99-104`), and iCloud sync sets it too.
- `menu.json` records when a week's bundle was picked (`WeekQueue.pickedAt`, `PickRecord.weekStart`:
  `DeepwellMenu/MenuTypes.swift:121-129`), which only gives "finished during or after the week of this pick" for
  queue items, and is no date for anything finished outside a pick.
- Conflict merge picks the most advanced status (done > reading > unread) and highest progress (`spec.md:119-122`;
  `docs/storage.md:116-126`); any extra key survives as a union, the current file's value winning.

## Can a second app read the library safely?

Deepwell's Mac app is sandboxed (`Apps/Deepwell/Deepwell.entitlements:19-20`) and owns the container through
`icloud-container-identifiers`, `ubiquity-container-identifiers` and `icloud-services = CloudDocuments`
(`Deepwell.entitlements:5-16`; `project.yml:81-86`). Team NDMG62GXZA (`spec.md:23`).

Two ways in for Cairn:

1. **Share the container (recommended).** Apple lets several apps from the same team list one iCloud container in
   their entitlements (Apple, "Configuring iCloud services",
   <https://developer.apple.com/documentation/xcode/configuring-icloud-services>). Cairn would add
   `iCloud.com.tejaskale.deepwell` to its own `icloud-container-identifiers` / `ubiquity-container-identifiers`
   with `CloudDocuments`, enable it for Cairn's App ID in the developer portal, then use
   `url(forUbiquityContainerIdentifier:)` off the main thread and `NSMetadataQuery` for changes and download state,
   as Deepwell does (`docs/storage.md:16-17`, `:86-94`). No user step; works on every Mac signed in to the account.
2. **User-picked folder.** Cairn, sandboxed with `files.user-selected.read-only` and `files.bookmarks.app-scope`,
   asks once for `iCloud Drive › Deepwell` and keeps a security-scoped bookmark. This is how Deepwell itself held its
   library before ticket 13 (`docs/storage.md:28-30`). Simpler signing, one extra onboarding step.

The **app group is no route**: the Mac group `$(TeamIdentifierPrefix)dev.deepwell` holds only the capture inbox
(`Deepwell.entitlements:21-24`; `docs/storage.md:14-15`), and the iOS group `group.com.tejaskale.deepwell` only the
phone's inboxes (`spec.md:164`, `spec.md:166`).

Rules for reading safely, from Deepwell's own write model:

- Read only; never write. Every item write in Deepwell is a coordinated read-modify-write (`docs/storage.md:96-104`).
  Read under `NSFileCoordinator` (coordinated read) so Cairn never sees a half-written file.
- Skip dataless files or request their download first: evicted files have download status "not downloaded", and old
  ones appear as `.name.icloud` stubs (`docs/storage.md:54-57`, `:92-94`; `DeepwellIndex/LibrarySync.swift:54-70`).
- Skip dot-folders, `issues/` and `.narration/` folders; parse leniently (missing `status` means `unread`), and key on
  `id`, because a file can be renamed by a name clash (`ItemFileWriter.swift:12-16`;
  `docs/storage.md:52-53`).
- Ignore files with unresolved iCloud conflicts until Deepwell's `ConflictResolver` merges them, or read the current
  version only (`docs/storage.md:110-114`).

## What Cairn can rely on

- Location: the container's `Documents/`, flat `.md` files, stable `id`.
- Per item: `type`, `title`, `source_url` (not for magazine articles), `author`, `captured_at`, length, `tags`
  (topics), `status`, `progress`, optional `summary`.
- `status: done` as "finished", across articles, videos, podcasts and magazine articles.
- Forward-compatible format: new keys are kept by every Deepwell build.

## Gap Deepwell would need to fill

1. **`finished_at`** (ISO 8601, same format as `captured_at`), written in the same coordinated update that sets
   `status` to `done`: in `ReadingState.apply` and `ItemFileUpdater.setStatus`
   (`DeepwellIndex/ItemFileUpdater.swift:21-29`, `:56-62`). Leave it untouched if already set; remove it when the
   item goes back to `unread` or `reading`.
2. **Conflict rule** for it in `ConflictMerge`: keep the earliest `finished_at` among versions whose status is `done`
   (today the generic extras rule would keep the current file's value, which is acceptable but not exact).
3. **Backfill** for items already `done`: no true date exists. Either leave them undated (Cairn shows them as
   "finished, date unknown") or stamp them once with a marked approximation, for example
   `finished_at_estimated: true`, using the file's modification date at the time of the backfill.
4. Minor: when iCloud is signed out, items saved to Deepwell's local fallback are invisible to Cairn until they move
   into the container. Acceptable; no change needed.
