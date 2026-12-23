# Cairn

Cairn keeps track of the books, films and series, albums, podcasts and courses the user means to get through, and keeps a look-back history of what they finished.

## Items

**Item**:
One work the user means to get through: a book, a film, a series, an album, a podcast or a course. Reading or watching it again adds an attempt to the same item and does not make a new one.
_Avoid_: Entry, title, media, thing

**Series**:
A TV series, tracked as one item across all its seasons.
_Avoid_: Show (for TV), season (as an item)

**Podcast**:
A whole podcast show, tracked as one item. Single episodes belong to Deepwell, not Cairn.
_Avoid_: Episode (as an item), feed

**Bounded run**:
A series or podcast with a known end, such as a limited series or a season that has closed. Only a bounded run can be finished, so an ongoing show stays in progress until it is dropped.

**Album**:
A music album, tracked as one item. It is finished after one full listen through.

**Course**:
A specific online course, tracked as one item and worked through lesson by lesson. Learning that has no single resource behind it is not tracked as such: its books and courses are the items.
_Avoid_: Study topic, learning goal, subject

**Format**:
The form the user took an item in on one attempt, such as paper, ebook or audiobook. An audiobook is a book in audio format, not a separate kind of item.
_Avoid_: Edition, medium

## Adding items

**Library**:
Cairn's own folder of items, one file per item, kept in iCloud Drive › Cairn. Deepwell's library and the Clippings folder are sources Cairn reads, not part of its library.
_Avoid_: Database, vault, collection

