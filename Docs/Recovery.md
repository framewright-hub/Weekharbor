# Recovering a plan

[User guide](UserGuide.md) · 1.1.0

**Preserve the current files before troubleshooting.** Quit every copy of Weekharbor. In Finder press Command-Shift-G and enter `~/Library/Application Support/Weekharbor`. Duplicate the entire folder to a private, dated location. Keep `plans.sqlite` and any companion files together. Do this before switching builds, even if the app still opens.

| Situation | First action |
| --- | --- |
| A schedule change was a mistake | Choose **History** and **Preview restore**. Check the proposed times. |
| A task or work record is missing | Check the selected profile, **Coursework** archive and **Work log** before replacing data. |
| The app closed during study | Review the active session and the last saved work entry. |
| The database cannot open | Keep the failed folder intact and follow the folder recovery steps below. |
| An export failed | Check the destination first. A calendar may already contain some sessions. |

## Keep a second copy

While the app is working, finish any active session and open **My plan**. Under **Tools**, choose **Save JSON backup…**. Use a new dated filename outside the application data folder. Wait for **Backup saved.** The app reads the saved file back to verify it.

JSON contains one open profile, including private task details, work history, calendar references and pending changes. A sample backup can also be selected for restore, so label it clearly. Keep copies private. JSON and the data folder exclude macOS permissions, external calendar contents and preferences stored separately by macOS.

## Replace My plan from JSON

1. Open **My plan** and finish any active session. Choose **Tools**, then **Restore JSON…**. Select a trusted Weekharbor backup.
2. Check the task and work entry counts. Choose **Cancel** if the profile or counts are unexpected. This operation replaces the whole personal profile, including edits since the backup.
3. Choose **Back up & restore**. Weekharbor verifies a copy of the current profile named `Before-restore-<id>.json` in its data folder before saving the replacement. Record the path shown. If saving fails, preserve that copy too.
4. Check courses, deadlines, progress, history and future sessions. Quit and reopen to check persistence. To reverse a mistaken replacement, repeat these steps with the recorded recovery copy.
5. Check calendar references, pending changes and the actual calendar separately before any publication. A local restore cannot reverse external writes.

If a backup is rejected, retain it and try another known good copy. The reader accepts schema 1 with a maximum of 32,000,000 bytes and 5,000 active and archived tasks combined. It also checks identifiers, times and records. Avoid editing a rejected file or overwriting the last working backup.

## After a crash or migration failure

For interrupted work, reopen **Rescue & focus**. Elapsed time since the last saved pause can be lost. Check the log before recording anything again. Use **Resume** to continue or **End & review** to correct actual minutes and remaining work, then **Save progress**. Recheck the schedule and any missed sessions.

On opening legacy profiles without extended planning data, the app verifies recovery files named `Plan-before-0.5.json` or `Sample-before-0.5.json`, sometimes with an additional unique suffix. These names refer to the older format. Profile updates share a database transaction. A failure can leave recovery files even when database changes roll back. Keep all copies.

If changes are disabled, check free space, folder permissions and build compatibility. An unsupported database version or failed integrity check can prevent opening. Avoid running two builds together or opening a newer database with an older build.

### Recover the whole folder

1. Quit the app, make the dated copy described above, then rename the original folder to a unique name such as `Weekharbor-held-2026-12-19`.
2. Copy a known good, closed-app backup into Application Support under the exact name `Weekharbor`. Use the matching app build. For a downgrade, use the earlier build and its own pre-upgrade backup.
3. If only a trusted JSON backup exists, leave the original folder safely renamed. Launch the compatible app to create a fresh database and restore JSON in **My plan**. This recovers one profile.
4. Check both profiles as applicable and reopen the app. If recovery fails, quit and move the attempted folder aside. Rename the held folder back to `Weekharbor` to return to the original state. Keep every copy until the result is verified.

Without a usable backup, preserve the folder for diagnosis. Avoid manual SQLite edits and repeated migration attempts on the only copy.

## After an export fails

**CSV, PDF, ICS or JSON.** Check free space and write access. Retry under a fresh filename in a local folder. Open the schedule file and check dates and session counts before relying on it. For JSON, check the success message and preview the counts through **Restore JSON…**, then choose **Cancel**.

**Apple Calendar.** Check the dedicated Weekharbor calendar for partial results. Reconnect the original account and check Calendar access in macOS Privacy & Security. Retain the local database and pending queue. Finish active work, verify the approved future schedule and open **Tools** followed by **Apple Calendar…**. Review the destination and current session count. Choose **Retry … pending changes…** when available and confirm only if the current schedule should replace outdated sessions there.

Retry checks the destination again against the current schedule. Verify titles, times, duplicates and obsolete entries in Calendar. If the original destination is missing, pending changes persist or events differ, stop and retain the error and backup. Avoid importing an ICS copy into the same calendar as a workaround. Recovery with a live account remains a separate verification step.
