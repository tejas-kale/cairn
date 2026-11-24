# What IMDb's exports offer for history and the watchlist

Research for [issue #13](https://github.com/tejas-kale/cairn/issues/13). Date: 2026-11-24. Compare with [Export formats of services to import history from](https://github.com/tejas-kale/cairn/blob/research/import-formats/research/import-formats.md) (issue #3).

**Answer.** Add IMDb to v1 as a fifth file import, but only for the **watchlist** and for **ratings**. Read `watchlist.csv` for the queue, `ratings.csv` for ratings on IMDb's 1–10 scale, and `checkins.csv` when it exists. IMDb's exports are free, self-serve CSV files, and every row carries the IMDb id (`tconst`), so matching is easier than for Letterboxd. IMDb does not keep real watch history in any export, though. The ratings file has only a `Date Rated`, the date of the latest rating. IMDb's newer "Watched" feature has no export and does not need a date. Only check-ins record each viewing, and each one is dated on the day it was entered. So an IMDb import gives "done, date unknown" for most titles, plus a day-precision completion for each check-in. IMDb has no API, RSS feed or OAuth route for a user's own data.

How sure each claim is:
- **confirmed**: read in a first-party source (IMDb help pages, IMDb's dataset pages, or posts by IMDb employees on IMDb's official community forum).
- **secondary**: read only in third-party code or guides. Check these against a real export file before building.

## Summary table

The Trakt and Letterboxd rows are copied from issue #3 for comparison.

| Service | How the user gets it | Format | Identifiers | Start date | Finish date | Re-reads or rewatches | Rating | Status | API alternative |
|---|---|---|---|---|---|---|---|---|---|
| IMDb | Desktop site: Your Ratings, Watchlist, Check-ins or any list, then Export. The files are prepared on `imdb.com/exports` | One CSV per list (`ratings.csv`, `watchlist.csv`, `checkins.csv`, `<list title>.csv`) | `Const` (IMDb `tconst`, for example `tt0058003`), and a title URL | No | Only check-ins (`Created`, the day it was entered). `Date Rated` is the date of the latest rating, not a watch date | Check-ins only: one row per check-in | 1–10 integers. A new rating overwrites the old one | Watchlist, rated, checked in. "Watched" has no export | None for user data. Datasets and the paid API hold only public title data |
| Letterboxd | Desktop site, Settings, Data, Export your data | ZIP of CSVs | Name, Year and a `boxd.it` link. No TMDB or IMDb id | No | `Watched Date` per diary entry | One diary row per viewing, with a `Rewatch` flag | 0.5–5 | Watched, watchlist | API closed to personal projects. RSS gives TMDB ids for about 50 recent entries |
| Trakt | Web app, Settings, Data, Export | ZIP of JSON, one file per API endpoint | Trakt, slug, IMDb, TMDB, TVDB | No | `watched_at`, UTC to the minute | One row per play | 1–10 | Watched, watchlist, dropped (API only) | Free OAuth API with the same data |

## IMDb

### How to get the files

- **Ratings.** On the Your Ratings page, reached from your user profile, select the Export icon at the top right. This "will create a .csv file" ([IMDb help: Ratings FAQ](https://help.imdb.com/article/imdb/track-movies-tv/ratings-faq/G67Y87TFYYP6TWAV)) (confirmed).
- **Watchlist and lists.** Open the list and select the Export icon at the top right ([IMDb help: Lists FAQ](https://help.imdb.com/article/imdb/track-movies-tv/lists-faq/GNQMN47VZSE7KW38)) (confirmed). Each list is exported on its own.
- **Check-ins.** "You can also export a list to csv (comma separated values) file" from the check-in list ([IMDb help: Check-ins FAQ](https://help.imdb.com/article/imdb/track-movies-tv/check-ins-faq/GG59ELYW45FMC7J3), updated 6 August 2025) (confirmed).
- **Reviews cannot be exported.** An IMDb employee wrote: "User review data is in fact not exportable via your user profile" ([IMDb community: Export data](https://community-imdb.sprinklr.com/conversations/imdbcom/export-data/6760999e0e882547778c536d)) (confirmed).
- **Export takes a while.** Selecting Export does not download a file straight away. IMDb builds it, shows it as "in progress" and then offers it on `https://www.imdb.com/exports/` (secondary: [IMDB-Trakt-Syncer's export code](https://github.com/RileyXX/IMDB-Trakt-Syncer/blob/HEAD/IMDBTraktSyncer/imdbData.py), [Listy's IMDb guide](https://listy.is/import/imdb/)). The files are named `ratings.csv`, `watchlist.csv`, `checkins.csv` and `<List Title>.csv` (secondary: [Letterboxd: Migrating from IMDb](https://letterboxd.com/about/migrating-from-imdb/)).
- Export is on the desktop site only. The mobile apps cannot export (secondary: [Listy's IMDb guide](https://listy.is/import/imdb/)).
- Watchlists, lists and check-ins hold at most 12,000 items each ([Lists FAQ](https://help.imdb.com/article/imdb/track-movies-tv/lists-faq/GNQMN47VZSE7KW38)) (confirmed). One user reported that a ratings list of more than 10,000 titles failed to export (secondary: [IMDb community: Ratings export in csv file](https://community-imdb.sprinklr.com/conversations/imdbcom/ratings-export-in-csv-file/642d284919cfd465229b3785)).

IMDb does not publish the columns. The headers below come from real exports kept as example files by [diego](https://github.com/ttybitnik/diego/tree/HEAD/examples/silo) (secondary).

### `ratings.csv`

```
Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors
tt0058003,10,2018-08-21,"Red Desert","Il deserto rosso",https://www.imdb.com/title/tt0058003,Movie,7.4,117,1964,"Drama",18182,"1965-02-08","Michelangelo Antonioni"
```

- `Your Rating` is a whole number from 1 to 10. "IMDb registered users can give a rating (from 1 to 10) on every released title in the database" ([Ratings FAQ](https://help.imdb.com/article/imdb/track-movies-tv/ratings-faq/G67Y87TFYYP6TWAV)) (confirmed).
- **Only the latest rating is kept.** "Any new rating on the same title will overwrite the previous one" (same page, confirmed). So the file has one row per title and no rating history.
- `Date Rated` uses the form `yyyy-mm-dd`, with no time (secondary, from the example file). It is the date of the latest rating. **It is not a watch date**: a rating can be given long after the viewing, and re-rating moves the date. Letterboxd's IMDb importer treats these dates as watched dates, and warns that its diary option cannot be undone if they are wrong (secondary: [Letterboxd: Migrating from IMDb](https://letterboxd.com/about/migrating-from-imdb/)). Trakt's IMDb importer does the same by default (secondary, see issue #3). Cairn should not do this silently.
- Older exports from before about 2024 lack `Original Title` (secondary: header comments in [TraktRater](https://github.com/damienhaynes/TraktRater/blob/HEAD/Sites/API/IMDb/IMDbRateItem.cs) and [RatS](https://github.com/StegSchreck/RatS/blob/HEAD/RatS/utils/file_impex.py)). Read columns by header name.

### `watchlist.csv`, list exports and `checkins.csv`

All three share one header (secondary, from diego's [watchlist](https://github.com/ttybitnik/diego/blob/HEAD/examples/silo/imdb_watchlist.csv) and [list](https://github.com/ttybitnik/diego/blob/HEAD/examples/silo/imdb_list.csv) examples):

```
Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
8,tt0054389,2016-01-15,2016-01-15,,"Shoot the Piano Player","Tirez sur le pianiste",https://www.imdb.com/title/tt0054389/,Movie,7.4,92,1960,"Crime, Drama, Thriller",21077,1962-07-23,"François Truffaut",,
```

- `Created` is the date the title was added to the list, as `yyyy-mm-dd`. `Modified` is when the entry was last changed. `Description` holds the note the user wrote on the entry (secondary).
- `Your Rating` and `Date Rated` repeat the user's rating, so a watchlist file also carries ratings. IMDb staff announced "Your ratings now appear in your exported lists" in February 2018 ([IMDb community: Updates to List Pages](https://community-imdb.sprinklr.com/conversations/imdbcom/updates-to-list-pages/5f4a79d78815453dba8cdc5f)) (confirmed that ratings were added. The column names are secondary).
- **Watchlist.** `Created` is a good "added to queue" date, at day precision. There is no priority beyond `Position`.
- **Check-ins.** A check-in records that you are watching, or have watched, a title. "We save all your check-ins so you can refer to them later in a list" ([Check-ins FAQ](https://help.imdb.com/article/imdb/track-movies-tv/check-ins-faq/GG59ELYW45FMC7J3)) (confirmed). The same title can appear more than once: an IMDb employee wrote that duplicates are "by design" because "check-ins are supposed to record every instance of your viewing of a title" ([IMDb community: Checkin List Allows duplicate entries](https://community-imdb.sprinklr.com/conversations/imdbcom/checkin-list-allows-duplicate-entries/63b8835548a8017448674151)) (confirmed). **This is the only rewatch record IMDb exports.**
- **Check-in dates cannot be set.** The FAQ says the check-in list is "the order you've seen titles in time, it would not make sense to adjust the time" (confirmed). An IMDb employee told a user who wanted to log a second viewing to add the title to the check-in list "for today's date" ([IMDb community: Introducing Watched Search Filters](https://community-imdb.sprinklr.com/conversations/imdbcom/introducing-watched-search-filters/69dd02e4f456cd179ebf5a66)) (confirmed). So `Created` on a check-in row is the day the user checked in. It is the true viewing date only if they checked in when they watched.
- Check-ins are the older feature, launched in 2011. An IMDb employee suggested that users "stop checking-in to new movies" and use Watched instead ([IMDb community: difference between watch history and check ins](https://community-imdb.sprinklr.com/conversations/imdbcom/difference-between-watch-history-and-check-ins/68e4752653b7872ee1bda1d0)) (confirmed). Expect check-in files to be short or empty for most users.

### Watched and watch history: no export

- "Watched is a new feature that enables registered IMDb customers to record what they've watched," without a rating, review or check-in ([IMDb help: Mark as watched FAQ](https://help.imdb.com/article/imdb/new-features-updates/mark-as-watched-faq/GR2SD7Y4LZVNHUVH), updated 28 January 2026) (confirmed). It replaced "Seen" on 31 March 2025 ([IMDb community: IMDb Introduces Watched](https://community-imdb.sprinklr.com/conversations/imdbcom/imdb-introduces-watched-formerly-known-as-seen/67ea80e2dedd5e250dbb2bdb)) (confirmed).
- Rating, reviewing or checking in to a title also adds it to the private "Your watch history" page (same two sources, confirmed).
- **It cannot be exported.** Asked for a CSV export, IMDb staff replied only "We will assess your request" (same announcement thread, confirmed). Neither FAQ mentions an export.
- **It needs no viewing date.** Marking a title watched is done "without needing to know when they watched it" (IMDb employee, [difference between watch history and check ins](https://community-imdb.sprinklr.com/conversations/imdbcom/difference-between-watch-history-and-check-ins/68e4752653b7872ee1bda1d0)) (confirmed). Watch history can be sorted by date watched ([Introducing Watched Search Filters](https://community-imdb.sprinklr.com/conversations/imdbcom/introducing-watched-search-filters/69dd02e4f456cd179ebf5a66)) (confirmed), but that date appears to be the day the title was marked, not a date the user chose (unconfirmed).
- A title can be marked watched once only, so Watched has no rewatches (secondary: forum replies by volunteer moderators).
- Users who only mark titles watched, without rating them, will get nothing for those titles from any export.

### TV series and episodes

- `Title Type` uses display names such as `Movie`, `TV Series`, `TV Mini Series`, `TV Episode`, `TV Movie`, `TV Special`, `TV Short` and `Video` (secondary: [IMDB-Trakt-Syncer](https://github.com/RileyXX/IMDB-Trakt-Syncer/blob/HEAD/IMDBTraktSyncer/imdbData.py)). The datasets use different values (`movie`, `tvSeries`, `tvEpisode`), so map both.
- Users can rate single episodes or the whole series, and "a TV series rating is not the weighted average of the ratings of individual episodes" ([Ratings FAQ](https://help.imdb.com/article/imdb/track-movies-tv/ratings-faq/G67Y87TFYYP6TWAV)) (confirmed). Episodes can also be added to lists by their id ([Lists FAQ](https://help.imdb.com/article/imdb/track-movies-tv/lists-faq/GNQMN47VZSE7KW38)) and checked in ([Check-ins FAQ](https://help.imdb.com/article/imdb/track-movies-tv/check-ins-faq/GG59ELYW45FMC7J3)) (both confirmed).
- **An episode row does not name its series.** The header has no parent id. Cairn can find the series from IMDb's free `title.episode` dataset, which maps each episode `tconst` to a `parentTconst`, `seasonNumber` and `episodeNumber` ([IMDb Non-Commercial Datasets](https://data.imdb.com/non-commercial-datasets/)) (confirmed). That file is about 50 MB compressed, so Cairn's metadata source (TMDB's find-by-IMDb-id, for example) may be the simpler route. How an episode's `Title` reads in the export is not checked.

### Identifiers

- `Const` is the IMDb title id, `tt` followed by digits (seen in every example row). It is the same `tconst` IMDb's datasets use as "alphanumeric unique identifier of the title" ([IMDb Non-Commercial Datasets](https://data.imdb.com/non-commercial-datasets/)) (confirmed). Trakt's export also carries IMDb ids (issue #3), so an IMDb import and a Trakt import can be merged on this id.

### API, RSS and other routes

- **No API for a user's own data.** IMDb's developer offering is licensed bulk data and an API sold through AWS Data Exchange. It covers titles, names, aggregate ratings and box office, with pricing on request ([IMDb Developer](https://data.imdb.com/)) (confirmed). It has no user accounts and no OAuth.
- **Non-commercial datasets.** Seven daily TSV files for "personal and non-commercial use": `title.basics`, `title.akas`, `title.crew`, `title.episode`, `title.principals`, `title.ratings` and `name.basics` ([IMDb Non-Commercial Datasets](https://data.imdb.com/non-commercial-datasets/)) (confirmed). They hold no per-user data. They can help match ids, but Cairn's own metadata source probably makes them unnecessary.
- **RSS is gone.** The old `rss.imdb.com` feeds for lists and ratings returned HTTP 404 when tried on 2026-11-24 (confirmed by test, on a public list). Users reported the feeds broken after IMDb's redesigns (secondary: [IMDb community: Lists: RSS feed for your ratings and other lists](https://community-imdb.sprinklr.com/conversations/imdbcom/lists-rss-feed-for-your-ratings-and-other-lists/5f4a79cc8815453dba8b4f23)). The check-ins FAQ still mentions an RSS button, which looks out of date.
- **Scraping is not worth it.** Export needs a signed-in session, and IMDb's login now has a captcha, which broke an automated exporter (secondary: [IMDb Export GitHub Action](https://github.com/marketplace/actions/imdb-export)). The user has to download the files by hand.

## Comparison with the v1 imports

- **Identifiers: better than Letterboxd.** Every IMDb row has a `tconst`, so there is no title-and-year guessing. Only Trakt is as good.
- **Dates: worse than everything except Goodreads.** Letterboxd has a watch date for each diary entry and Trakt has one for each play. IMDb has a real viewing record only in check-ins, which few people keep. Like Goodreads, most IMDb history arrives without a date.
- **Rewatches: check-ins only.** Ratings and Watched hold one entry per title.
- **Ratings: same scale as Trakt.** Both use 1–10 whole numbers, so no new scale is needed.
- **Watchlist: good.** It has a date added and a position, which is as good as Letterboxd's `watchlist.csv` and Trakt's `lists-watchlist`.
- **Effort: low.** Three CSV files with one shared list header and a simple ratings header.

## Recommendation for v1

Add IMDb as a fifth file import:
1. `watchlist.csv`: add each title to the queue, with `Created` as the date added.
2. `ratings.csv`: mark each title done with precision "unknown", and keep `Your Rating` on the 1–10 scale. Offer `Date Rated` as an opt-in "use the rating date as the watch date" at day precision. Leave it off by default, as it is not a viewing date.
3. `checkins.csv`, when present: one completion per row, with `Created` at day precision.
4. Custom lists: import as tags or collections, if Cairn has them. Otherwise skip them.

Design consequences for the spec:
- An item can be done with no date at all. IMDb makes this the common case, not an edge case.
- Merge on `tconst`, so that an IMDb import and a Trakt import of the same history (Trakt users often imported from IMDb) do not create two completions. Watch for Trakt plays whose date equals an IMDb `Date Rated`: those are the same rating, not a second viewing.
- Check-ins and ratings overlap: a checked-in title is often rated too. Take completions from check-ins, and only the rating from `ratings.csv`.

## To verify with real files before building

- The current headers of all three files, including whether `checkins.csv` uses the list header and whether `Created` on a check-in has a time.
- How an episode appears in `Title`, and whether `Year` is the episode's or the series' year.
- What the `exports` page offers, and whether the Watched list gains an export.
