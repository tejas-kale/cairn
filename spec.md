# Cairn v1 spec

Cairn is a native SwiftUI Mac app for keeping track of the books, films, TV series, albums, podcasts and online courses its owner means to get through. It keeps one ranked queue with deadlines, and shows a look-back of everything finished, including articles, videos and podcast episodes recorded elsewhere. It is a companion to Deepwell (`~/Code/deepwell`), which captures short web content to read later.

This spec is the hand-off from the planning map, [Cairn v1 spec](https://github.com/tejas-kale/cairn/issues/1). Each section links the ticket that holds the full decision and its reasoning. Terms in **bold** are defined in [GLOSSARY.md](GLOSSARY.md); use them in code and UI.

## 1. Scope

**In v1**
- Mac only, one user (the owner), one Mac. Native SwiftUI, the same stack as Deepwell.
- Six item types: book (any format, audiobooks included), film, series, album, podcast, course.
- Adding items by search, by link, by Share from Safari, and by importing Goodreads and IMDb exports.
- One ranked **queue**, with **deadlines**, **start-by dates** and one **deadline reminder** each.
- The **look-back**: a year of month calendars showing item **completions** and **pieces** from Clippings and Deepwell.
- **Ratings** (1 to 5 stars) and Markdown notes per item.
- A **library** of human-readable Markdown files in iCloud Drive.

**Not in v1**
- iPhone, iPad or web versions, and syncing across several devices.
- Google Calendar or any scheduled sessions ([ruled out](https://github.com/tejas-kale/cairn/issues/10)).
- Capturing articles, videos, podcast episodes or magazines: Deepwell does this.
- Imports from StoryGraph, Letterboxd, Trakt, Apple Books, Spotify, Last.fm, Overcast or course platforms.
- Barcode scanning, menu-bar quick add, learning the user's pace from history.
- Selling or sharing Cairn. TMDB's non-commercial terms and MusicBrainz's terms assume personal use.

## 2. Prerequisites

1. **Deepwell records `finished_at`.** When an item's status becomes `done`, Deepwell writes `finished_at` (ISO 8601) in the same update, clears it on reset, and keeps the earliest date on a conflict. There is no backfill. Tracked in [Record finished_at when an item is marked done](https://github.com/tejas-kale/deepwell/issues/15). Cairn must still work without the field: such pieces are undated.
2. **A TMDB API key** (free, non-commercial), obtained by the owner and kept out of git, like any other secret the build needs.
3. **Folder access.** The owner picks the Clippings folder and Deepwell's library folder once in Settings.

## 3. Items, attempts and status

Source: [What counts as one item](https://github.com/tejas-kale/cairn/issues/8).

**One item per work.** Reading or watching it again, or in another format, adds an **attempt** to the same item. A series is one item across all its seasons, and a podcast is one item for the whole show. A course is a specific online course. There are no study topics.

**Attempts.** An attempt runs from starting an item to finishing or dropping it. It has:
- `start` and `end` dates, each with a precision (`day`, `month`, `year`, `unknown`)
- `outcome`: `finished` or `dropped`, absent while the attempt is open
- `paused: true` while an open attempt is set aside on purpose
- `format` (books: `paper`, `ebook`, `audiobook`)
- `progress` in the type's unit
- `origin`: `cairn`, `goodreads` or `imdb`

A series attempt can also record season finishes in `seasons: [{season, end, end_precision}]` and dated episode entries in `episodes: [{season, episode, date}]`, with deleted entries kept in `deleted_episodes` for conflict merges (issue #63). A TMDB series stores each season's episode count in `season_episodes: {1: 10, 2: 8}`.

**Completions** are the finished attempts, plus each season finish of a series. Each has a date and a date precision. The look-back is built from completions.

**Status** is derived, never stored:

| Condition | Status |
|---|---|
| `queued: true` on the item | queued |
| Open attempt with `paused: true` | paused |
| Open attempt otherwise | in progress |
| Latest attempt `outcome: finished` | done |
| Latest attempt `outcome: dropped` | dropped |
| No attempts | queued |

`queued: true` puts a done or dropped item back in the queue, for a reread for example. Starting a new attempt clears it.

**When things are done**
- A series or podcast can be finished only if it is a **bounded run** (it has a known end). An ongoing show stays in progress until it is dropped.
- An album is done after one full listen. Later full listens are extra finished attempts.

**Progress units**

| Type | Progress | Length (for pace) |
|---|---|---|
| Book | page, or percent for ebooks; minutes for audiobooks | pages |
| Series | season and episode | episodes |
| Podcast | episodes | episodes |
| Course | lessons | lessons |
| Film, album | none | one day |

A dropped attempt keeps the progress it reached.

## 4. The library on disk

Source: [Where Cairn's files live and what they contain](https://github.com/tejas-kale/cairn/issues/11).

The library is `iCloud Drive › Cairn`, Cairn's own iCloud container:

```
Cairn/
├── Cairn.yaml     library settings: site-to-kind lists, pace, reminder settings, import preferences, ignored ids
├── Queue.yaml     the queue: item ids, top to bottom
├── Books/  Films/  Series/  Albums/  Podcasts/  Courses/
└── Imports/       <service>-<date>.yaml: an import's review list and skipped rows
```

**Item files**
- Each item is one file, named `Title (Year).md`. When two works share a title and year, the creator is added: `Dune (1965, Herbert).md`.
- The name is fixed once the file exists. A stable `id` in the front matter is the item's identity.

**Front matter**

```yaml
id: 7f3c…                      # stable UUID
type: book                     # book | film | series | album | podcast | course
title: Dune
creator: Frank Herbert
year: 1965
length: {pages: 412}           # type's unit, see section 3
ids: {open_library: OL893415W, isbn13: "9780441013593", goodreads: "234225"}
refreshed: 2026-11-24          # only on items with TMDB-derived fields
added: 2026-11-24
reason_added: Reread before the film
tags: [sci-fi]
link: https://openlibrary.org/works/OL893415W
queued: true
deadline: {date: 2027-02-15, note: book club}
rating: {value: 5, scale: 5, origin: goodreads}
attempts:
  - {start: null, start_precision: unknown, end: 2015-06, end_precision: month, outcome: finished, format: paper, origin: goodreads}
  - {start: 2026-11-20, start_precision: day, format: audiobook, progress: {minutes: 140}, origin: cairn}
```

The body is the owner's notes in Markdown, reviews included. Cairn never writes to the body.

**Metadata in files.** Store the ids and the basics: title, creator, year and length. Fields that came from TMDB carry `refreshed` and must be refetched before 6 months pass (a TMDB term).

**Images.** Covers and posters live only in `~/Library/Caches/Cairn`, refetched as needed, never in the library.

**Deleting** an item moves its file to the Trash and adds its external ids to the ignored list in `Cairn.yaml`, so re-imports skip it. Settings can clear the list.

**Preferences.** Folder bookmarks (Clippings, Deepwell) and window state live in the Mac's own preferences, not the library.

**iCloud conflicts.** The newer version wins, and the other is kept as a conflict file. There is no field-by-field merging.

**Pieces** are never written. Clippings and Deepwell are read where they are.

## 5. Metadata sources

Source: [Metadata sources for each media type](https://github.com/tejas-kale/cairn/issues/2).

| Type | Source | Notes |
|---|---|---|
| Book | Open Library | No key. At most 1 request a second (3 with an identifying User-Agent). Fetch covers by cover ID or OLID, not ISBN (ISBN cover lookups are limited to 100 per 5 minutes). Google Books may help a lookup, but nothing from it is stored. |
| Film, series | TMDB | Free key, non-commercial. Show the TMDB logo and disclaimer in About. Cache nothing for longer than 6 months. |
| Album | MusicBrainz + Cover Art Archive | No key. At most 1 request a second. A User-Agent naming Cairn is required. |
| Podcast | iTunes Search (to find `feedUrl`), then the show's RSS feed | Take artwork from the feed, not Apple. |
| Course | None | Entered by hand, prefilled from the page's Open Graph tags. |

## 6. Adding items

Sources: [How items get into Cairn](https://github.com/tejas-kale/cairn/issues/9), [What IMDb's exports offer](https://github.com/tejas-kale/cairn/issues/13), [Export formats](https://github.com/tejas-kale/cairn/issues/3).

**Entry points:** one search box, and a Share extension (Share › Cairn from Safari).

**The search box** takes a title, an ISBN or a link.
- **A title** always shows a pick list: cover, year, creator and media type.
- **An ISBN, or a link that points at exactly one work,** is added directly. Links from Goodreads, Open Library, IMDb, TMDB, Letterboxd, Apple Books, Apple Music, Apple Podcasts and MusicBrainz resolve to the work.
- **Any other link** shows its title and image with two buttons: **Add as course** (prefilled from Open Graph) or **Send to Deepwell**.
- **Links from known article and video sites** (the site lists in `Cairn.yaml`) skip that question and go straight to the Deepwell offer.
- **Send to Deepwell** opens the Mac share sheet, where Deepwell's share extension takes it.
- **No match:** the owner enters the type and title by hand, and Cairn offers to look the item up again later.

**The add step**
- It defaults to queued, placed at **Top, Next or Bottom** (Bottom by default).
- One click instead makes it **started today** (an open attempt) or **finished on a chosen date** (a finished attempt).
- Queuing a done or dropped item again offers the same placement choice.

**Imports.** These are manual file imports, safe to run again.

*Goodreads CSV*
- `read` becomes one finished attempt dated Date Read: day precision, or unknown if blank.
- A Read Count above 1 adds finished attempts dated unknown.
- `currently-reading` becomes an open attempt with an unknown start.
- `to-read` becomes queued, `added` = Date Added.
- Custom shelves are ignored.
- Matching is on ISBN13, then title and author. Goodreads ISBNs arrive as `="…"` formulas and are often blank.

*IMDb CSVs* (`watchlist.csv`, `ratings.csv`, `checkins.csv` if present)
- Watchlist rows become queued, `added` = date added.
- Rated titles become one finished attempt dated unknown. Date Rated is **not** a watch date.
- Each check-in becomes a finished attempt dated to the day.
- Episode rows count towards their series, mapped through TMDB's find-by-IMDb-id, and are not items of their own.
- Matching is on `tconst`.
- Check the column names against a real export: IMDb doesn't publish them.

*Both imports*
- Ratings are stored with their original value, scale and origin.
- Imported items land at the bottom of the queue, oldest first.
- **Review list:** rows matched with certainty go straight in. Unsure and unmatched rows wait in `Imports/<service>-<date>.yaml`, where the owner picks a match, enters the item by hand or skips the row.
- **Re-import** matches rows to existing items by id (`tconst`, Goodreads id, ISBN). It adds only new items and attempts, never overwrites the owner's edits or ratings, and skips ignored ids and skipped rows.

## 7. The queue and deadlines

Source: [How priority, order and deadlines work together](https://github.com/tejas-kale/cairn/issues/6). Prototype: [`prototype/queue-order`](https://github.com/tejas-kale/cairn/blob/prototype/queue-order/prototypes/queue-order-PROTOTYPE.html).

**One ranked queue** across all types, in the owner's order, stored in `Queue.yaml`. Dragging rewrites only that file. A type filter shows one type in its overall order, so the next film is the highest-ranked film. There are no priority levels and no per-type queues.

**Deadlines**
- A deadline is a finish-by date with an optional note.
- **Start-by date** = deadline − ⌈remaining length ÷ pace⌉ days − 3 days' slack.
- From 7 days before its start-by date, an item is **lifted** above the queue. Lifted items are ordered by start-by date and show why: "start by 15 Jan to finish by 15 Feb (book club)".
- The lift doesn't change the item's rank. When the deadline is cleared or the item is started, the item shows in its own place again.
- **Missed deadline:** when the date passes unfinished, the item shows once at the top, marked "missed". The owner chooses keep (the deadline clears), set a new date, or drop.

**Pace** has one default per type, editable in Settings (stored in `Cairn.yaml`):
- 30 pages a day
- one episode a day
- one lesson every two days
- one day for a film or album

**Deadline reminder.** Source: [Whether Cairn sends deadline reminders](https://github.com/tejas-kale/cairn/issues/17).
- One local Mac notification per deadline, at 09:00 on the start-by date (the time can be changed in Settings).
- It is scheduled ahead, so it arrives when Cairn is closed. Example: "Start The Brothers Karamazov today to finish by 15 Feb (book club)". Clicking it opens the item.
- It is skipped if the item is already in progress or done. Changing the deadline or pace reschedules it, and clearing the deadline cancels it.
- One "Deadline reminders" switch in Settings, on by default.
- Nothing else notifies.

## 8. Pieces: Clippings and Deepwell

Sources: [What Cairn does with the Clippings folder](https://github.com/tejas-kale/cairn/issues/14), [What Deepwell's library records](https://github.com/tejas-kale/cairn/issues/5), [Dating Deepwell pieces](https://github.com/tejas-kale/cairn/issues/15).

A **piece** is a finished article, video or podcast episode. It appears only in the look-back, and it is never queued or written.

**Clippings** (the folder chosen in Settings; default `~/Documents/03 Resources/Clippings`)
- Each `.md` note is a finished piece. Front matter: `title`, `source` (URL, may be empty), `created` (the day it was finished), `description`, `tags`.
- A note with no `created` is undated. About 4,500 notes today.
- Watch the folder: new clippings appear without re-importing.

**Deepwell** (its iCloud library, chosen in Settings)
- Items with `status: done` are pieces, dated by `finished_at`. With no `finished_at`, they are undated; `captured_at` is never used as an estimate.
- Read only, with coordinated reads. Skip files that are dataless or in conflict.

**Kind** comes from the link's site, through the lists in `Cairn.yaml`:
- `youtube.com` is a video.
- Known podcast sites (`liberopodcast.com`, `pushkin.fm`, NPR shows) are episodes.
- Anything else, including no link, is an article.

**Merging.** Pieces with the same link (after trimming a trailing slash) become one piece, dated by the earliest finish, whichever source it came from. Pieces with no link are never merged.

## 9. The look-back

Source: [What the look-back history looks like](https://github.com/tejas-kale/cairn/issues/7). Prototype: [`prototype/lookback`](https://github.com/tejas-kale/cairn/blob/prototype/lookback/prototypes/lookback-PROTOTYPE.html), variant E.

**The calendars**
- A year of twelve month calendars, four to a row, sized to the window with no horizontal scroll.
- Each calendar has its month name with counts ("3 items · 240 pieces"), weekday letters, and a day number in every square.
- **Shade** = pieces finished that day, relative to the year's busiest day. A **green dot** = at least one completion that day. Future days are greyed out.

**On open:** the current year, with today selected.

**Detail below the calendars**
- Clicking a day shows its full date, its completions as covers and its pieces as a list (kind, title, and the site name under the title). Beside them is a summary of that month: covers, the article, video and episode split, and the top sites.
- Clicking a month name opens the whole month.

**Toolbar**
- A "‹ 2026 ›" year stepper and a **Filter** button.
- The filter pop-up holds: year (including Undated), types, pieces shown or hidden, "Rated N+", and search over titles and sites.
- The button shows how many filters are on.

**Undated finishes** come from IMDb ratings, blank Goodreads dates and Deepwell items without `finished_at`. They are reached through a "Show them" note under the calendars and through Undated in the filter, and are never placed on a day.

**Finishes only.** Drops appear only on the item's page.

**Clicking**
- A cover opens the item.
- A piece opens its web page in the browser.
- A piece's right-click menu opens its clipping note or its Deepwell item.

## 10. Ratings and notes

Source: [Whether Cairn has ratings and reviews in v1](https://github.com/tejas-kale/cairn/issues/16).

- **Ratings.** One rating per item, 1 to 5 whole stars, the owner's current view. Rating again replaces it, and it is stored as `{value, scale: 5, origin: cairn}`.
- **Imported ratings** show on the same stars. Goodreads shows as it is. IMDb is halved and rounded half up (8 shows as 4, 7 as 4, 5 as 3), with the original ("8/10 on IMDb") on hover.
- **Where ratings show:** on the item page and as a look-back filter. There are no stars on look-back covers and no rating prompt when finishing.
- **Notes and reviews** go in the item file's Markdown body.

## 11. Settings

| Setting | Stored in | Default |
|---|---|---|
| Clippings folder | Mac preferences (bookmark) | `~/Documents/03 Resources/Clippings` |
| Deepwell library folder | Mac preferences (bookmark) | iCloud Drive › Deepwell |
| Pace per type | `Cairn.yaml` | see section 7 |
| Deadline reminders on or off, and time | `Cairn.yaml` | on, 09:00 |
| Site-to-kind lists (video, episode, Deepwell-only) | `Cairn.yaml` | from section 8 |
| Ignored ids (clear) | `Cairn.yaml` | empty |

## 12. Left to the build

These were not decided on the map. Keep them plain and conventional, and ask the owner if one turns out to matter.

1. **Window structure.** The prototypes used a sidebar with Queue, Now (items in progress and paused) and Look-back. Settings is the standard Settings window.
2. **The item page.** It shows the metadata, status, attempts (drops included), progress entry, rating, deadline and the notes body. The notes body is shown read-only, with "Open in editor".
3. **Progress entry, pausing, resuming, finishing and dropping** from the item page and the Now list.
4. **First run.** Pick the folders, then offer the two imports.
5. **Undo** for deletes and queue moves.

## 13. Planning record

- The map, with every decision gisted: [Cairn v1 spec](https://github.com/tejas-kale/cairn/issues/1).
- Research branches: `research/metadata-sources`, `research/import-formats`, `research/imdb-export`, `research/deepwell-library` and `research/google-calendar` (the last is no longer used).
- Prototype branches: `prototype/queue-order` and `prototype/lookback`.
