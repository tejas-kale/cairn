# Cairn v2 spec: proactive Cairn

v2 makes Cairn tell the owner when something needs attention. It also lets them book time in their calendar and act from the menu bar or an iPhone companion app. It builds on [the v1 spec](spec.md) and changes only what is written here. Terms in **bold** are defined in [GLOSSARY.md](GLOSSARY.md).

The interactive mockups are in [docs/explain/2026-12-11-proactive-mockups.html](docs/explain/2026-12-11-proactive-mockups.html). They show every screen and interaction below, and the owner has approved them.

## 1. Scope

**In v2**
- **Behind alerts** for items with a deadline.
- **Sessions**: calendar events booked against an item, with quick rescheduling.
- A **Today view** in the Mac menu bar.
- An iPhone companion app (Today, Now, Settings) that shares the iCloud Drive library.

**Changes to the v1 spec**
- §1 "Not in v1" listed an iPhone app, syncing across devices, scheduled sessions and a menu bar. v2 brings in the iPhone app, iCloud sharing between one Mac and one iPhone, sessions and the menu bar.
- §7 said a deadline reminder is a Mac notification and that nothing else notifies. In v2 the iPhone sends notifications, the Mac sends them only if the owner turns that on, and **behind alerts** are added.

**Still out**
- Direct Google Calendar access. A Google account added to Apple Calendar is covered through EventKit. The 7-day sign-in problem in [issue #10](https://github.com/tejas-kale/cairn/issues/10) still applies to anything direct.
- Cairn planning sessions by itself, and items without a deadline counting as behind.
- Widgets, Apple Watch, iPad, and full feature parity on iPhone. Parity may come later, so the iPhone code should not rule it out.

## 2. Behind

- An in-progress item with a deadline is **behind** when, at the owner's pace from today, it would finish after deadline − 3 days (the same slack as the start-by date). Finish date = today + ⌈remaining ÷ pace⌉ days.
- It **will miss** when that finish date is after the deadline itself.
- Example: page 312 of 796 at 30 pages a day finishes on 28 Dec. With a deadline of 30 Dec, the book is behind.
- The Today view also flags an item that has a **missed session**, even when it is not behind.

## 3. Notifications

| Notification | When | Actions |
|---|---|---|
| Deadline reminder (v1) | 09:00 on the start-by date | Open |
| **Behind alert** | When the item first becomes behind; once more if it reaches "will miss" | Add Session, Push Deadline, Open |

- Logging progress resets the alert, so the item can alert again if it falls behind later.
- Missed sessions never send a notification.
- **Which device sends:** the iPhone, while the app is installed. The Mac sends them only when "Also notify on this Mac" is on (off by default), so the owner never gets both unless they ask for it.
- From a behind alert, **Add Session** books the next free evening at the usual time. **Push Deadline** moves the deadline to the finish date + 3 days.

## 4. Sessions

- A session is an EventKit event in one default calendar, chosen in Settings on each device. Each event carries a `cairn://item/<id>` link, and Cairn finds its sessions by that link. The calendar is the only record of a session: nothing about sessions is written to the library.
- Cairn asks for **full calendar access** on each device. It needs to read events to find free time, warn about clashes and list an item's sessions. Calendar data stays on the device.
- **Creating a session:** "Add Session" on the item page, in the Today view and from a behind alert. The owner picks a date and a start time. The defaults are the next free evening at the **usual time**, for 1½ hours. The title is "Read / Watch / Listen / Study: <title>".
- **Usual time:** learned from the start times of the owner's past sessions, falling back to 21:00 when there is no history. The "next free evening" is the first day from tomorrow with the session's length free from the usual time. Example: sessions running 21:00–22:30.
- **Missed session:** a session that ended with no progress logged on its item since it started. Its row offers **Move to <next free evening>** in one click, plus "Tomorrow, same time" (warning if it clashes) and "Choose…".
- **Pushing a deadline** leaves booked sessions where they are. Cairn works out the sessions needed as ⌈remaining ÷ **amount per session**⌉ and subtracts the sessions already booked before the new date. It then offers **Push and Add N Sessions** next to **Push Only**.
- **Amount per session** is set per type in Settings. Defaults: 45 pages, 2 episodes, 1 lesson. These defaults are an assumption and the owner can change them.

## 5. Mac: menu bar Today view

- `MenuBarExtra` with the window style. Cairn opens at login (a Settings switch, on by default, separate from the switch that shows Today in the menu bar). The icon gets an orange dot while any item is behind or has a missed session.
- **Header:** "Today", the date, and a gear menu (Open Cairn ⌘O, Settings… ⌘,, Quit Cairn ⌘Q).
- **Next:** one line for the next session (time, title, "in 1 h 18 min", end time), with a "…" menu: reschedule (next free evening / tomorrow same time / choose), Open in Calendar, Delete Session.
- **One row per in-progress item:** a type tile, the title, the progress, and a +1 button. The +1 adds one day's pace for books, one episode or one lesson. Clicking the title opens a popover where the owner can type the exact position.
- **Status line** (orange) only when the item is behind or has a missed session, with one action:
  - Behind: **Catch Up ▾**, which offers moving the missed session (if any), Add Session…, Push Deadline…, and Open in Cairn.
  - Only a missed session: **Move to <next free evening>**.
- No "Time to start" section and no footer.

**Item page (main window):** the Deadline section gains a behind line with Add Session and Push Deadline…. A new **Sessions** section lists the item's missed and upcoming sessions, each with a reschedule menu, plus an Add Session popover (date picker, time, length; the calendar comes from Settings).

## 6. iPhone app

- SwiftUI, iOS 26, installed through TestFlight. It reads and writes the same iCloud Drive › Cairn library.
- **Today tab:**
  - An **Up next** card for the next session: time, title, progress bar, Log Progress and Reschedule.
  - **Needs Attention:** behind items (Add Session, Push Deadline) and missed sessions (Move to …).
  - **Coming Up:** later sessions.
  - **Time to Start** and **In Progress**: type tiles, progress bars and a +1 button.
  - The tab shows a badge with the number of items that need attention.
- **Now tab:** in-progress and paused items. Tapping one opens the item page: exact position, +1, deadline, sessions, and Pause / Finish / Drop.
- **Settings tab:** deadline reminders, behind alerts, reminder time, calendar, default length, usual time (learned) and amount per session. There is no library location row.
- Sheets for Log Progress, Add Session, Reschedule and Push Deadline. Context menus for session actions.
- **Lock screen:** a long-press on a behind alert shows Add Session, Push Deadline and Open.

## 7. Sync between Mac and iPhone

- Both devices read and write the item files in iCloud Drive. There is no other sync.
- When both change one item before iCloud syncs, Cairn resolves the file conflict itself, without asking:
  - The higher progress on the open attempt wins.
  - Other field changes from both versions are combined.
  - On a true clash, the newest edit wins.
- Sessions live in the calendar, so they never conflict in the library.

## 8. Settings additions

| Setting | Stored in | Default |
|---|---|---|
| Behind alerts on or off | `Cairn.yaml` | on |
| Also notify on this Mac | Mac preferences | off |
| Session calendar | device preferences | chosen on first use |
| Default session length | `Cairn.yaml` | 1½ hours |
| Usual time | learned; fallback in `Cairn.yaml` | 21:00 |
| Amount per session (book, series, course) | `Cairn.yaml` | 45 pages, 2 episodes, 1 lesson |
| Show Today in the menu bar | Mac preferences | on |
| Open at login | Mac preferences | on |

## 9. Left to the build

1. How "usual time" is learned: the most common start time over the last N sessions is enough.
2. The amount per session for films, albums and podcasts. Films and albums count as one session; podcasts follow series.
3. What the iPhone does when iCloud Drive is off or still downloading. Show the v1 library banners.
4. Pace and amount per session for audiobook minutes. Follow the v1 progress units.
