# Weekharbor

Weekharbor is a study planner for Mac. Give it your deadlines, available hours and the length of each study session. It checks which assignments fit, explains conflicts and lets you try a different week before you commit. Planning works offline without an account.

**1.1.0 · Build 12 · Apple silicon · macOS 14+ target · English interface**

[Download for Mac](https://github.com/framewright-hub/Weekharbor/releases/latest/download/Weekharbor-macOS-arm64.zip) · [User guide (PDF)](Docs/Weekharbor-User-Guide.pdf) · [Online guide](Docs/UserGuide.md) · [Recovery](Docs/Recovery.md) · [Releases](https://github.com/framewright-hub/Weekharbor/releases)

> **Before installing**
> This build is ad hoc signed and has no Apple Developer ID signature or notarization. macOS may block it. You can review and build the source in Xcode. [Apple explains how macOS checks downloaded apps](https://support.apple.com/en-us/102445).

![The sample week in Today showing the next study session and available time](Docs/Today.png)

## First five minutes

1. Unzip the download, move Weekharbor.app to Applications and open it. If you already have a plan, [back it up](Docs/Recovery.md) and quit the old app before replacing it.
2. Choose **Explore sample week**, then **What if…**. A new shift leaves enough total time but breaks up the only window for a two-hour lab.
3. Choose **Show correction**. See why an extra half hour on Tuesday helps when the same half hour on Wednesday doesn't. Compare the proposed sessions and choose **Apply this plan** or **Discard preview**.
4. Choose **Switch to my plan**. Set study windows in **Week**, add a course and task in **Coursework**, then open **Today** to review your schedule.

## What you can do

| View | Features |
| --- | --- |
| **Today** | See your next approved session, the next three entries and upcoming commitments. Hide times, start or pin work, review suggestions and compare available time with work due today, over seven days, at a deadline or across the whole plan. |
| **Week** | Switch between day and week, add study windows, mark deep work hours, protect breaks and travel, set a daily cap and place sessions. Drag, resize in 15-minute steps, edit by keyboard, lock, split, merge or move work earlier. |
| **Semester** | Compare time available with work due by week and by deadline. Identify unscheduled work, missing estimates and tight deadlines even when the total balance is positive. |
| **Coursework** | Create and filter color-coded courses. Add, edit, archive and restore tasks. Set a project label, earliest start, deadline, estimated minutes, session limits, focus needs, preferred hour, priority and prerequisites. |
| **What if…** | Preview a lost time slot, a later start or an extra assignment. Compare capacity, balance and affected sessions. Review suggested window extensions before applying changes. |
| **Rescue & focus** | Start, pause and resume a timer, review missed work, find extra time and record partial or completed work. Log minutes, remaining effort and units studied, including work done elsewhere. |
| **History** | Name a schedule, undo or redo a change and preview earlier sessions against current constraints and progress. |
| **Tools** | Choose System, Light or Dark appearance, follow the Mac time zone or search for a custom zone, manage files, Calendar, backups, shortcuts, reminders and updates. |

**Planning modes.** In Assisted mode, review a proposed schedule before accepting it. Manual saves your own placements. Automatic can adopt a feasible schedule when there's no active session or pending redo. A search can finish without a verdict. Check the explanation and missing estimates before relying on a plan.

**Menu bar and reminders.** Check the next session and time balance, start or postpone work, add a task or reopen the window. Set an optional global shortcut, reminder lead time and quiet hours. Notifications need permission and use your personal plan.

**Files and Apple Calendar.** Import CSV or ICS, or paste spreadsheet rows. Map columns, confirm ambiguous dates and review changes, duplicates and skipped rows. Export a schedule as CSV, ICS or PDF. With permission, preview 16 weeks of calendar events, handle all-day events as deadlines or busy days, and publish approved sessions to a separate Weekharbor calendar. Choose neutral titles to keep task names out of ICS or published events. Calendar refresh is manual.

**Data and privacy.** The sample and personal plan are separate profiles in a local SQLite database. Resetting the sample leaves your plan intact. A verified JSON backup covers the open profile. Restoring replaces My plan after saving a recovery copy. Keep backups private. Calendar accounts may sync events, and notifications may display task names. Checking for updates contacts GitHub without sending plan data. Weekharbor has no analytics service.

## Updating

In **Tools → Updates**, choose **Check for updates**. Review the release notes and choose **Download** if a newer stable version is available. Weekharbor checks the ZIP size and SHA-256 against GitHub release metadata before revealing it in Finder. This checks file integrity. It cannot establish the publisher's identity.

Finish any active session, save a JSON backup, quit with Command-Q and keep the previous app. Unzip the new build and replace the app in Applications. Reopen Tools to check the installed version. For versions before 1.1.0, use the download link above once. [See the release procedure](Docs/Releasing.md) for asset naming, verification and rollback.

## Build and test

Open `Weekharbor.xcodeproj` in Xcode with Swift 5.10 support, select Weekharbor and run on My Mac. The app uses system frameworks and SQLite. There are no external Swift packages. XcodeGen can regenerate the project from `project.yml`.

```sh
swift test
swift test -c release
python3 Docs/Reference.py
```

For a temporary, in-memory sample, quit other copies and run `open -n /Applications/Weekharbor.app --args --temporary-demo`. Mac preferences and permissions still apply. The optional [UI audit](Docs/Releasing.md) uses an isolated bundle and requires Accessibility access.

The macOS 14 deployment target is not a test result on every supported version. This repository includes no open-source license.
