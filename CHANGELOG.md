# Changelog

Release notes for each version are on
[GitHub Releases](https://github.com/combinatrix-ai/until/releases). This file
collects what is ready for the next one.

## Unreleased

### New
- **Setup window.** The first time you open Until, a short window shows what it
  does, lets you scrub through a sample day, connects your calendars, and points
  at Until in the menubar. If you close it early, it comes back the next time you
  open Until. You can also see it again from Settings.

### Changed
- New installs no longer launch at login by default. Setup asks instead. If you
  already use Until, your setting stays as it is.

## 1.3.1 — 2026-12-10

### Fixed
- A scheduled reminder no longer appears a second time when Until refreshes before the event starts.
- After your Mac wakes, Until refreshes reminders to account for events that moved or were canceled. If a meeting started while your Mac was asleep, Until can still remind you while it is in progress.
- Event details show the calendar name once when it matches the account email address.

## 1.3.0 — 2026-12-05

### New
- **Important events.** Mark an event, or every event in a recurring series,
  as Important from its "…" or right-click menu. An Important event always
  gets a full-screen start alert, with a sound until you dismiss it, even
  when start alerts are off. The lead time and the sound are in Settings.
  Marks live in Until's settings; your calendar is not changed.

### Changed
- The timeline is quieter: a red line marks the current time, free gaps show
  only their length, past events are no longer struck through, and the
  upcoming card counts the other guests.
- Event menus drop the "Already attached" and "Add more" headings.
- Quit moves to the right end of the popover footer.

### Fixed
- Event descriptions written as plain text keep their line breaks.

## 1.2.0 — 2026-12-04

### New
- **Calendars on this Mac.** Until can show everything the Calendar app
  already syncs — iCloud, Google, Outlook/Exchange, CalDAV — without signing
  in. Mac calendars and Google accounts work side by side, and events that
  appear through both are merged.
- **Try it with a sample day.** The first-run popover can show a sample day
  before you connect a calendar.
- **Start alert.** Optionally put the meeting on screen as it starts, as a
  floating card or a full-screen takeover on every display, with Join, Snooze
  1 min, and Dismiss.
- **Join shortcut.** A global shortcut joins the meeting in the menubar, or
  the one that is running or about to start.
- **Desktop widgets** with today's agenda, in medium and large sizes.
- **Today at a glance.** The popover footer shows how many events are left,
  how much of the day is booked, and the longest free stretch.
- **Links from the invite.** The upcoming card shows up to three docs,
  designs, or pull requests linked from the event.

### Changed
- Meeting links from 30+ services are recognized, including Slack huddles,
  Discord, Jitsi, FaceTime, Amazon Chime, Gather, Tuple, Lark, and Tencent
  Meeting. Zoom and Teams links can open in their desktop apps.
- The menubar can show only the countdown, hiding the event title.
- Until runs natively on Intel Macs as well as Apple Silicon.

### Fixed
- In the last seconds before an event starts, the menubar shows "now"
  instead of "in now".
- An event whose location is only a meeting link shows the service name
  (Google Meet, Zoom, …) instead of the raw URL.
