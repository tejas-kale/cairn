# Metadata sources for each media type

Research for [#2](https://github.com/tejas-kale/cairn/issues/2). Checked against official docs and terms on 24 November 2026. Each claim cites its source. Where a source says nothing on a point, this note says so rather than guessing.

## Answer

| Media type | Recommended primary | Fallback | Main caveat |
|---|---|---|---|
| Books | Open Library | Google Books | Open Library's cover lookups by ISBN are limited to 100 per IP every 5 minutes. Look up by cover ID or OLID, which are not limited. |
| Audiobooks | iTunes Search API (`media=audiobook`) | Open Library for the print edition | Apple's terms let artwork be used "only to promote store content", next to a store badge. |
| Films and TV series | TMDB | OMDb | Free for non-commercial use only. Requires the TMDB logo and a disclaimer. Nothing may be cached for longer than 6 months. |
| Albums | MusicBrainz + Cover Art Archive | iTunes Search API | 1 request per second per IP, and a User-Agent naming the app is required. |
| Podcasts | iTunes Search API to find the show, then the show's own RSS feed for episodes | Podcast Index | The iTunes artwork terms apply. The feed is the publisher's own data. |
| Courses | None. Enter courses by hand and read Open Graph tags from the course URL. | n/a | No open course catalogue API is available. Udemy closed its Affiliate API to newcomers, and Coursera's is undocumented. |

Two cross-cutting findings:

- **Image caching:** Only Open Library, MusicBrainz/Cover Art Archive and a podcast's own RSS feed leave Cairn free to keep images locally with no explicit limit. TMDB allows caching for up to 6 months. Google Books and Podcast Index allow only what the HTTP cache headers permit. Apple says nothing on storing artwork, but limits its use to promoting the store. Cairn's Markdown files should therefore store the source ID and the image URL. Downloaded images should be treated as a cache that can be refreshed, not as permanent data.
- **Attribution:** If Cairn uses TMDB, Google Books or Apple, it needs a Credits/About section, and TMDB requires its logo there.

## Books

### Open Library (recommended)

- **Returns:** works, editions, ISBN lookups, authors and covers, through the Books, Search and Covers APIs ([developers/api](https://openlibrary.org/developers/api)).
- **API key:** none. Apps are asked to register their use case through a form, and frequent callers are asked to send a `User-Agent` with the app name and a contact address ([developers/api](https://openlibrary.org/developers/api)).
- **Rate limits:** 1 request per second for unidentified requests. Identified requests (with a User-Agent and email) get 3 per second ([developers/api](https://openlibrary.org/developers/api)). For covers, "access by ids other than CoverID and OLID are rate-limited. Currently only 100 requests/IP are allowed for every 5 minutes". Going over the limit returns 403 ([Covers API](https://openlibrary.org/dev/docs/api/covers)).
- **Bulk use:** do "not use our APIs to bulk download metadata". Use the monthly dumps instead ([developers/api](https://openlibrary.org/developers/api)). "Please, do not crawl our cover API" ([Covers API](https://openlibrary.org/dev/docs/api/covers)).
- **Licence:** "The Internet Archive does not assert any new copyright or other proprietary rights over any of the material", with the warning that "there may be existing rights issues on some contributions" ([licensing](https://openlibrary.org/developers/licensing)). No specific licence is stated for covers.
- **Attribution:** "A courtesy link back to Open Library is appreciated" ([Covers API](https://openlibrary.org/dev/docs/api/covers)). It is not required.
- **Caching images:** the docs have no caching policy. The covers API is "intended for displaying covers on public facing websites and not for bulk download" ([Covers API](https://openlibrary.org/dev/docs/api/covers)). Caching the covers of books the user has added is consistent with that. Pre-fetching covers in bulk is not.

### Google Books API (fallback)

- **Returns:** `industryIdentifiers` (ISBN_10/ISBN_13), `pageCount`, `imageLinks` (smallThumbnail up to extraLarge), authors, publisher, date, description and categories ([Using the API](https://developers.google.com/books/docs/v1/using)).
- **API key:** public data needs an API key or an OAuth token: "A request that does not provide an OAuth 2.0 token must send an API key" ([Using the API](https://developers.google.com/books/docs/v1/using)).
- **Rate limits:** not stated in the docs. The quota is set per project in the Google Cloud console ([Using the API](https://developers.google.com/books/docs/v1/using)).
- **Terms:** no fees may be charged to users, and content must be removed on request ([Books API terms](https://developers.google.com/books/terms)). Under the Google APIs Terms, you may not "Scrape, build databases, or otherwise create permanent copies of such content, or keep cached copies longer than permitted by the cache header" (§5e) ([Google APIs Terms](https://developers.google.com/terms)).
- **Attribution:** "Google must be given attribution". The rules are a "powered by Google" graphic, a link from every result to Google Books, unaltered results, and no mixing of Google results with third-party results ([branding](https://developers.google.com/books/branding)).
- **Caching images:** only for as long as the cache headers allow. Writing cover files permanently into a library conflicts with §5e. **Do not make Google Books the primary source.** If it is used as a fallback, store the volume ID, not copied metadata, or refresh the data.

### Audiobooks

- **iTunes Search API** supports `media=audiobook` ([Search API](https://performance-partners.apple.com/search-api)). A live lookup confirmed that audiobook records come back with `wrapperType: "audiobook"`. The terms are covered under Podcasts below.
- No official Audible API for catalogue metadata was found. For ISBN, page count and print cover, fall back to the print edition in Open Library.

## Films and TV series

### TMDB (recommended)

- **Returns:** films, TV series, seasons and episodes, posters and backdrops (see the [API reference](https://developer.themoviedb.org/reference/intro/getting-started)).
- **API key:** yes, free, applied for from account settings ([FAQ](https://developer.themoviedb.org/docs/faq)).
- **Rate limits:** the old limit of 40 requests per 10 seconds was disabled in December 2019. Upper limits remain "somewhere in the 40 requests per second range", and clients should respect HTTP 429 ([rate limiting](https://developer.themoviedb.org/docs/rate-limiting)).
- **Licence:** "free to use for non-commercial purposes as long as you attribute TMDB". Commercial use needs a separate licence ([FAQ](https://developer.themoviedb.org/docs/faq); [terms §1.A, §2.A](https://www.themoviedb.org/api-terms-of-use)). A personal app is non-commercial. A paid App Store release would not be.
- **Attribution:** "You shall use the TMDB logo to identify your use of the TMDB APIs". The notice "This product uses the TMDB API but is not endorsed or certified by TMDB" must appear in an About or Credits section ([FAQ](https://developer.themoviedb.org/docs/faq)).
- **Caching images:** do not "cache, for longer than 6 months, any information obtained through or from TMDB". All cached content must be purged on termination ([terms §1.C, §1.D](https://www.themoviedb.org/api-terms-of-use)). Images count as TMDB Content. **This affects Cairn's design.** Store the TMDB ID and image path in the item's Markdown file, and refresh or re-fetch posters within 6 months. Do not copy TMDB plot text into the files permanently.

### OMDb (fallback)

- **Returns:** films, series and episodes by title or IMDb ID. Series records include `totalSeasons`, and all the episodes of a season can be fetched with the `Season` parameter ([omdbapi.com](https://www.omdbapi.com/)).
- **API key:** yes. The free tier has a "1,000 daily limit" ([apikey](https://www.omdbapi.com/apikey.aspx)).
- **Licence:** "All content licensed under CC BY-NC 4.0" ([omdbapi.com](https://www.omdbapi.com/)).
- **Posters:** "The Poster API is only available to patrons" ([omdbapi.com](https://www.omdbapi.com/)).
- **Verdict:** usable for text data only. TMDB is better on images and on episode detail.

## Albums

### MusicBrainz + Cover Art Archive (recommended)

- **Returns:** releases and release groups with track lists (MusicBrainz). Front and back artwork with 250, 500 and 1200 px thumbnails (Cover Art Archive) ([CAA API](https://musicbrainz.org/doc/Cover_Art_Archive/API)). A live call on a release group returned `front: true` with 250/500/1200 thumbnails. Image requests return 307 redirects to archive.org.
- **API key:** none. **A User-Agent is required**: "Application name/<version> ( contact-url )". Blank or generic library User-Agents are throttled harder ([rate limiting](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting)).
- **Rate limits:** MusicBrainz allows "on average 1 request per second" per source IP, and over-limit requests return 503 ([rate limiting](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting)). The Cover Art Archive has "no rate limiting rules in place" ([CAA API](https://musicbrainz.org/doc/Cover_Art_Archive/API)).
- **Licence:** core data is CC0. Supplementary data is CC BY-NC-SA 3.0 ([data licence](https://musicbrainz.org/doc/About/Data_License)). No licence is given for cover images: "Use the images at your own risk… Be respectful of the rights of the artists and labels" ([Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive)).
- **Caching images:** neither source restricts it. It is the safest source for keeping album artwork locally.

### iTunes Search API (fallback, and better coverage of commercial releases)

- `lookup?id=<collectionId>&entity=song` returns the album plus its tracks. A live check on one album returned 13 results: one `collection` and twelve `track`s. The rest of the terms are covered under Podcasts.

## Podcasts

### iTunes Search API to find the show, then the RSS feed (recommended)

- **Returns:** podcast search results with `feedUrl`, `artworkUrl600`, `collectionId` and `trackCount`. A live call confirmed all four fields. Supported media types include podcast, music, audiobook, ebook, movie and tvShow ([Search API](https://performance-partners.apple.com/search-api)).
- **API key:** none. **Rate limit:** "approximately 20 calls per minute (subject to change)" ([Search API](https://performance-partners.apple.com/search-api)).
- **Terms:** promotional content, including album art, may be used "only to promote store content and not for entertainment purposes". It must sit next to a "Download on iTunes/App Store" badge. Previews are streamed only and must not be cached ([Search API](https://performance-partners.apple.com/search-api)). The terms say nothing on storing artwork, beyond advising caching of search and lookup requests.
- **Episode lists:** the API returns the show, not its full episode history. Read the show's `feedUrl` RSS feed for episodes and their artwork. That is the publisher's own data, and no third-party API terms apply to it.
- **Risk:** showing Apple artwork in a personal tracker, with no store badge, does not fit "only to promote store content". Prefer the RSS feed's `<itunes:image>` for podcast artwork. Use Apple only to find the feed.

### Podcast Index (alternative)

- **API key:** a free key and secret, with `User-Agent`, `X-Auth-Date`, `X-Auth-Key` and `Authorization` headers on every request ([API spec root](https://github.com/Podcastindex-org/docs-api/blob/master/api_src/root.yaml)).
- **Rate limits:** limits are "set and enforced… in our sole discretion". No figures are published ([ToS §2.4](https://github.com/Podcastindex-org/legal/blob/main/TermsOfService.md)).
- **Caching:** the same wording as Google's: no "permanent copies of such content, or keep cached copies longer than permitted by the cache header" ([ToS §5.5](https://github.com/Podcastindex-org/legal/blob/main/TermsOfService.md)).
- **Verdict:** no better than iTunes plus RSS for Cairn, and the terms are stricter. Use it only if iTunes search proves inadequate.

## Courses

- **No open catalogue API was found.** Udemy's Affiliate API closed to new users from 1 January 2025, according to the wrapper projects' notices. Udemy's remaining APIs are for Udemy Business customers ([Udemy partner support](https://partnersupport.udemy.com/hc/en-us/articles/13759903408791--Udemy-Business-Web-APIs-Use-Cases-and-Best-Practices)). Coursera's `courses.v1` endpoint is visible only through unofficial mirrors, and `building.coursera.org` redirects, so its terms could not be confirmed from a primary source.
- **Recommendation:** enter courses by hand. Optionally, paste a URL and Cairn reads the page's Open Graph `og:title`, `og:image` and `og:description`. Any lesson count is typed in by the user.

## Open questions for the spec

1. Will Cairn ever be distributed commercially? If so, TMDB needs a commercial licence and MusicBrainz's supplementary data is non-commercial.
2. Should item files store only IDs and URLs, with images in a cache folder that can be rebuilt? This finding suggests yes, mainly because of TMDB's 6-month rule.
