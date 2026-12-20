# Using Weekharbor

[Overview](../README.md) · [Data recovery](Recovery.md) · 1.1.0

## Try a change without touching your own plan

Choose **Explore sample week**. The sample starts on Monday, September 14, 2026 in the system time zone. Its tasks and schedule are separate from **My plan**. If the app reopens a previous plan, use the **Plan** menu and choose **Switch plan** as needed. Finish any active session first.

On **Today**, select **What if…**. A Wednesday shift leaves enough study minutes overall, but the lab requires two uninterrupted hours. Another 30 minutes on Wednesday still leaves the lab without a long enough slot. Select **Show correction**. Starting Tuesday at 2:00 pm instead of 2:30 pm creates a continuous two-hour window.

Compare **Balance**, **Sessions affected** and **Proposed sessions**. Choose **Discard preview** to keep the original schedule or **Apply this plan** to accept the change. **Reset sample** replaces edits in the sample profile.

## Keyboard and accessibility

Start with a fresh sample in Assisted mode. Wait for each calculation to finish before the next shortcut. The following sequence uses the main window with no text field active.

| Press | What to check |
| --- | --- |
| Command-Shift-K | The sample conflict opens. Look for **Show correction**. |
| Command-Shift-R | The corrected option offers **Apply this plan**. |
| Command-Return | The plan changes and **Undo** becomes available. |
| Command-Z | A restore preview opens. Review it before proceeding. |
| Command-Return | The previous layout is applied. |
| Command-N | The task editor opens. Type a title and press Return to save a valid entry. |

Escape discards an open scenario preview. Command-K opens the custom scenario editor. In **Week**, Command-[ and Command-] move between periods. **Today** returns the timeline to its starting date.

With macOS keyboard navigation enabled, use Tab and Shift-Tab to move between controls and Space to activate a focused button. For an alternative to dragging, choose the row with the session time and full title beneath the timeline. Edit its time and choose **Apply**. The chart provides an accessibility label per bar. Use the written explanation and numeric comparison to check the change without relying on color. The keyboard exercise covers one workflow. Full VoiceOver usability remains unverified.

## Plan your coursework

1. Choose **Switch to my plan**. In **Week**, review the initial afternoon windows for the next seven calendar days. Today may be shortened or omitted. Add future dates with **Study window**. Windows do not repeat automatically.
2. Mark travel, breaks and other unavailable periods with **Protect time**. Check the daily cap and mark suitable windows for deep work.
3. In **Coursework**, create a course and add tasks. Give each task a deadline, remaining minutes and realistic minimum and maximum session lengths. Add prerequisites when work must happen in order. A preferred start is a suggestion. Use **Lock** on a session to hold its placement.
4. Check **Semester** for pressure at individual deadlines. A positive overall balance can hide a shortage earlier in the term. Fill in missing estimates before relying on the result.
5. In **Today**, review the next approved session. When **Review** appears, compare the suggested schedule with your commitments before accepting.

| Mode | How changes take effect |
| --- | --- |
| Assisted | Review and approve the proposed sessions. |
| Manual | Place sessions yourself in **Week**. **Save manual changes** keeps your placements. The solver can show additional suggestions. |
| Automatic | Feasible changes can update the schedule automatically. An active session or pending redo history pauses automatic adoption. |

In **Week**, use **Split**, **Merge next**, **Earlier** or **Unlock** as needed. Check the resulting preview against your constraints. For a new commitment, press Command-K and choose **Lose time**, **Later start** or **Extra task**.

A limited search leaves feasibility unresolved. Suggested corrections examine a single window extension in five-minute increments up to two hours, with at most 250 attempts. If none appears, try changing more than one window or reviewing a lock. Keep the actual deadline and any required continuous work time accurate.

## Record work and keep versions

Choose **Start session**, then **Pause**, **Resume** or **End & review** in **Rescue & focus**. Check actual minutes and the total work still needed. For example, if you studied for 45 minutes and still expect 90 minutes of work, enter 45 actual and 90 remaining under **Partial**. Choose **Save progress** and check **Work log**. You can also report work completed elsewhere. The timer alone cannot mark work complete.

Use **History** and **Save version** before rearranging a week. **Preview restore** checks the layout against current tasks and time. Undo preserves work records and added tasks. For a full profile copy, use [JSON backup](Recovery.md).

## Bring in dates and take out a schedule

Open **Tools** and choose **Import or export…**. Open a CSV or ICS file, or copy comma-separated or tab-separated rows and choose **Paste rows**. Try this sample in the sample profile.

```csv
Title,Course,Date
Reading notes,Literature,2026-09-18
```

Check the header, column mapping, date format, skipped rows and proposed changes. Confirm ambiguous dates before applying. Rows without an end and all-day ICS events create deadlines. Timed entries with an end reserve busy time. Add estimates to imported tasks. Weekly ICS recurrence support is limited to 500 occurrences per series. Check exceptions and later dates separately.

Use **Export schedule** for CSV, ICS or PDF. The neutral title option applies to the calendar file. These files contain schedule information. Use JSON for recovery.

## Optional macOS features

In the packaged app, open **Tools** in **My plan**. Choose **Apple Calendar…** and allow access only if you want integration. Select calendars, decide whether all-day events block the day or create deadlines, then choose **Refresh**. Check the next 16 weeks and choose **Save events** or **Discard**. Refresh manually after calendar changes. Cached intervals may be stale if access is lost.

Publishing is a separate action. Check the destination warning and the future session count. **Publish** updates a dedicated Weekharbor calendar and can remove outdated sessions there. A synced account can transmit times and titles off the Mac. **Neutral titles** hides task names while leaving times visible. Cancel if the destination is unsuitable.

Under **Menu bar & reminders**, configure the optional opening shortcut, reminders and quiet hours. Notifications need system permission. Check the selected profile and approved schedule if reminders are missing.

## Shortcuts and preferences

In **Tools**, choose System, Light or Dark. The globe in the toolbar shows the plan time zone. Choose **Custom** and search for a city or identifier to use a fixed zone. **Same as system** follows your Mac. Recheck deadlines after a change.

In **Week**, select a block on the timeline. Left and Right move it by 15 minutes. Hold Shift to change its duration. Up and Down change the day. L toggles a lock, S splits, M merges, E tries an earlier time and Return starts a session. Review proposed edits before applying them.

## Update Weekharbor

Use **Tools → Updates → Check for updates** to contact GitHub. Compare the installed version with the latest stable release. If a newer version is available, check **Release notes** for system requirements and signing details. Choose **Download** to save a ZIP in Downloads. The app checks its size and SHA-256 before revealing it in Finder. If verification fails, check again. If GitHub is unavailable or limiting requests, try later.

Follow the [backup steps](Recovery.md) before replacing the app. Quit with Command-Q, keep a copy of the previous app, unzip the archive and move Weekharbor.app to Applications. Reopen **Tools** to confirm the new version. Version 1.1.0 uses an ad hoc signature and lacks Apple notarization. macOS may block it. You can build from the published source with Xcode.
