# phone-dock

Plug the Samsung into the laptop and everything happens by itself: new photos, videos and call recordings are
copied off over adb (md5-verified), the screen is mirrored with scrcpy on the monitor you chose, and a menu window
on the laptop offers clips, audio sync, trimming and reopening scrcpy. Nothing is deleted from the phone unless you
type `yes`; nothing is ever deleted from the laptop by the code.

## Daily use

1. **Plug in.** udev starts the session. The pull runs first; when it says "safe to unplug" everything is copied and verified.
   If something failed it says "had problems" instead. See [Troubleshooting](#troubleshooting).
2. **Menu** (kitty window on the laptop screen):

   ```
   1) Make clips (edit-ready, constant frame rate)
   2) Sync audio with phone (laptop is the master; deletes from phone only after you type yes)
   3) Trim phone (delete old, already-pulled files; asks first)
   4) Reopen scrcpy
   q) Quit menu (scrcpy keeps running)
   ```
3. **Calls** you recorded on the phone arrive on the same pull, get an mp3 copy and a transcript, and a line is
   posted to Talk through dashbeam. No menu step.
4. Unplug. scrcpy ends by itself.

From a terminal: `phone` (the menu), `phone-pull` (pull + clips), `phone-pull --no-clips`, `phone-pull --redo-clips`
(rebuild clips left as `*.mp4.unverified`), `phone-pull --trim [days]` (default 60). `actions/20-audio --dry-run` prints
just the audio-sync summary. There is no other `--help`; a bad option prints the `phone-pull` usage line.

## Layout

| Path | What it is |
|---|---|
| `bin/phone-pull` | CLI: pull new files (`--no-clips`, `--redo-clips`, `--trim [days]`). |
| `bin/phone-dock` | `phone-dock status [--json]`: last pull and result, photos/calls pulled today, last failure, call job state, phone connected. Read-only, never touches the phone. |
| `bin/phone-calls` | The background job after a pull: call mp3s, transcripts, Talk lines (run as the unit `phone-calls`; can be run by hand). |
| `bin/phone-session` | Started by the systemd unit on plug-in: starts scrcpy, opens the menu window, ends when the menu quits. |
| `bin/phone` | The menu. Pulls originals first, then lists every file in `actions/`. |
| `lib/phone-lib` | Shared functions and defaults (pull, clips, trim, monitor lookup, scrcpy start/stop). Sourced, never run. |
| `lib/xplace` | X11 helper for XWayland windows: `xplace fullscreen\|move TITLE X Y`. |
| `actions/` | One executable per menu entry. |
| `systemd/phone-pull.service` | User unit; `Type=simple` so a replug can't start a second session. |
| `udev/99-phone-pull.rules` | Starts that unit when the Samsung's adb interface appears. |
| `tests/run-tests.sh` | Offline tests against a fake adb (a directory standing in for the phone) and fake ffmpeg/ffprobe (`tests/fakebin-ff`). No phone, no windows. |
| `config.example` | Copy to `~/.config/phone/config`. |

scrcpy runs as its own transient user unit, `phone-scrcpy`, so quitting the menu does not stop it. It exits
by itself when the phone is unplugged. Stop it by hand with `systemctl --user stop phone-scrcpy`.
Logs: `~/.local/state/phone-pull.log`.

## Photos and dashbeam

Originals are filed by the phone's file date: `$ROOT/photos/YYYY/MM/` and `$ROOT/videos/YYYY/MM/` (default `ROOT=/data/phone`).
The menu pulls with `--no-clips` (originals only); clips are made from the clips menu or by plain `phone-pull`.

- `$ROOT/.pulled` is the ledger of `name|size|md5|mtime` already copied and md5-verified (older lines without the mtime, or
  with only `name|size`, still work). The size is what was actually copied, not what the listing said. A file is recorded
  only after the copy in its final place has the right md5. On the next plug-in the phone is asked for an md5 only when a
  file's size is recorded but its mtime differs (a recycled name or a touched file), in batches so the adb command line
  stays short; if that md5 call fails a WARNING is logged and the name and size match stands. If the listing, the copy or the move fails, nothing is recorded,
  the temp copy stays in `$ROOT/.tmp`, and the run reports it as failed (it never says "safe to unplug").
- `$ROOT/.uploaded` is written by dashbeam: `name|md5` of each photo it uploaded from the laptop copy. The
  photo picker may strip location, so when the phone's original of the same name arrives and differs, a copy
  listed in `.uploaded` is replaced by the original (and its line removed). Any other same-name file with
  different content is kept, and the original is saved beside it as `name-<md5>.ext`.
- `phone-pull --trim [days]` (default 60) lists phone files older than that which are in `.pulled`, and deletes
  them after you type `yes`. The ledger is not trusted alone: a file is only a candidate if a local file with
  that name and size exists under `photos/` or `videos/` (any `YYYY/MM`). Candidates without one are kept and
  counted as skipped.

## Clips

A clip is an edit-ready, constant-frame-rate h264/AAC copy of a pulled video, at `$CLIPS/<date>/<name>.mp4` (default `CLIPS=/data/footage/clips`).

**Dating.** The `<date>` is when the recording *started*: taken from the Samsung filename (`YYYYMMDD_HHMMSS`, optionally
with a `-<md5>` or `_N` suffix), because file mtime is when it *ended* (a 23:58 video would land on the next day) and
changes if the phone edits the file. Names that don't parse fall back to mtime. One function, `clip_path` in
`lib/phone-lib`, decides this for both `make_clip` and the menu, so they can't disagree.

**Menu (item 1).** Dates are listed newest first; `1` is the most recent recording date. The newest 14 are shown
(`CLIPS_MENU_DAYS` in the config), with a note of how many older dates are hidden; `a` lists all. Each line shows the number
of videos, how many clips exist and how many are `*.mp4.unverified`. Pick a number (`3`), a range (`3-5`, either order),
a date (`2026-10-01`) or a date range (`2026-10-01..2026-10-05`, either order); numbers and dates also reach hidden dates.
Bad input is rejected with a message and you are asked again; `q` quits. Within a date, videos are made in recording
order. Existing clips are skipped; the summary says how many were made, already done, and failed.

**Transcripts.** Unless `TRANSCRIBE=0` is set in the config, the menu first transcribes the selected originals with
[`stenographr`](https://github.com/skillkraftz/stenographr) (must be on `PATH`; if not, you get one notice and clips
are made as usual). It makes one `stenographr clip` call per date, so the model loads once per date, writing
`$CLIPS/<date>/<name>.txt` beside the clip. Originals that already have a transcript are skipped (stenographr allows
one transcript per source file). A failed transcript never blocks the clip; the end of the run prints
`Transcripts: X made, Y already done, Z failed`, and each date line shows how many are transcribed.

## Call recordings

Turn on Samsung's call recording (Phone app, One UI 7+) for the calls you want to keep. On every pull
(plug-in, menu or `phone-pull`) the new recordings are copied the same way as photos (md5-verified, recorded in
`$ROOT/.pulled`) into `$CALLS/YYYY/MM/` (default `CALLS=/data/phone/calls`), keeping the phone's file name, which
holds the contact or number and the date-time (`Call recording Jane Doe_261208_141530.m4a`). The month comes from
that date-time, mtime only if the name has none.

The pull tries `/sdcard/Recordings/Call`,
`/sdcard/Recordings/Call recordings` and `/sdcard/Call`, whichever exist; set `CALL_DIRS=(...)` in the config to
change that.

- **Background.** The mp3s, transcripts and Talk lines run after "safe to unplug" in their own user unit, `phone-calls`
  (like scrcpy), with the pull lock already released, so the menu never waits for them. Follow it with
  `journalctl --user -u phone-calls`. It ends with one log line, `calls: N mp3 made, X failed; M transcript(s) made, Y failed`,
  and if anything failed, one warning line in Talk.
- **mp3 copy.** Each pulled call (`.m4a`, `.amr`, `.wav`, ... every accepted extension except `.mp3`) gets a mono 64 kbit/s `.mp3` beside it (the original stays; needs ffmpeg). A failure is
  logged as an `ERROR` and retried at the next plug-in.
- **Transcripts.** After "safe to unplug", every call without a `.txt` is transcribed with `stenographr` (one call
  per month folder, so the model loads once), writing `<name>.txt` beside the audio. Needs `TRANSCRIBE=1` (the
  default). A failure prints and logs an `ERROR` and never fails the pull. It is retried at the next plug-in, but only
  3 times (`CALL_FAIL_MAX`): then the call is reported once as given up and listed in `$CALLS/.failed` (`count<TAB>path`);
  delete its line to try again. An `.mp3` that phone-dock made (its name is not in `.pulled`) is never treated as a call, even
  after you delete its `.m4a`.
- **Talk.** Once a transcript exists, one line is posted through dashbeam:
  `📞 Call recorded: <contact/number> <date time> (<min> min). Audio: <link> Transcript: <link>` (duration rounded up to whole
  minutes). Each call is announced once (`$CALLS/.talked`), also with `TRANSCRIBE=0` for transcripts that already exist. A transcript
  older than `TALK_DAYS` (2) is marked as announced without a line, so the first run after an upgrade does not post hundreds. Links come from `dashbeam link`; if dashbeam does not share `$CALLS`, the line carries the plain path.
- **Never deleted.** Trim only looks at the camera folder, so call recordings stay on the phone.

## Audio sync

The laptop is the source of truth. Exactly two mappings, and nothing else on the phone is listed, pushed, pulled or deleted:

| Laptop | Phone |
|---|---|
| `$MUSIC_DIR` (default `/data/phone/music/`) | `/sdcard/SdCardBackUp/Music/`, **excluding** its `Audiobooks/` subfolder |
| `$AUDIOBOOKS_DIR` (default `/data/phone/audiobooks/`) | `/sdcard/SdCardBackUp/Music/Audiobooks/` |

Folder structure matches exactly (`music/The Strokes/x.mp3` <-> `SdCardBackUp/Music/The Strokes/x.mp3`). The music side never
touches `Music/Audiobooks/` (it is pruned from the phone listing, and a stray `music/Audiobooks/` on the laptop is ignored).
`/sdcard/Music` and `/sdcard/Audiobooks` are not used. Everything lives under `ROOT` (default `/data/phone`, set in the config).

Menu item 2 (or `actions/20-audio --dry-run` for just the summary) shows a summary first, then:

- in laptop folder, not on phone: pushed (md5-verified)
- on phone, not in laptop folder, in the manifest (`$ROOT/.sync-manifest`): you deleted it on the laptop; deleted from the phone only after you type `yes`
- on phone, not in laptop folder, not in the manifest: new on the phone, pulled (md5-verified)
- same name, different size: reported and left alone

The first run has no manifest, so everything on the phone is imported and nothing can be offered for deletion.
The manifest is rewritten after each run. If a laptop folder is missing while the manifest knows it, the run refuses; so it
does when a laptop folder is empty but the manifest has more than a handful (`SYNC_EMPTY_MAX`, 5) of files for it, as that is
more likely an unmounted or emptied folder than a deliberate delete-everything. Nothing is changed; restore the folder, or
delete `$ROOT/.sync-manifest` if you really emptied it.

## Adding an action

Create an executable file in `actions/`; the number prefix sets menu order:

```bash
#!/usr/bin/env bash
# menu: Title shown in the menu
. "$(dirname "$(readlink -f "$0")")/../lib/phone-lib"
# ...use adb -d, log, say, wait_for_phone, etc.
```

The `# menu:` line is the title. No registration needed.

## Install

```bash
git clone git@github-skillkraftz:skillkraftz/phone-dock.git ~/projects/phone-dock && cd ~/projects/phone-dock
mkdir -p ~/.config/phone ~/bin && cp config.example ~/.config/phone/config   # then edit it
for n in phone phone-pull phone-session; do ln -sf "$PWD/bin/$n" ~/bin/$n; done
systemctl --user link "$PWD/systemd/phone-pull.service"
sed "s/YOUR_USER/$USER/" udev/99-phone-pull.rules | sudo tee /etc/udev/rules.d/99-phone-pull.rules >/dev/null && sudo udevadm control --reload
```

The rule file holds `YOUR_USER` where the login goes; the `sed` above fills in `$USER`. It then runs `systemctl --user -M $USER@.host start phone-pull.service`.
The systemd unit expects the checkout at `~/projects/phone-dock` (edit `ExecStart` otherwise).
Needs: adb, scrcpy, kitty, ffmpeg, xwininfo, gdbus, python3 (X11 via XWayland).

## Troubleshooting

- **"phone not found in adb within 30s"**: cable/port, and accept the USB-debugging prompt on the phone. `adb devices` should list it as `device`.
- **Pull "had problems"**: read `~/.local/state/phone-pull.log` (every call file seen and why it was skipped is logged there). Failed files are
  not in `.pulled`, so the next pull retries them; temp copies are in `$ROOT/.tmp`.
- **No second session on replug**: the unit is `Type=simple`, so a session already open blocks a new one. Quit the menu, or
  `systemctl --user stop phone-pull`.
- **scrcpy on the wrong monitor**: set `SCRCPY_MONITOR_SERIAL` / `MENU_MONITOR` in `~/.config/phone/config` (the gdbus command is in `config.example`).
  Stop it by hand with `systemctl --user stop phone-scrcpy`.
- **No transcripts**: `stenographr` must be on `PATH` and `TRANSCRIBE` not `0`. **No call files**: check the log for "NOT a call folder" and set `CALL_DIRS`.
- **Clips ending `.mp4.unverified`**: `phone-pull --redo-clips`.
- **A clip failed** (the summary says `N failed`, the log has the ffmpeg line): the original is already safe on the laptop, only
  the edit-ready copy is missing. Run the clips menu again for that date to retry, or `--redo-clips` for `.unverified` ones.
  A failed clip makes `phone-pull` say "had problems" even though the pull itself worked.
- **Call mp3s or transcripts missing**: see `journalctl --user -u phone-calls` and the `calls:` lines in the log.

## Tests

`bash tests/run-tests.sh`: offline, a few seconds, 163 checks, never touches the phone, `/data/phone` or `/data/footage`.
