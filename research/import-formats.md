# Export formats of services to import history from

Research for [issue #3](https://github.com/tejas-kale/cairn/issues/3). Date: 2026-11-24.

**Answer.** For v1, support four file imports: the **Goodreads CSV**, the **StoryGraph CSV**, the **Letterboxd ZIP** and the **Trakt export ZIP**. Each one is free, needs no API key, and gives a status, a rating and at least one finish date. Leave Apple Books, Spotify, Last.fm, Overcast and course sites for later. Apple Books has no export, so reading it means relying on its private database. The music and podcast sources record plays of single tracks or episodes, not finished albums or shows. No course platform has a usable history export.

How sure each claim is:
- **confirmed**: read in a first-party source (official page, official code or official API contract).
- **secondary**: read only in third-party code or posts, because the official page refused automated fetches or does not exist. Check these against a real export file before building.

## Summary table

| Service | How the user gets it | Format | Identifiers | Start date | Finish date | Re-reads or rewatches | Rating | Status | API alternative |
|---|---|---|---|---|---|---|---|---|---|
| Goodreads | Desktop site, My Books, Import and export, Export Library | One CSV | Goodreads Book Id, ISBN, ISBN13 (often blank) | No | `Date Read`, last read only | `Read Count` only | 1–5 integers, 0 means unrated | `Exclusive Shelf` | None. No new keys since 2020 |
| StoryGraph | Manage Account, Manage Your Data, Export; link arrives by email | One CSV | `ISBN/UID`, which may not be an ISBN | Yes, in `Dates Read` | Yes | Every read, as date ranges | 0–5 in quarter stars | `Read Status`, including `did-not-finish` | None public |
| Letterboxd | Desktop site, Settings, Data, Export your data | ZIP of CSVs | Name, Year and a `boxd.it` link. No TMDB or IMDb id | No | `Watched Date` per diary entry | One diary row per viewing, with a `Rewatch` flag | 0.5–5 | Watched, watchlist | API closed to personal projects. RSS gives TMDB ids for about 50 recent entries |
| Trakt | Web app, Settings, Data, Export | ZIP of JSON, one file per API endpoint | Trakt, slug, IMDb, TMDB, TVDB | No | `watched_at`, UTC to the minute | One row per play | 1–10 | Watched, watchlist, dropped (API only) | Free OAuth API with the same data |
| Apple Books | No export | Private SQLite on the Mac | Store asset id. No ISBN in the known columns | No | `ZDATEFINISHED` (unofficial) | No | No | Finished flag, progress | None |
| Spotify | Account privacy page, Download your data, Extended streaming history | JSON | Spotify track and episode URIs | Not applicable | Timestamp for each play | Each play | No | No | Web API covers recent plays only (not checked) |
| Last.fm | No file export | API | MusicBrainz ids where known | Not applicable | Timestamp for each scrobble | Each scrobble | No | No | `user.getRecentTracks`, needs only an API key |
| Overcast | Web account, Export Your Data, "All data" OPML | OPML (XML) | Feed URL, episode URL | No | Unclear | No | No | Played flag per episode | None |
| Coursera | Account settings, Learner Data Report, sent by email | Undocumented | Unknown | Unknown | Unknown | No | No | Unknown | None public |

## Books

### Goodreads

**How to get it (confirmed through search snippets of [Goodreads help](https://help.goodreads.com/s/article/000001100), which renders only with JavaScript).** On the desktop site, go to My Books, then Import and export under Tools, then Export Library. When the link appears, download the CSV. The mobile apps cannot export. You can export only your own library.

**Format.** One CSV file. Here is its header, taken from a real export kept as a test fixture ([NeverTooManyBooks](https://github.com/tfonteyn/NeverTooManyBooks/blob/HEAD/app/src/androidTest/res/raw/goodreads_library_export_csv)) (secondary):

```
Book Id,Title,Author,Author l-f,Additional Authors,ISBN,ISBN13,My Rating,Average Rating,Publisher,Binding,Number of Pages,Year Published,Original Publication Year,Date Read,Date Added,Bookshelves,Bookshelves with positions,Exclusive Shelf,My Review,Spoiler,Private Notes,Read Count,Owned Copies
```

**Fields and caveats** (secondary, from the same fixture):
- ISBNs are written as spreadsheet formulas, for example `="9780836218053"`. They are often empty (`=""`), so match on `Book Id` or on title and author when they are missing.
- Status is in `Exclusive Shelf`: `read`, `currently-reading`, `to-read` or a custom exclusive shelf. Tags are in `Bookshelves`.
- Dates use the form `yyyy/mm/dd`. The file has `Date Added` and `Date Read`, and `Date Read` is often blank even for books on the `read` shelf. **The export has no start date.** It also keeps only one finish date, so a re-read shows up only as `Read Count` above 1. The other read dates are lost.
- The file also includes your review, private notes and the number of copies you own.

**API.** None for new apps. Goodreads stopped issuing developer keys on 8 December 2020 and plans to retire the API ([Goodreads help: Does Goodreads support the use of APIs?](https://help.goodreads.com/s/article/Does-Goodreads-support-the-use-of-APIs)) (confirmed through search snippets).

### StoryGraph

**How to get it.** Request the export from Manage Account, then Manage Your Data, then Export StoryGraph Library. StoryGraph emails a download link, usually within minutes (secondary: [Literal's import guide](https://literal.club/import/storygraph), [recommendinator README](https://github.com/therealahall/recommendinator/blob/HEAD/src/ingestion/importers/storygraph_csv/README.md)). StoryGraph's own help centre could not be fetched.

**Format.** One CSV file. The header, from a parser's test ([loomkeep](https://github.com/Logan2234/loomkeep/blob/HEAD/apps/api/src/import/sources/books/storygraph.parser.spec.ts)) (secondary):

```
Title,Authors,Contributors,ISBN/UID,Format,Read Status,Date Added,Last Date Read,Dates Read,Read Count,Moods,Pace,Character- or Plot-Driven?,Strong Character Development?,Loveable Characters?,Diverse Characters?,Flawed Characters?,Star Rating,Review,Content Warnings,Content Warning Description,Tags,Owned?
```

**Fields and caveats** (secondary):
- `Dates Read` holds date ranges with start and end, for example `2025/02/01-2025/03/31`. **This is the only books export that has start dates.** `Last Date Read` is the most recent finish date.
- `Read Status` is one of `read`, `currently-reading`, `to-read` or `did-not-finish`. The last maps directly to Cairn's "dropped".
- `Format` tells paperback, hardcover, digital and audiobook apart, which is useful for Cairn's audiobooks.
- `Star Rating` uses quarter stars on a 0–5 scale.
- `ISBN/UID` is sometimes a StoryGraph id and not an ISBN, so check that it is a valid ISBN before using it.
- Series, page counts and the reading journal (pages read on each day) are not in the export. Users have asked for them on StoryGraph's roadmap ([additional data in export](https://roadmap.thestorygraph.com/requests-ideas/posts/additional-data-in-export), [series data](https://roadmap.thestorygraph.com/requests-ideas/posts/add-series-data-to-export)) (confirmed that they are only requests).
- StoryGraph changes the columns from time to time, so read columns by header name, not by position.

**API.** None public.

### Apple Books

**Export.** Apple offers no export (confirmed by absence: nothing in Apple Support covers one). privacy.apple.com covers purchases, not reading activity. Apple says reading activity is not linked to your Apple Account ([Apple Books and privacy](https://www.apple.com/legal/privacy/data/es-419/apple-books/)) (confirmed, Spanish edition).

**Local data on the Mac** (secondary, undocumented: [BookMinder's notes](https://github.com/palimondo/BookMinder/blob/HEAD/docs/apple_books.md)).
- Location: `~/Library/Containers/com.apple.iBooksX/Data/Documents/BKLibrary/BKLibrary-*.sqlite`, table `ZBKLIBRARYASSET`.
- Columns: `ZTITLE`, `ZAUTHOR`, `ZASSETID`, `ZREADINGPROGRESS` (0 to 1), `ZISFINISHED`, `ZDATEFINISHED`, `ZLASTOPENDATE`, `ZCREATIONDATE` and `ZISSAMPLE`. Dates count from Apple's reference date, 2001-01-01.
- A second database, `BCRecentlyOpenedBooksDB.sqlite`, keeps reading sessions with open and close times.
- None of the known columns holds an ISBN.
- The schema is private and can change with any macOS release. A sandboxed Cairn would also need the user to grant access to that folder.

**Verdict.** Not in v1. It is a good v2 candidate because it is the only source here that needs no export from the user. Treat it as a best-effort reader that can break.

## Films and series

### Letterboxd

**How to get it.** On a desktop browser, open Settings, then the Data tab, then Export your data. You get a ZIP of CSV files covering your whole account, including reviews you deleted in the last 30 days ([Letterboxd support: Can I get a copy of my account data?](https://support.letterboxd.com/hc/en-us/articles/15179196880911-Can-I-get-a-copy-of-my-account-data); the page refused automated fetches, so its content comes from search snippets) (secondary).

**Files** (secondary, from importers such as [loomkeep's Letterboxd parser](https://github.com/Logan2234/loomkeep/blob/HEAD/apps/api/src/import/sources/letterboxd/letterboxd.parser.ts)):
- `diary.csv`, the file that matters. One row per logged viewing, with columns `Date,Name,Year,Letterboxd URI,Rating,Rewatch,Tags,Watched Date`. `Watched Date` is a calendar date with no time (Letterboxd takes dates, not timestamps: [Importing data](https://letterboxd.com/about/importing-data/), confirmed). `Date` is the day the entry was logged.
- `watched.csv`: every film marked watched, including films with no diary entry and so no watch date.
- `ratings.csv`: the current rating for each film. A diary row holds the rating given at that viewing.
- `watchlist.csv`, `reviews.csv`, `profile.csv`, `likes/`, `lists/*.csv`, and `deleted/` for deleted content.

**Caveats.**
- **The export has no TMDB or IMDb id**, only Name, Year and a `boxd.it` short link (secondary). Cairn must match on title and year against its metadata source, and some matches will be ambiguous.
- Films marked watched without a diary entry have no watch date.
- Letterboxd's per-member RSS feed (`letterboxd.com/<user>/rss/`) does carry `tmdb:movieId` (and `tmdb:tvId`), `letterboxd:watchedDate`, `letterboxd:rewatch` and `letterboxd:memberRating`. It covers only about the 50 most recent diary entries. This was confirmed by reading a live feed, which returned 50 items. The RSS feed suits a "keep up to date" feature better than a backfill.
- TV entries now appear (`tmdb:tvId` in the feed), so Letterboxd is no longer films only.

**API.** Not available. Letterboxd says it is "not granting access for … private or personal projects" ([Letterboxd API](https://letterboxd.com/api-beta/)) (confirmed through search snippets; the page returns 403 to automated fetches).

### Trakt

**How to get it.** In Trakt's web app, open Settings, then Data, then Export. The browser builds the ZIP itself by calling the public API ([`runRawExport.ts` in trakt/trakt-web](https://github.com/trakt/trakt-web/blob/HEAD/projects/client/src/lib/sections/settings/export/runRawExport.ts)) (confirmed, official code). It is free. VIP members also get scheduled backups sent to email, Dropbox, Google Drive or OneDrive ([Trakt forum: Automatic backups](https://forums.trakt.tv/t/automatic-backups/19087)) (confirmed).

**Format** (confirmed, same code):
- One ZIP of JSON files. Each file holds the raw response of one API endpoint.
- An endpoint that returns several pages is split into `<file>-<page>.json`.
- If any endpoint failed, `_errors.json` lists the failures, and the export can be partial.
- The files that matter for Cairn:
  - `watched-history*.json` (from `users/{slug}/history`): one row per play, with `watched_at` and the movie or episode.
  - `watched-movies.json` and `watched-shows.json`: totals with play counts only.
  - `ratings-movies`, `ratings-shows`, `ratings-seasons` and `ratings-episodes`.
  - `lists-watchlist`, `lists-favorites` and `lists-list-*`.
  - `watched-playback`: progress through items not yet finished.

**Fields** (confirmed: [the trakt-api contract](https://github.com/trakt/trakt-api)):
- Movie ids: `trakt`, `slug`, `imdb`, `tmdb`. Show and episode ids add `tvdb`.
- All dates are in UTC, ISO 8601 ([dates guide](https://github.com/trakt/trakt-api/blob/master/projects/developer/src/lib/guides/dates.md)).
- Since 1 March 2026, every `watched_at` has its seconds set to zero ([discussion #694](https://github.com/trakt/trakt-api/discussions/694)).
- History is per episode. A "finished series" in Cairn has to be worked out from episode plays, or taken from `watched-shows`.

**Caveats.**
- There are no start dates for films. For a series, the first episode's play is a reasonable start date.
- Bulk imports into Trakt (for example from IMDb) can give hundreds of plays the same timestamp. Detect such clusters and offer to import them as "done, date unknown" (secondary: [GoodWatch import research](https://github.com/alp82/goodwatch-monorepo/blob/HEAD/docs/research/import-sources-inventory.md)).
- Dropped shows are not in the ZIP. They are only at `users/hidden/dropped` in the API (secondary, same source).

**API.** Free, with OAuth through the authorisation code flow with PKCE, or the device code flow ([OAuth guide](https://github.com/trakt/trakt-api/blob/master/projects/developer/src/lib/guides/authentication-oauth.md)). Responses are paginated, with up to about 250 items per page ([pagination guide](https://github.com/trakt/trakt-api/blob/master/projects/developer/src/lib/guides/pagination.md)). Trakt's [API use policy](https://github.com/trakt/trakt-api/blob/master/projects/developer/src/lib/guides/api-use-policy.md) explicitly permits "a personal script that migrates a user's own watch history" (all confirmed). Free Trakt accounts may connect only a limited number of community apps (secondary). The ZIP gives the same data without OAuth, so v1 can use the file and add the API later for ongoing sync.

## Albums and podcasts

None of these sources records "finished an album" or "finished a podcast". They record plays of single tracks or episodes, so Cairn would have to infer the whole-item history. That is why they are left out of v1.

- **Spotify: Extended streaming history** ([Spotify: Understanding my data](https://support.spotify.com/us/article/understanding-my-data/)) (confirmed). Request it from the account privacy page with Download your data. It arrives as JSON and covers the whole life of the account, whereas the basic account data covers only the past year. For each play it gives the end time (UTC), milliseconds played, track, artist, album, track URI, episode name, show name and episode URI, plus why the play started and ended and whether it was skipped. Turning plays into albums or shows means grouping them by album or show and choosing a threshold for "finished".
- **Last.fm: [`user.getRecentTracks`](https://www.last.fm/api/show/user.getRecentTracks)** (confirmed). It needs only an API key and a username, no OAuth. It returns 200 scrobbles per page, each with a UNIX timestamp and MusicBrainz ids for artist, album and track where known. Last.fm has no file export. It has the same album-inference problem as Spotify, but it can reach back across many services.
- **Overcast: "All data" OPML** (secondary: [IndieWeb: Overcast](https://indieweb.org/Overcast), [cleverdevil's gist](https://gist.github.com/cleverdevil/a8215850420493c1ee06364161e281c0)). On the web account, go to Export Your Data. The "All data" OPML file adds playlists and an entry for each episode, with a `played` flag, to the list of subscriptions. It is the best source for podcasts, but it is web-only and undocumented.
- **Apple Podcasts and Apple Music.** No export in Apple Support (confirmed by absence). Not worth pursuing for v1.

## Courses

- **Coursera.** On your Account page, the Learner Data Report section has a Send Report button, and the report arrives by email. It covers your enrolment history, but its format is undocumented and users report that it does not always arrive (secondary: [Coursera community](https://www.coursera.support/s/question/0D51U00003BlUqqSAF/user-report?language=en_US)).
- Other course platforms (Udemy, edX, LinkedIn Learning) were not checked. Nothing suggests a history export worth building, so v1 should add past courses by hand.

## Recommendation for v1

1. **Letterboxd ZIP**: read `diary.csv`, with `watched.csv` for films that have no date and `watchlist.csv` for the queue. Match on title and year.
2. **Trakt ZIP**: read `watched-history*.json`, `ratings-*` and `lists-watchlist`. Match on TMDB or IMDb id. Roll episodes up into series.
3. **StoryGraph CSV**: read `Dates Read` ranges as start and finish dates, `did-not-finish` as dropped and `Format` as audiobook.
4. **Goodreads CSV**: finish date only, last read only. Match on ISBN13, then on title and author.

Design consequences for the spec:
- Dates differ in precision: date with time (Trakt), date only (Letterboxd, Goodreads, StoryGraph) and unknown. Store a date plus a precision, and allow "done, date unknown".
- Re-reads and rewatches come in three shapes: one row per event (Letterboxd, Trakt), date ranges (StoryGraph) and a bare count (Goodreads). An item needs a list of completions, not a single finish date.
- Ratings come on four scales (1–5, 0.5–5, quarter stars and 1–10). Store the source value and its scale, or normalise to one scale.
- Read columns by header name, not by position, because StoryGraph's columns change.
- Importing the same file twice should change nothing. Key each imported record by source plus source id (or row), so that re-imports merge.

## To verify with real files before building

- The current Goodreads and StoryGraph headers, and how StoryGraph shows a read with a finish date but no start date.
- The current Letterboxd `diary.csv` header, and whether TV entries now appear in it.
- How a Trakt export from a large account splits into pages, and the exact names of the files.
