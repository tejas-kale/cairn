# Cairn v1 Architecture & Conventions

Reference for implementer and merger subagents working on `/Users/tejaskale/Code/cairn`.

## Mandatory Project Context
- **Spec**: `spec.md`
- **Glossary**: `GLOSSARY.md` (use exact glossary terms in code and UI: Item, Series, Podcast, Bounded run, Album, Course, Format, Library, Origin, Match, Import, Review list, Queue, Deadline, Pace, Start-by date, Deadline reminder, Missed deadline, Piece, Clipping, Look-back, Attempt, Progress, Completion, Rating, Date precision, Status, Paused, Dropped, Reason added)
- **Companion app conventions**: `/Users/tejaskale/Code/deepwell` (zero-dependency SwiftPM package + `xcodegen` `project.yml` + `Config/Base.xcconfig` + `NSFileCoordinator` + iCloud container + App Group Share Extension).
- **Research & prototypes** (read with `git show <ref>:<path>`):
  - `origin/research/metadata-sources:research/metadata-sources.md`
  - `origin/research/import-formats:research/import-formats.md`
  - `origin/research/imdb-export:research/imdb-export.md`
  - `origin/research/deepwell-library:research/deepwell-library.md`
  - `origin/prototype/queue-order:prototypes/queue-order-PROTOTYPE.html`
  - `origin/prototype/lookback:prototypes/lookback-PROTOTYPE.html` (variant E)

## Toolchain & Sandbox Rules
- SwiftPM tests: `cd <worktree>/Packages/CairnCore && swift test`
- Xcode project generation: `cd <worktree> && xcodegen generate`
- Xcode build: **MUST** use `xcode xcodebuild` (bare `xcodebuild` is blocked by sandbox pre-tool hook) and `cwd` must be inside `/Users/tejaskale/Code/...`:
  - Before `#23`: `cd <worktree> && xcode xcodebuild -project Cairn.xcodeproj -scheme Cairn -configuration Debug CODE_SIGNING_ALLOWED=NO build`
  - After `#23`: `cd <worktree> && xcode xcodebuild -project Cairn.xcodeproj -scheme Cairn -configuration Debug CODE_SIGNING_ALLOWED=NO TMDB_API_KEY=build-check-placeholder build`
- **Do NOT write files to `/tmp`** (blocked by pre-tool hook). Use `FileManager.default.temporaryDirectory` inside Swift tests.
- All tests must be deterministic and offline (inject protocol seams: `HTTPFetching`, `NotificationCenterClient`, `UbiquityContainerResolving`, `DateProviding`).

## SwiftPM Package Layout (`Packages/CairnCore/Package.swift`)
- `// swift-tools-version: 5.9`, `platforms: [.macOS(.v14), .iOS(.v17)]`, **zero external dependencies**. The iPhone app target is iOS 26.
- Targets:
  1. `CairnModel` (pure types & YAML frontmatter/config/queue codecs, zero I/O; `Item`, `Piece`, `CairnConfig`, `FirstRunGuide`, `SiteHost`, `DuplicateIndex`; tests: `CairnModelTests`)
  2. `CairnLibrary` (depends on `CairnModel`; `LibraryFolderStore`, `NowListRow`, `CoordinatedFile`, `ItemFileName`, `ConflictResolver`, `LibraryStore`, `ConfigStore`, `QueueStore`, `ItemDeleter`, `BookmarkStore`, `FolderWatcher`, `DebouncedFolderWatcher` (with `ChangeDebouncer`), `LibraryWatcher`; tests: `CairnLibraryTests`)
  3. `CairnQueue` (depends on `CairnModel`; `QueueEngine`, `DeadlineEngine`, `MoodRanker`; tests: `CairnQueueTests`)
  4. `CairnNotifications` (depends on `CairnModel`, `CairnQueue`; `NotificationCenterClient`, `DeadlineReminderScheduler`; tests: `CairnNotificationsTests`)
  5. `CairnMetadata` (depends on `CairnModel`; `HTTPFetching`, `RateLimiter`, `CoverCache`, `MetadataSource`, `MatchCandidate`, `MetadataDetails`, `MetadataBackfill`, `MetadataSearchCoordinator`, `OpenLibraryClient`, `TMDBClient`, `TMDBRefreshPolicy`, `MusicBrainzClient`, `PodcastClient`, `PodcastFeedParser`, `OpenGraphParser`, `LinkResolver`, `ShareInbox`; tests: `CairnMetadataTests`)
  6. `CairnPieces` (depends on `CairnModel`, `CairnLibrary`; `SiteClassifier`, `ClippingsReader`, `DeepwellReader`, `DeepwellLink`, `PieceMerger`; tests: `CairnPiecesTests`)
  7. `CairnLookback` (depends on `CairnModel`; `LookbackFilter`, `LookbackBuilder`; tests: `CairnLookbackTests`)
  8. `CairnImport` (depends on `CairnModel`, `CairnLibrary`, `CairnMetadata`, `CairnQueue`; `CSVParser`, `ReviewListStore`, `GoodreadsImporter`, `IMDbExport` (with `IMDbFileClassifier`, which recognises IMDb exports by name and then by header), `IMDbImporter`; tests: `CairnImportTests`)