**Origin**:
Where an attempt or rating came from: entered in Cairn, or imported from Goodreads or IMDb.
_Avoid_: Source (that means the link to a work's page online)

**Duplicate**:
A new item that is the same work as one in the library: the same type, and either a shared external ID or the same title and year. Cairn does not add it and offers to open the existing item.
_Avoid_: Copy, clash

**Match**:
The work in a metadata source (Open Library, TMDB, MusicBrainz or a podcast feed) that an item is tied to. A hand-entered item has no match.
_Avoid_: Lookup result, link

**Import**:
Reading an export file from another service (Goodreads or IMDb) into items, attempts and completions. Running the same import again adds only what is new.
_Avoid_: Sync, migration

**Review list**:
The import rows that Cairn could not match with certainty, waiting for the user to pick a match, enter the item by hand or skip the row.
_Avoid_: Conflicts, errors

## Queue and deadlines

**Queue**:
The one ranked list of every queued item, across all types, in the order the user sets. Filtering by type keeps that order.
_Avoid_: Backlog, to-do list, wish list, watchlist

**Deadline**:
A date by which the user means to finish an item, with an optional note on why, such as "book club" or "leaves Netflix".
_Avoid_: Due date, target

**Pace**:
How much of an item the user typically gets through in a day for each type, such as 30 pages or one episode. It is used to work out start-by dates.

**Start-by date**:
The latest day to start an item and still finish it by its deadline at the user's pace, with a few days' slack. From a week before that day, the item is shown above the queue without losing its place in it.
_Avoid_: Reminder date

**Deadline reminder**:
The single notification Cairn sends on an item's start-by date, saying it is time to start.
_Avoid_: Alert, nudge

**Behind**:
An in-progress item with a deadline that, at the user's pace from today, would finish after its start-by slack runs out (deadline − 3 days). It is "will miss" once it would finish after the deadline itself. Items without a deadline are never behind.
_Avoid_: Late, overdue, falling behind (as a status)

**Behind alert**:
The notification Cairn sends when an item first becomes behind, and once more if it gets to "will miss". Logging progress resets it.
_Avoid_: Nudge, warning

**Missed deadline**:
A deadline that passed before the item was finished. The user is asked once to keep the item, set a new date or drop it.

## Pieces

**Piece**:
A short thing the user has finished, such as an article, a video or a podcast episode. It appears in the look-back, but it is not an item: it is never queued and has no attempts.
_Avoid_: Clipping (for the concept), short-form, entry

**Clipping**:
A note in the user's Clippings folder that records a piece they have finished. Its creation date is the day the piece was finished.
_Avoid_: Bookmark, saved article

**Look-back**:
The history of everything the user has finished: the completions of items and the pieces from Deepwell and Clippings.
_Avoid_: Log, timeline, archive

## Progress and history

**Attempt**:
One go at an item, from starting it to finishing or dropping it, with its start and end dates, format and progress. An item keeps every attempt.
_Avoid_: Read-through, viewing, session

**Progress**:
How far the current attempt has got, in the item's own unit: pages or percent, listening time, season and episode, episodes, or lessons. Films and albums have none. For a series it is the last episode finished, so "S1 E3" means episode 3 is watched, and it shows as "Watched up to S1 E3, 18 Dec".

**Episode entry**:
One finished episode of a series, stored on the attempt with its season, episode and the day it was watched. Logging an episode adds an entry and moves the position to the highest episode logged, comparing season first. Logging an earlier episode adds its entry and leaves the position where it is. Skipped episodes get no entries. Logging an episode again, such as a rewatch, adds a second entry. A wrong entry is deleted and logged again; the file keeps deleted entries so an iCloud conflict does not bring them back. Logging a season's last episode, when TMDB gave the season's episode count, also records that season's finish.
_Avoid_: Watch, episode log, view

**Completion**:
A finished attempt, or the finishing of one season of a series, with a date and how precise that date is. An item can have several completions.
_Avoid_: Read, watch, finish date

**Rating**:
The user's current view of an item, as 1 to 5 whole stars. An item has at most one rating, and rating it again replaces it. A rating imported on another scale keeps its original value.
_Avoid_: Score, review

**Date precision**:
How exactly a date is known: day, month, year, or unknown.

**Status**:
Where an item stands: queued, in progress, paused, done or dropped. It follows from the item's attempts, except that a done or dropped item can be queued again.

**Paused**:
An attempt set aside on purpose with the intention of coming back. Progress is kept, and the item puts no pressure on the queue.
_Avoid_: On hold

**Dropped**:
Given up. The attempt ends with the progress it reached, and the item can be queued again for a new attempt.
_Avoid_: Abandoned, did not finish, DNF

**Summary**:
A short description of what an item is about, taken from its match or written by hand. It is kept apart from the user's notes.
_Avoid_: Overview, blurb, synopsis

**Genre**:
A kind of work an item belongs to, such as drama or jazz, taken from its match or written by hand. An item can have several.
_Avoid_: Category, tag (tags are the user's own labels)

**Pick for me**:
Three suggestions from the user's queued and paused items for how they say they feel, each with a reason. It never suggests works outside the library.
_Avoid_: Recommendation, mood search

**Reason added**:
A short note saying where an item came from, such as who recommended it.
_Avoid_: Source (that means the link to its page online)

## Sessions and devices

**Session**:
A block of time booked to work on one item, kept as an event in the user's calendar and linked back to the item. Cairn writes it through Apple Calendar, so a Google account added there is covered too.
_Avoid_: Slot, appointment, reading time

**Missed session**:
A session that ended with no progress logged on its item since it started. Cairn offers a reschedule but sends no notification.
_Avoid_: Skipped session

**Usual time**:
The start time Cairn uses for new sessions, learned from the times the user books sessions at. "Next free evening" is the next day with a session's length free from the usual time.
_Avoid_: Preferred slot, evening window

**Amount per session**:
How much of an item the user gets through in one session for each type, such as 45 pages, 2 episodes or 1 lesson. It turns a deadline into the number of sessions needed.
_Avoid_: Session pace (pace is per day)

**Today view**:
The short list of what needs the user now: the next session, the items that are behind or have a missed session, and the in-progress items with a quick +1. It is the Mac menu bar panel and the iPhone app's first tab.
_Avoid_: Dashboard, home, overview