## YAML & File Formats (Spec §4)
Library root (`iCloud Drive › Cairn`, iCloud container `iCloud.com.tejaskale.cairn`, fallback `~/Library/Application Support/Cairn/Library`):
- `Cairn.yaml`: `pace` (`pages_per_day: 30`, `episodes_per_day: 1`, `lessons_per_two_days: 1`), `deadline_reminders` (`enabled: true`, `time: "09:00"`), `site_lists` (`video`, `episode`, `deepwell_only`), `ignored_ids` (keyed by provider or list), `import_preferences`, `first_run_completed`.
- `Queue.yaml`: ordered list of item `id`s (top to bottom).
- Subfolders: `Books/`, `Films/`, `Series/`, `Albums/`, `Podcasts/`, `Courses/`, `Imports/`.
- Item file name: `Title (Year).md` (or `Title.md` if year nil; clash adds creator: `Title (Year, Creator).md`; fallback numeric suffix if still clashing). **Never renamed after creation.**
- Item front matter:
  `id`, `type`, `title`, `creator`, `year`, `length`, `ids`, `bounded_run` (for series/podcast when set), `season_episodes` (`{season: episode count}`, for TMDB series), `refreshed` (ONLY on items with TMDB-derived fields), `added`, `reason_added`, `tags`, `summary`, `genres` (list), `link`, `queued`, `deadline` (`{date, note}`), `rating` (`{value, scale, origin}`), `attempts` (`[{start, start_precision, end, end_precision, outcome, paused, format, progress, seasons, episodes, origin}]`, where `episodes` and `deleted_episodes` are `[{season, episode, date}]` for series).
- Unknown frontmatter keys and the Markdown body are preserved verbatim across every Cairn write.

## Status Derivation Table (Spec §3, never stored)
1. `queued == true` on the item -> `queued`
2. Open attempt (no `outcome`) with `paused == true` -> `paused`
3. Open attempt otherwise -> `inProgress`
4. Latest attempt has `outcome == .finished` -> `done`
5. Latest attempt has `outcome == .dropped` -> `dropped`
6. No attempts -> `queued`

## Critical Invariants
- `Item` identity is always `id`, never file path.
- `Cairn` never writes to item Markdown body, never writes to Clippings folder, and never writes to Deepwell library folder.
- Deepwell pieces: NEVER use `captured_at` as finish date; without `finished_at`, they are undated.
- IMDb import: NEVER use `Date Rated` as a watch date; rated titles get one finished attempt dated `unknown`. Episode rows only start or extend an in-progress attempt on their series (dated to the earliest episode check-in); they never finish the series, never rate it and never become items.
- Re-import (Goodreads and IMDb) only adds items and attempts: it never unqueues an item, never finishes an open attempt and never replaces a rating.
- TMDB: only items with TMDB-derived fields carry `refreshed`, refetched before 6 months (< 180 days, e.g. >= 170 days). Posters live only in `~/Library/Caches/Cairn`. Build fails clearly if `TMDB_API_KEY` is missing or placeholder.
- Ratings: scale 10 halves rounded half-up (`(value + 1) / 2`: 8->4, 7->4, 5->3); file preserves original `{value, scale, origin}`.
- Duplicates: `LibraryStore.addItem` throws `DuplicateItemError` when an item shares an external ID (`tmdb` within one type only; `cover_url` is not one), or has the same type, normalised title and year. Only the importers pass `duplicates: .allow`, because they match rows to existing items themselves.
- `summary` and `genres`: a metadata refresh or backfill fills them only when empty and never replaces what is there.
- "Pick for me" runs on the Mac's on-device Foundation Models only. `MoodRanker` cuts the queue to 25 candidates before the model sees them, and checks the picks it returns.
