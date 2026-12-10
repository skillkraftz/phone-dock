#!/usr/bin/env bash
# Offline tests: fake adb (a directory standing in for the phone), no real phone, no windows.
HERE=$(dirname "$(readlink -f "$0")"); PROJECT=$(dirname "$HERE")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
export FAKE_PHONE=$W/phone FAKE_ADB_LOG=$W/adb.log FAKE_SCRCPY_ARGS=$W/scrcpy.args
export FAKE_DASH_LOG=$W/dash.log
export FAKE_UNIT_LOG=$W/unit.log FAKE_UNIT_OUT=$W/out
export FAKE_FF_LOG=$W/ff.log FAKE_ORDER_LOG=$W/order.log FAKE_STENO_LOG=$W/steno.log
export PATH=$HERE/fakebin:$HERE/fakebin-ff:$PATH PHONE_CONFIG=$W/config
printf 'ROOT=%s/data/phone\nCLIPS=%s/data/clips\nLOG=%s/phone.log\nSCRCPY_MONITOR_SERIAL=NOPE\nSCRCPY_FALLBACK_CONNECTOR=eDP-1\n' "$W" "$W" "$W" > "$W/config"
R=$W/data/phone; MUS=$R/music; AUD=$R/audiobooks; MAN=$R/.sync-manifest
PM=$FAKE_PHONE/SdCardBackUp/Music            # phone music root; PM/Audiobooks is the audiobooks side
mkdir -p "$PM/The Strokes" "$PM/Audiobooks/Series" "$FAKE_PHONE"/{DCIM/Camera,Download,Music,Audiobooks,SdCardBackUp/Pictures}
pass=0 fail=0
ok()  { pass=$((pass+1)); echo "  ok   $1"; }
bad() { fail=$((fail+1)); echo "  FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1   [$2]"; fi; }
run()  { local in=$1; shift; : > "$FAKE_ADB_LOG"; bash "$PROJECT/actions/20-audio" "$@" <<<"$in" >"$W/out" 2>&1; echo $? >"$W/rc"; cat "$FAKE_ADB_LOG" >> "$W/all-adb.log"; }
runm() { local in=$1; shift; : > "$FAKE_ADB_LOG"; ( . "$PROJECT/lib/phone-lib"; SYNC_NAMES=(music); sync_audio "$@" ) <<<"$in" >"$W/out" 2>&1; echo $? >"$W/rc"; cat "$FAKE_ADB_LOG" >> "$W/all-adb.log"; }
mk() { mkdir -p "$(dirname "$1")"; head -c "${2:-1000}" /dev/urandom > "$1"; }
# everything on the phone that the sync must never change
outside_sum() { (cd "$FAKE_PHONE" && find DCIM Download Music Audiobooks SdCardBackUp/Pictures -type f -exec md5sum {} + | sort | md5sum); }

mk "$PM/The Strokes/x.mp3" 3000
mk "$PM/it's here.mp3" 1500
mk "$PM/Audiobooks/book.m4b" 6000
mk "$PM/Audiobooks/Series/b2.m4b" 5000
mk "$FAKE_PHONE/DCIM/Camera/pic.jpg" 500
mk "$FAKE_PHONE/Download/z.bin" 700
mk "$FAKE_PHONE/Music/old-decoy.mp3" 800            # /sdcard/Music: must never be touched
mk "$FAKE_PHONE/Audiobooks/old-decoy.m4b" 900       # /sdcard/Audiobooks: must never be touched
mk "$FAKE_PHONE/SdCardBackUp/Pictures/p.jpg" 400    # sibling of SdCardBackUp/Music: must never be touched
OTHER=$(outside_sum)

echo "T1 first run imports the phone into the two laptop folders, structure preserved"
run ""
check "exit 0" '[[ $(cat $W/rc) == 0 ]]'
check "music imported with structure" 'cmp -s "$MUS/The Strokes/x.mp3" "$PM/The Strokes/x.mp3" && cmp -s "$MUS/it'"'"'s here.mp3" "$PM/it'"'"'s here.mp3"'
check "audiobooks imported with structure" 'cmp -s "$AUD/book.m4b" "$PM/Audiobooks/book.m4b" && cmp -s "$AUD/Series/b2.m4b" "$PM/Audiobooks/Series/b2.m4b"'
check "audiobooks NOT in the music folder" '[[ ! -e $MUS/Audiobooks && ! -e $MUS/book.m4b ]]'
check "no /data/phone/sync folder" '[[ ! -e $R/sync ]]'
check "manifest has all 4 with prefixes" '[[ $(grep -c . "$MAN") == 4 ]] && grep -q "^music/The Strokes/x.mp3" "$MAN" && grep -q "^audiobooks/Series/b2.m4b" "$MAN"'
check "nothing offered for deletion" '! grep -q "Type yes" "$W/out"'
check "4 to pull" 'grep -q "to pull (phone -> laptop): 4" "$W/out"'
check "phone files all still there" '[[ -e "$PM/it'"'"'s here.mp3" && -e $PM/Audiobooks/book.m4b ]]'

echo "T2 second run is a no-op"
run ""
check "0 pushed/pulled/deleted" 'grep -q "Audio: 0 pushed, 0 pulled, 0 deleted" "$W/out"'
check "no push/pull/rm issued" '! grep -qE "^(push|pull)|rm " "$FAKE_ADB_LOG"'

echo "T3 new laptop files are pushed to the matching phone folder"
mk "$MUS/The Strokes/new song.mp3" 4000; mk "$MUS/Fresh Artist/Album/t1.mp3" 2100; mk "$AUD/Series/b3.m4b" 5200
run ""
check "pushed 3" 'grep -q "Audio: 3 pushed" "$W/out"'
check "music landed in SdCardBackUp/Music/<same path>" 'cmp -s "$MUS/The Strokes/new song.mp3" "$PM/The Strokes/new song.mp3" && cmp -s "$MUS/Fresh Artist/Album/t1.mp3" "$PM/Fresh Artist/Album/t1.mp3"'
check "audiobook landed in Music/Audiobooks/<same path>" 'cmp -s "$AUD/Series/b3.m4b" "$PM/Audiobooks/Series/b3.m4b"'
check "in manifest" 'grep -qF "music/Fresh Artist/Album/t1.mp3" "$MAN" && grep -qF "audiobooks/Series/b3.m4b" "$MAN"'

echo "T4 new files on the phone are pulled to the right side, never deleted"
mk "$PM/fromphone.mp3" 2500; mk "$PM/Audiobooks/fromphone.m4b" 2600
run ""
check "pulled 2" 'grep -q "Audio: 0 pushed, 2 pulled, 0 deleted" "$W/out"'
check "each on its own side" 'cmp -s "$MUS/fromphone.mp3" "$PM/fromphone.mp3" && cmp -s "$AUD/fromphone.m4b" "$PM/Audiobooks/fromphone.m4b" && [[ ! -e $MUS/fromphone.m4b && ! -e $MUS/Audiobooks ]]'

echo "T5 --dry-run shows the summary and changes nothing"
rm "$MUS/The Strokes/x.mp3" "$AUD/book.m4b"; mk "$MUS/dry.mp3" 100; cp "$MAN" "$W/man.before"
run "yes" --dry-run
check "lists both deletes" 'grep -q "to delete from phone (deleted on laptop): 2" "$W/out" && grep -q "music/The Strokes/x.mp3" "$W/out" && grep -q "audiobooks/book.m4b" "$W/out"'
check "lists the push" 'grep -q "to push (laptop -> phone): 1" "$W/out"'
check "phone and manifest untouched" '[[ -e $PM/The\ Strokes/x.mp3 && -e $PM/Audiobooks/book.m4b && ! -e $PM/dry.mp3 ]] && cmp -s "$MAN" "$W/man.before"'

echo "T6 laptop deletion: answer no, then yes"
run "no"
check "still on phone and in manifest after no" '[[ -e "$PM/The Strokes/x.mp3" && -e $PM/Audiobooks/book.m4b ]] && grep -qF "music/The Strokes/x.mp3" "$MAN" && grep -qF "audiobooks/book.m4b" "$MAN"'
check "push still happened" 'cmp -s "$MUS/dry.mp3" "$PM/dry.mp3"'
run "yes"
check "both deleted from phone" '[[ ! -e "$PM/The Strokes/x.mp3" && ! -e $PM/Audiobooks/book.m4b ]]'
check "siblings kept" '[[ -e "$PM/it'"'"'s here.mp3" && -e $PM/Audiobooks/Series/b2.m4b && -e $PM/Audiobooks/fromphone.m4b ]]'
check "gone from manifest" '! grep -qE "x.mp3|audiobooks/book.m4b" "$MAN"'
check "laptop untouched by delete" '[[ -e $AUD/Series/b2.m4b && -e "$MUS/it'"'"'s here.mp3" ]]'
run ""
check "next run is quiet" 'grep -q "Audio: 0 pushed, 0 pulled, 0 deleted" "$W/out"'

echo "T7 same name, different size: left alone"
mk "$PM/Audiobooks/Series/b2.m4b" 5555; cp "$AUD/Series/b2.m4b" "$W/b2.laptop"
run ""
check "reported, untouched" 'grep -q "size differs" "$W/out" && cmp -s "$AUD/Series/b2.m4b" "$W/b2.laptop" && [[ $(stat -c %s "$PM/Audiobooks/Series/b2.m4b") == 5555 ]]'

echo "T8 laptop folder missing but manifest knows it: refuses"
mv "$MUS" "$W/music.away"
run "yes"
check "nonzero exit, nothing deleted" '[[ $(cat $W/rc) != 0 ]] && [[ -e "$PM/it'"'"'s here.mp3" ]] && ! grep -q "rm " "$FAKE_ADB_LOG"'
mv "$W/music.away" "$MUS"

echo "T9 the music side never touches SdCardBackUp/Music/Audiobooks/"
mk "$MUS/Audiobooks/stray.mp3" 321            # stray folder on the laptop's music side
runm ""
check "stray not pushed into phone Music/Audiobooks" '[[ ! -e $PM/Audiobooks/stray.mp3 && ! -e $PM/stray.mp3 ]]'
check "music-only run: phone listing prunes Audiobooks" 'grep -q -- "-prune" "$FAKE_ADB_LOG"'
check "music-only run: no adb command mentions Music/Audiobooks outside the prune" '! grep -v -- "-prune" "$FAKE_ADB_LOG" | grep -q "Music/Audiobooks"'
check "music-only run: audiobook files not in summary" '! grep -q "audiobooks/" "$W/out"'
rm -rf "$MUS/Audiobooks"
# music-side delete never removes an audiobook, even if the laptop music folder is emptied of that name
mv "$MUS/fromphone.mp3" "$W/fp.mp3"
runm "yes"
check "music delete removed only the music file" '[[ ! -e $PM/fromphone.mp3 && -e $PM/Audiobooks/fromphone.m4b && -e $PM/Audiobooks/Series/b2.m4b ]]'
check "no rm touched Music/Audiobooks" '! grep "rm " "$FAKE_ADB_LOG" | grep -q "Music/Audiobooks"'
mv "$W/fp.mp3" "$MUS/fromphone.mp3"; run ""

echo "T10 scope: nothing outside SdCardBackUp/Music/ is touched"
check "DCIM, Download, /sdcard/Music, /sdcard/Audiobooks, SdCardBackUp/Pictures unchanged" '[[ $(outside_sum) == "$OTHER" ]]'
check "every adb shell/push/pull path is under /sdcard/SdCardBackUp/Music" \
  '! grep -E "^(shell|push|pull)" "$W/all-adb.log" | grep -o "/sdcard[^ \"'"'"']*" | grep -vE "^/sdcard/SdCardBackUp/Music(/|$)"'
check "no /sdcard/Music or /sdcard/Audiobooks anywhere in the log" '! grep -qE "/sdcard/(Music|Audiobooks)" "$W/all-adb.log"'
check "adb log is substantial (scope check not vacuous)" '[[ $(grep -cE "^(shell|push|pull)" "$W/all-adb.log") -gt 30 ]]'
check "nothing created under /data/phone/sync or /data/audio" '[[ ! -e $R/sync ]] && ! grep -rq "/data/audio" "$PROJECT/lib" "$PROJECT/actions" "$PROJECT/bin"'

echo "T11 scrcpy gets --stay-awake and never turns the screen off"
(. "$PROJECT/lib/phone-lib"; start_scrcpy) >/dev/null 2>&1
check "--stay-awake passed" 'grep -q -- "--stay-awake" "$FAKE_SCRCPY_ARGS"'
check "no screen-off flags" '! grep -qE -- "--turn-screen-off|--power-off-on-close" "$FAKE_SCRCPY_ARGS"'
check "still fullscreen" 'grep -q -- "--fullscreen" "$FAKE_SCRCPY_ARGS"'

# ---- pull and clips -------------------------------------------------------------------------------
CL=$W/data/clips; CAMF=$FAKE_PHONE/DCIM/Camera; LOCK=$W/phone-pull.lock
# settime "LOCAL DATE TIME" FILE: via epoch, because some touch builds read -d times as UTC while date uses the local zone
settime() { touch -d "@$(date -d "$1" +%s)" "$2"; }
# mkv NAME "DATE TIME": a fake video in the pulled-originals tree with that mtime
mkv() { mkdir -p "$R/videos/2026/03"; echo "$1" > "$R/videos/2026/03/$1"; settime "$2" "$R/videos/2026/03/$1"; }
# clipsrun INPUT: the clips menu with INPUT on stdin
clipsrun() { : > "$FF"; bash "$PROJECT/actions/10-clips" <<<"$1" >"$W/out" 2>&1; echo $? >"$W/rc"; }
ffn() { grep -c . "$FAKE_FF_LOG"; }
ffl() { sed 's#.*/##' "$FAKE_FF_LOG" | paste -sd' '; }     # encoded inputs, in order

echo "T12 pull: clips are filed by recording start; lock is released; second pull is quiet"
rm -rf "$CAMF"/* "$R/videos" "$R/photos" "$CL" "$R/.pulled"; : > "$FAKE_FF_LOG"
mk "$CAMF/20260301_235800.mp4" 900; settime "2026-03-02 00:01:30" "$CAMF/20260301_235800.mp4"   # ends after midnight
mk "$CAMF/VID_funny.mp4" 800;       settime "2026-03-05 10:00:00" "$CAMF/VID_funny.mp4"          # not a Samsung name
mk "$CAMF/20260306_101010.jpg" 300; settime "2026-03-06 10:10:10" "$CAMF/20260306_101010.jpg"
( . "$PROJECT/lib/phone-lib"; pull_new; echo "rc=$?"; flock -n "$LOCK" true && echo LOCK-FREE ) >"$W/out" 2>&1
check "pull ok" 'grep -q "rc=0" "$W/out"'
check "midnight-crossing video filed under its start date" '[[ -e $CL/2026-03-01/20260301_235800.mp4 && ! -e $CL/2026-03-02 ]]'
check "non-Samsung name filed by mtime" '[[ -e $CL/2026-03-05/VID_funny.mp4 ]]'
check "only the two videos were encoded" '[[ $(ffn) == 2 ]]'
check "pull lock is free after pull_new returns" 'grep -q LOCK-FREE "$W/out"'
check "banner counts the new files" 'grep -q "PULLING 3 NEW FILES" "$W/out"'
( . "$PROJECT/lib/phone-lib"; pull_new ) >"$W/out" 2>&1
check "second pull says nothing is new" 'grep -qi "nothing new" "$W/out" && ! grep -q "PULLING" "$W/out"'
check "second pull encoded nothing" '[[ $(ffn) == 2 ]]'
rm -f "$CAMF"/*
mk "$CAMF/20260307_080000.mp4" 100
( exec 8>"$LOCK"; flock -n 8; . "$PROJECT/lib/phone-lib"; pull_new ) >"$W/out" 2>&1
check "pull refuses while another pull holds the lock" 'grep -q "another pull is running" "$W/out" && [[ $(ffn) == 2 ]]'
rm -f "$CAMF"/*

echo "T13 phone paths are quoted with shq"
mk "$CAMF/it's mine.jpg" 200
( . "$PROJECT/lib/phone-lib"; pull_new --no-clips ) >"$W/out" 2>&1
check "file with an apostrophe pulled and verified" '[[ -e "$R/photos/$(date +%Y/%m)/it'"'"'s mine.jpg" ]] || find "$R/photos" -name "it'"'"'s mine.jpg" | grep -q .'
rm -f "$CAMF"/*

echo "T14 clips menu"
rm -rf "$R/videos" "$CL"; FF=$FAKE_FF_LOG
mkv 20260301_120000.mp4 "2026-03-01 12:05:00"
mkv 20260302_235800.mp4 "2026-03-03 00:01:00"      # recorded on the 2nd, ends on the 3rd
mkv 20260303_090000.mp4 "2026-03-03 09:05:00"
mkv 20260303_070000.mp4 "2026-03-03 11:00:00"      # edited by the phone later: mtime must not matter
mkv clip.mp4            "2026-03-03 08:30:00"      # no Samsung name: mtime is the start
clipsrun "q"
check "newest date is 1" 'grep -qE "^ +1\) 2026-03-03  3 video" "$W/out" && grep -qE "^ +3\) 2026-03-01  1 video" "$W/out"'
check "2nd of March has the video recorded on it" 'grep -qE "^ +2\) 2026-03-02  1 video" "$W/out"'
clipsrun $'0\n99\nxyz\n-1\n4\nq'
check "0 / 99 / garbage / -1 / 4 rejected, nothing encoded" '[[ $(cat $W/rc) == 0 && ! -s $FAKE_FF_LOG && $(grep -c -E "^(No such number|Not understood)" "$W/out") == 5 ]]'
check "0 does not fall through to the last date" '[[ ! -d $CL/2026-03-01 ]]'
clipsrun "01"
check "01 (leading zero) = newest date, no octal error" '! grep -q "base" "$W/out" && [[ $(ffn) == 3 ]]'
check "recording order within the day" '[[ $(ffl) == "20260303_070000.mp4 clip.mp4 20260303_090000.mp4" ]]'
check "summary: 3 made" 'grep -q "3 made, 0 already done, 0 failed" "$W/out"'
check "clips filed by start date" '[[ -e $CL/2026-03-03/clip.mp4 && -e $CL/2026-03-03/20260303_070000.mp4 ]]'
clipsrun "1"
check "rerun: already done, nothing encoded" 'grep -q "0 made, 3 already done, 0 failed" "$W/out" && [[ $(ffn) == 0 ]]'
rm -rf "$CL"
clipsrun "3-2"
check "reversed number range works" '[[ $(ffl) == "20260302_235800.mp4 20260301_120000.mp4" ]]'
rm -rf "$CL"
clipsrun "2026-03-02..2026-03-01"
check "reversed date range works" '[[ $(ffn) == 2 ]] && grep -q "2 made" "$W/out"'
rm -rf "$CL"
clipsrun "2026-03-01"
check "single date" '[[ $(ffl) == "20260301_120000.mp4" ]]'
clipsrun $'2026-05-05\n2026-05-06..2026-05-07\nq'
check "date with no recordings rejected" '! grep -q "made" "$W/out" && [[ $(ffn) == 0 ]]'
rm -rf "$CL"; mkdir -p "$CL/2026-03-03"; : > "$CL/2026-03-03/20260303_090000.mp4.unverified"
clipsrun "q"
check "unverified count shown" 'grep -qE "^ +1\) 2026-03-03 .*1 unverified" "$W/out" && ! grep -E "2\) |3\) " "$W/out" | grep -q unverified'
rm -rf "$CL"
FAKE_FF_FAIL=clip.mp4 clipsrun "1"
check "failed counted separately from made" 'grep -q "2 made, 0 already done, 1 failed" "$W/out"'
rm -rf "$CL"
FAKE_FF_EAT_STDIN=1 clipsrun "1"
check "tools that read stdin cannot eat the file list" '[[ $(ffn) == 3 ]]'
rm -rf "$CL"

echo "T15 clips menu: only the newest CLIPS_MENU_DAYS dates are listed"
rm -rf "$R/videos" "$CL"; cp "$W/config" "$W/config.save"; echo "CLIPS_MENU_DAYS=2" >> "$W/config"
for d in 01 02 03 04 05; do mkv "202603${d}_100000.mp4" "2026-03-$d 10:05:00"; done
clipsrun "q"
check "2 dates listed, 3 hidden, hint printed" 'grep -qE "^ +2\) 2026-03-04" "$W/out" && ! grep -qE "^ +3\)" "$W/out" && grep -q "3 older date" "$W/out"'
clipsrun $'a\nq'
check "a lists all" 'grep -qE "^ +5\) 2026-03-01" "$W/out"'
clipsrun "5"
check "hidden date reachable by number" '[[ $(ffl) == "20260301_100000.mp4" ]]'
rm -rf "$CL"; clipsrun "2026-03-02"
check "hidden date reachable by date" '[[ $(ffl) == "20260302_100000.mp4" ]]'
mv "$W/config.save" "$W/config"

echo "T16 bin/phone menu"
rm -f "$FAKE_SCRCPY_ARGS"
bash "$PROJECT/bin/phone" <<<$'0\n99\nabc\nq' >"$W/out" 2>&1
check "0 / 99 / abc do not run any action" '[[ ! -e $FAKE_SCRCPY_ARGS ]] && [[ $(grep -c "No such entry" "$W/out") == 3 ]]'
bash "$PROJECT/bin/phone" <<<$'04\n\nq' >"$W/out" 2>&1
check "04 runs the 4th action (scrcpy)" '[[ -e $FAKE_SCRCPY_ARGS ]]'

echo "T17 clips menu transcribes the originals first"
rm -rf "$R/videos" "$CL"; : > "$FAKE_ORDER_LOG"; : > "$FAKE_STENO_LOG"
mkv 20260302_235800.mp4 "2026-03-03 00:01:00"; mkv 20260303_090000.mp4 "2026-03-03 09:05:00"
mkv 20260303_070000.mp4 "2026-03-03 11:00:00"; mkv clip.mp4 "2026-03-03 08:30:00"
steno_calls() { grep -c . "$FAKE_STENO_LOG"; }
reset17() { rm -rf "$CL"; : > "$FAKE_ORDER_LOG"; : > "$FAKE_STENO_LOG"; }
clipsrun "1"
check "stenographr called once for the date, before any encoding" '[[ $(steno_calls) == 1 && $(grep -c steno "$FAKE_ORDER_LOG") == 1 && $(sed -n 1p "$FAKE_ORDER_LOG") == steno && $(grep -c ffmpeg "$FAKE_ORDER_LOG") == 3 ]]'
check "all 3 originals and --out CLIPS/<date> in that call" 'grep -q -- "--out $CL/2026-03-03\$" "$FAKE_STENO_LOG" && [[ $(grep -o "videos/2026/03/[^ ]*mp4" "$FAKE_STENO_LOG" | wc -l) == 3 ]]'
check "transcripts beside the clips" '[[ -e $CL/2026-03-03/clip.mp4.txt && -e $CL/2026-03-03/clip.mp4 ]]'
check "summary line counts" 'grep -q "^Transcripts: 3 made, 0 already done, 0 failed" "$W/out" && grep -q "3 made, 0 already done, 0 failed (in" "$W/out"'
clipsrun "q"
check "date list shows transcribed count" 'grep -qE "^ +1\) 2026-03-03  3 video\(s\), 3 clip\(s\) done, 3 transcribed" "$W/out" && grep -qE "^ +2\) 2026-03-02  1 video\(s\), 0 clip\(s\) done, 0 transcribed" "$W/out"'
: > "$FAKE_STENO_LOG"; clipsrun "1"
check "rerun: nothing passed to stenographr, all already done" '[[ $(steno_calls) == 0 ]] && grep -q "^Transcripts: 0 made, 3 already done, 0 failed" "$W/out" && ! grep -qi "refus\|already transcribed" "$W/out"'
reset17; mkdir -p "$CL/2026-03-03"; echo mine > "$CL/2026-03-03/clip.mp4.txt"
clipsrun "1"
check "an existing transcript is skipped, only the other 2 are passed" '[[ $(steno_calls) == 1 ]] && ! grep -q "clip.mp4" "$FAKE_STENO_LOG" && [[ $(grep -o "videos/2026/03/[^ ]*mp4" "$FAKE_STENO_LOG" | wc -l) == 2 ]] && [[ $(cat "$CL/2026-03-03/clip.mp4.txt") == mine ]] && grep -q "^Transcripts: 2 made, 1 already done, 0 failed" "$W/out"'
reset17
FAKE_STENO_FAIL=clip.mp4 clipsrun "1"
check "transcription failure: clip still made, counted as failed" '[[ -e $CL/2026-03-03/clip.mp4 && ! -e $CL/2026-03-03/clip.mp4.txt && $(ffn) == 3 ]] && grep -q "^Transcripts: 2 made, 0 already done, 1 failed" "$W/out" && grep -q "3 made, 0 already done, 0 failed (in" "$W/out"'
reset17
clipsrun "1"; check "control: TRANSCRIBE=1 calls stenographr" '[[ $(steno_calls) == 1 ]]'
reset17; cp "$W/config" "$W/config.save"; echo "TRANSCRIBE=0" >> "$W/config"
clipsrun "1"
check "TRANSCRIBE=0: stenographr never called, silent, clips still made" '[[ $(steno_calls) == 0 && ! -e $CL/2026-03-03/clip.mp4.txt && -e $CL/2026-03-03/clip.mp4 ]] && ! grep -qi "stenographr\|^Transcripts" "$W/out"'
mv "$W/config.save" "$W/config"
reset17
# PATH holding everything except stenographr (the real one may live in ~/.local/bin)
NS=$W/nosteno; mkdir -p "$NS"
for d in ${PATH//:/ }; do for f in "$d"/*; do [[ -x $f && -f $f && ${f##*/} != stenographr ]] && ln -sn "$f" "$NS/${f##*/}" 2>/dev/null; done; done
PATH=$NS clipsrun "1"
check "stenographr missing: one notice, no call, clips still made" '[[ $(grep -c "stenographr is not on PATH" "$W/out") == 1 && $(steno_calls) == 0 && $(ffn) == 3 ]] && ! grep -q "^Transcripts" "$W/out"'
reset17; rm -rf "$R/videos"

echo "T18 a photo dashbeam already uploaded is replaced by the phone's original, never kept twice"
PH=$R/photos/2026/04; U=$R/.uploaded
dbreset() { rm -rf "$CAMF"/* "$R/photos" "$R/.pulled" "$U"; mkdir -p "$PH"; }
dbpull() { : > "$W/out"; ( . "$PROJECT/lib/phone-lib"; pull_new --no-clips ) >>"$W/out" 2>&1; }   # >>: the call job appends to the same file
md5of() { md5sum < "$1" | cut -d' ' -f1; }
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
cp "$CAMF/20260410_100000.jpg" "$PH/"; echo "20260410_100000.jpg|$(md5of "$PH/20260410_100000.jpg")" > "$U"
dbpull
check "identical upload: one file, no -md5 copy" '[[ $(ls "$PH" | wc -l) == 1 ]] && grep -q "pulled" "$W/out" && ! grep -q replaced "$W/out"'
check "identical upload keeps its .uploaded line" '[[ $(wc -l < "$U") == 1 ]]'
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
mk "$PH/20260410_100000.jpg" 380; echo "20260410_100000.jpg|$(md5of "$PH/20260410_100000.jpg")" > "$U"; echo "other.jpg|abc" >> "$U"
dbpull
check "stripped upload: replaced by the original" '[[ $(md5of "$PH/20260410_100000.jpg") == $(md5of "$CAMF/20260410_100000.jpg") ]]'
check "stripped upload: no -md5 copy, no leftovers" '[[ $(ls -A "$PH" | wc -l) == 1 ]]'
check "stripped upload: logged and counted" 'grep -q "replaced dashbeam upload with the original" "$W/phone.log" && grep -q "1 dashbeam uploads replaced" "$W/phone.log"'
check "stripped upload: its .uploaded line is removed, others kept" '[[ $(cat "$U") == "other.jpg|abc" ]]'
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
mk "$PH/20260410_100000.jpg" 380; echo "20260410_100000.jpg|deadbeef" > "$U"
orig=$(md5of "$PH/20260410_100000.jpg"); dbpull
check "unrelated same-name file: kept untouched, original saved beside it" '[[ $(md5of "$PH/20260410_100000.jpg") == $orig && $(ls "$PH" | wc -l) == 2 ]]'
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
mk "$PH/20260410_100000.jpg" 380; orig=$(md5of "$PH/20260410_100000.jpg"); dbpull
check "no .uploaded at all: both kept as before" '[[ $(md5of "$PH/20260410_100000.jpg") == $orig && $(ls "$PH" | wc -l) == 2 && ! -e $U ]]'
dbreset

echo "T19 a failed listing is an error, not 'Nothing new'"
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
( . "$PROJECT/lib/phone-lib"; FAKE_ADB_SHELL_FAIL=1 pull_new --no-clips; echo "rc=$?" ) >"$W/out" 2>&1
check "listing failure: non-zero exit" 'grep -q "rc=1" "$W/out"'
check "listing failure: says so, no 'Nothing new' / 'safe to unplug'" 'grep -q "Couldn.t read the phone, nothing pulled" "$W/out" && ! grep -qE "Nothing new|safe to unplug" "$W/out"'
check "listing failure: ERROR logged, nothing pulled or recorded" 'grep -q "ERROR: could not list" "$W/phone.log" && [[ ! -s $R/.pulled && -z $(find "$R/photos" -type f) ]]'

echo "T20 a failed move is not recorded as pulled and keeps the temp copy"
dbreset; mkdir -p "$R/.tmp"; chmod 555 "$PH"
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
( . "$PROJECT/lib/phone-lib"; pull_new --no-clips; echo "rc=$?" ) >"$W/out" 2>&1
chmod 755 "$PH"
check "unwritable destination: not in .pulled" '[[ ! -s $R/.pulled ]]'
check "unwritable destination: temp copy kept, counted failed, shown" '[[ -e $R/.tmp/20260410_100000.jpg ]] && grep -q "rc=1" "$W/out" && grep -q "1 FAILED" "$W/out" && grep -q "MOVE FAILED" "$W/phone.log"'
dbpull
check "retry once writable: pulled and recorded" '[[ -e $PH/20260410_100000.jpg ]] && grep -qE "^20260410_100000.jpg\|400\|[0-9a-f]{32}\|[0-9]+$" "$R/.pulled"'
dbreset

echo "T21 trim deletes only what has a local copy of that name and size"
dbreset; PHV=$R/videos/2026/04; mkdir -p "$PHV"
for n in a.jpg b.jpg c.jpg d.mp4; do mk "$CAMF/$n" 300; settime "2020-01-01 10:00:00" "$CAMF/$n"; echo "$n|300" >> "$R/.pulled"; done
mk "$CAMF/new.jpg" 300; echo "new.jpg|300" >> "$R/.pulled"
cp "$CAMF/a.jpg" "$PH/a.jpg"; cp "$CAMF/d.mp4" "$PHV/d.mp4"; head -c 100 "$CAMF/b.jpg" > "$PH/b.jpg"   # c.jpg: no local copy; b.jpg: wrong size
trimrun() { ( . "$PROJECT/lib/phone-lib"; trim 60 ) <<<"$1" >"$W/out" 2>&1; }
trimrun no
check "answer no: nothing deleted" '[[ -e $CAMF/a.jpg && -e $CAMF/d.mp4 ]]'
check "skipped count shown" 'grep -q "2 old files skipped" "$W/out" && grep -q "2 files older than 60 days" "$W/out"'
trimrun yes
check "photo and video with a local copy deleted from phone" '[[ ! -e $CAMF/a.jpg && ! -e $CAMF/d.mp4 ]]'
check "no local copy / wrong size / recent: kept on phone" '[[ -e $CAMF/b.jpg && -e $CAMF/c.jpg && -e $CAMF/new.jpg ]]'
FAKE_ADB_SHELL_FAIL=1 trimrun yes
check "trim with failed listing: error, nothing deleted" 'grep -q "Couldn.t read the phone" "$W/out" && [[ -e $CAMF/b.jpg ]]'
dbreset

echo "T25 a recycled name with the same size is pulled again; old two-field lines still count"
dbreset
mk "$CAMF/x.jpg" 400; dbpull
m1=$(md5of "$CAMF/x.jpg"); ym=$(date +%Y/%m)
check "new entry is name|size|md5|mtime" 'grep -qE "^x.jpg\|400\|$m1\|[0-9]+$" "$R/.pulled"'
mk "$CAMF/x.jpg" 400; touch -d "@$(( $(date +%s) + 100 ))" "$CAMF/x.jpg"; m2=$(md5of "$CAMF/x.jpg"); dbpull
check "same name+size, other content: pulled beside the first" '[[ $(md5of "$R/photos/$ym/x.jpg") == $m1 && $(md5of "$R/photos/$ym/x-${m2:0:8}.jpg") == $m2 ]]'
dbpull
check "third pull: nothing new" 'grep -qi "nothing new" "$W/out" && [[ $(find "$R/photos" -type f | wc -l) == 2 ]]'
mk "$CAMF/old.jpg" 300; echo "old.jpg|300" >> "$R/.pulled"; dbpull
check "old two-field line: not pulled again" 'grep -qi "nothing new" "$W/out" && [[ ! -e $R/photos/$ym/old.jpg ]]'
dbreset

echo "T26 a clip older than its source video is rebuilt"
rm -rf "$R/videos" "$CL"; FF=$FAKE_FF_LOG
mkv 20260301_120000.mp4 "2026-03-01 12:05:00"
clipsrun "1"; clipsrun "1"
check "unchanged source: clip kept" 'grep -q "0 made, 1 already done" "$W/out" && [[ $(ffn) == 0 ]]'
settime "2030-01-01 00:00:00" "$R/videos/2026/03/20260301_120000.mp4"
clipsrun "1"
check "source newer than clip: rebuilt" 'grep -q "1 made, 0 already done" "$W/out" && [[ $(ffn) == 1 ]]'
rm -rf "$R/videos" "$CL"

echo "T27 the .uploaded rewrite takes .uploaded.lock and goes through a temp file"
dbreset
mk "$CAMF/20260410_100000.jpg" 400; settime "2026-04-10 10:00:00" "$CAMF/20260410_100000.jpg"
mk "$PH/20260410_100000.jpg" 380; echo "20260410_100000.jpg|$(md5of "$PH/20260410_100000.jpg")" > "$U"; echo "other.jpg|abc" >> "$U"
( exec 8>"$R/.uploaded.lock"; flock 8; sleep 2 ) & sleep 0.3
t0=$(date +%s.%N); dbpull; t1=$(date +%s.%N); wait
check "rewrite waited for the lock holder" '(( $(echo "$t1 - $t0 > 1.0" | bc -l) ))'
check "rewrite done, others kept, no temp left" '[[ $(cat "$U") == "other.jpg|abc" && ! -e $U.new ]] && [[ $(ls -A "$R" | grep -c "^.uploaded\.") == 1 ]]'
dbreset

echo "T28 camera-style names are filed under the month in the name, others by mtime"
rm -rf "$R/photos" "$R/videos" "$R/.pulled"
for n in IMG_20250115_101010.jpg PXL_20250216_101010123.jpg 20250317_101010.jpg IMG_20251399_1.jpg plain.jpg; do
  mk "$CAMF/$n" 200; settime "2026-04-10 10:00:00" "$CAMF/$n"; done
dbpull
check "IMG_ / PXL_ / bare stamp: month from the name" '[[ -e $R/photos/2025/01/IMG_20250115_101010.jpg && -e $R/photos/2025/02/PXL_20250216_101010123.jpg && -e $R/photos/2025/03/20250317_101010.jpg ]]'
check "bad date or no date: mtime month" '[[ -e $R/photos/2026/04/IMG_20251399_1.jpg && -e $R/photos/2026/04/plain.jpg ]]'
dbreset

echo "T29 call recordings: pulled, transcribed, announced in Talk; second plug-in quiet; failure retried; trim leaves them"
CR=$FAKE_PHONE/Recordings/Call; CALLD=$R/calls
rm -rf "$CAMF"/* "$R/.pulled" "$R/photos" "$R/videos" "$CALLD" "$CL"; mkdir -p "$CR"
: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"; : > "$FAKE_ADB_LOG"; : > "$FAKE_FF_LOG"
mk "$CR/Call recording Jane Doe_261208_141530.m4a" 4000; mk "$CR/Call recording +15551234567_261130_093000.m4a" 3000
settime "2020-01-01 10:00:00" "$CR/Call recording Jane Doe_261208_141530.m4a"      # ancient: trim would take it if it looked here
settime "2020-01-01 10:00:00" "$CR/Call recording +15551234567_261130_093000.m4a"
pullrun() { : > "$W/out"; bash "$PROJECT/bin/phone-pull" --no-clips >>"$W/out" 2>&1; echo $? >"$W/rc"; }
pullrun
J=$CALLD/2026/12/"Call recording Jane Doe_261208_141530.m4a"; N=$CALLD/2026/11/"Call recording +15551234567_261130_093000.m4a"
check "pulled into YYYY/MM from the name's date, phone name kept, bytes equal" 'cmp -s "$J" "$CR/Call recording Jane Doe_261208_141530.m4a" && cmp -s "$N" "$CR/Call recording +15551234567_261130_093000.m4a"'
check "recorded in .pulled with md5" 'grep -qE "^Call recording Jane Doe_261208_141530.m4a\|4000\|[0-9a-f]{32}\|[0-9]+$" "$R/.pulled"'
check "transcripts beside the audio" '[[ -e ${J}.txt && -e ${N}.txt ]]'
check "stenographr: one call per month folder" '[[ $(grep -c . "$FAKE_STENO_LOG") == 2 ]] && grep -q -- "--out $CALLD/2026/12\$" "$FAKE_STENO_LOG"'
check "one Talk line per call with who, date time, minutes, link" '[[ $(grep -c . "$FAKE_DASH_LOG") == 2 ]] && grep -qF "📞 Call recorded: Jane Doe 2026-12-08 14:15 (3 min). Audio: [audio](https://fake.example/file/$CALLD/2026/12/Call recording Jane Doe_261208_141530.mp3). Transcript: [transcript](https://fake.example/file/$CALLD/2026/12/Call recording Jane Doe_261208_141530.m4a.txt)" "$FAKE_DASH_LOG" && grep -qF "Call recorded: +15551234567 2026-11-30 09:30 (3 min)" "$FAKE_DASH_LOG"'
check "pull succeeded" '[[ $(cat $W/rc) == 0 ]] && grep -q "2 calls" "$W/out"'
check "phone copies still there" '[[ -e "$CR/Call recording Jane Doe_261208_141530.m4a" ]]'
check "mp3 made beside each m4a, m4a kept, one ffmpeg per call" '[[ -e ${J%.m4a}.mp3 && -e ${N%.m4a}.mp3 && -e $J && -e $N && $(ffn) == 2 ]] && ! compgen -G "$CALLD/*/*/*.part" >/dev/null'
check "the mp3 copies are not transcribed as calls of their own" '! grep -q "\.mp3" "$FAKE_STENO_LOG" && [[ $(grep -c . "$FAKE_DASH_LOG") == 2 ]]'

: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"; : > "$FAKE_ADB_LOG"; : > "$FAKE_FF_LOG"
pullrun
check "second plug-in: no ffmpeg run, mp3s not redone" '[[ $(ffn) == 0 ]]'
check "second plug-in: nothing pulled, nothing transcribed, no Talk" '! grep -q "^pull" "$FAKE_ADB_LOG" && [[ ! -s $FAKE_STENO_LOG && ! -s $FAKE_DASH_LOG && $(cat $W/rc) == 0 ]]'

mk "$CR/Call recording Bob_261209_080000.m4a" 2000
B=$CALLD/2026/12/"Call recording Bob_261209_080000.m4a"
FAKE_STENO_FAIL=Bob pullrun
check "transcript failure: audio pulled, ERROR on screen and in log, no Talk line, pull still ok" '[[ -e $B && ! -e ${B}.txt && $(cat $W/rc) == 0 ]] && grep -q "ERROR: transcript failed for call Call recording Bob" "$W/out" && grep -q "ERROR: transcript failed for call Call recording Bob" "$W/phone.log" && ! grep -q "Call recorded" "$FAKE_DASH_LOG"'
: > "$FAKE_STENO_LOG"; : > "$FAKE_ADB_LOG"
pullrun
check "retried next plug-in: only the failed one, no re-pull, one Talk line" '[[ -e ${B}.txt && $(grep -c . "$FAKE_STENO_LOG") == 1 && $(grep -c Bob "$FAKE_STENO_LOG") == 1 ]] && ! grep -q "^pull" "$FAKE_ADB_LOG" && [[ $(grep -c "Call recorded" "$FAKE_DASH_LOG") == 1 ]] && grep -q "Call recorded: Bob 2026-12-09 08:00" "$FAKE_DASH_LOG"'

: > "$FAKE_DASH_LOG"; mk "$CR/Call recording Zed_261209_090000.m4a" 1500
FAKE_DASH_NOLINK=1 pullrun
check "folder not shared by dashbeam: Talk line falls back to the path" 'grep -q "Call recorded: Zed .*Transcript: $CALLD/2026/12/Call recording Zed_261209_090000.m4a.txt" "$FAKE_DASH_LOG"'

: > "$FAKE_DASH_LOG"; : > "$FAKE_FF_LOG"; mk "$CR/Call recording Cy_261209_100000.m4a" 1000
CY=$CALLD/2026/12/"Call recording Cy_261209_100000.m4a"
FAKE_FF_FAIL=Cy pullrun
check "mp3 failure: ERROR on screen and in log, no mp3 or .part, m4a kept, pull ok, transcript and Talk line still go out without audio" '[[ -e $CY && ! -e ${CY%.m4a}.mp3 && ! -e ${CY%.m4a}.mp3.part && $(cat $W/rc) == 0 ]] && grep -q "ERROR: mp3 conversion failed for call Call recording Cy" "$W/out" && grep -q "ERROR: mp3 conversion failed for call Call recording Cy" "$W/phone.log" && [[ -e ${CY}.txt ]] && grep -q "Call recorded: Cy .*Transcript:" "$FAKE_DASH_LOG" && ! grep -q "Audio:" "$FAKE_DASH_LOG"'
: > "$FAKE_FF_LOG"; : > "$FAKE_ADB_LOG"
pullrun
check "mp3 retried next plug-in: only the failed one, no re-pull" '[[ -e ${CY%.m4a}.mp3 && $(ffn) == 1 ]] && grep -q Cy "$FAKE_FF_LOG" && ! grep -q "^pull" "$FAKE_ADB_LOG"'

: > "$FAKE_ADB_LOG"; mk "$CAMF/IMG_20200101_000000.jpg" 300; settime "2020-01-01 10:00:00" "$CAMF/IMG_20200101_000000.jpg"; pullrun
: > "$FAKE_ADB_LOG"; before=$(find "$CR" -type f | wc -l)
( . "$PROJECT/lib/phone-lib"; trim 30 ) <<<"yes" >"$W/out" 2>&1
check "trim deletes the old camera photo but leaves every call recording" '[[ ! -e $CAMF/IMG_20200101_000000.jpg && $(find "$CR" -type f | wc -l) == $before && $before == 5 ]] && ! grep -q "Recordings" "$FAKE_ADB_LOG"'

echo "T30 call transcripts: stenographr's real name (<name>.m4a.txt), Talk once for a transcript made earlier, pull log says what it saw"
rm -rf "$CAMF"/* "$R/.pulled" "$R/photos" "$R/videos" "$CALLD" "$CL" "$CR"; mkdir -p "$CR" "$FAKE_PHONE/Recordings/Voice Recorder"
: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"; : > "$FAKE_ADB_LOG"; : > "$FAKE_FF_LOG"
V1=$CALLD/2026/12/"Call Voice Mail_261209_083529.m4a"
mk "$CR/Call Voice Mail_261209_083529.m4a" 4100; mk "$CR/.pending-1-Call Voice Mail_261209_083600.m4a" 900
mk "$CR/Call Voice Mail_261209_083700.m4a" 5; : > "$CR/Call Voice Mail_261209_083700.m4a"; mk "$CR/notes.txt" 10
mk "$FAKE_PHONE/Recordings/Voice Recorder/memo.m4a" 700
pullrun
check "transcript is <name>.m4a.txt, not a failure" '[[ -e $V1.txt && ! -e ${V1%.m4a}.txt ]] && ! grep -q "transcript failed" "$W/out" && grep -q "1 made, 0 failed" "$W/out"'
check "one Talk line, linking the .m4a.txt" '[[ $(grep -c . "$FAKE_DASH_LOG") == 1 ]] && grep -qF "Transcript: [transcript](https://fake.example/file/$V1.txt)" "$FAKE_DASH_LOG"'
check "log lists every file seen with the reason for each skip" 'grep -q "call folder /sdcard/Recordings/Call: " "$W/phone.log" && grep -q "Call Voice Mail_261209_083529.m4a (4100 B): new, pulling" "$W/phone.log" && grep -q "\.pending-1-Call Voice Mail_261209_083600.m4a (900 B): skipped, hidden" "$W/phone.log" && grep -q "083700.m4a: skipped, 0 bytes" "$W/phone.log" && grep -q "notes.txt (10 B): skipped, not an audio extension" "$W/phone.log" && grep -q "call folder /sdcard/Recordings/Call recordings: missing" "$W/phone.log"'
check "other Recordings folders are reported, not pulled" 'grep -q "call folder /sdcard/Recordings/Voice Recorder: 1 file(s), NOT a call folder" "$W/phone.log" && [[ ! -e $CALLD/2026/12/memo.m4a ]] && ! grep -q "memo" "$FAKE_STENO_LOG"'
: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"
pullrun
check "next plug-in: no second Talk line, nothing transcribed; already-pulled is logged" '[[ ! -s $FAKE_DASH_LOG && ! -s $FAKE_STENO_LOG ]] && grep -q "call files already pulled: 1" "$W/phone.log" && ! grep -q "skipped, already pulled" "$W/phone.log"'
# the recording that was still being written is complete on the next plug-in
mk "$CR/Call Voice Mail_261209_083600.m4a" 9000; rm -f "$CR/.pending-1-Call Voice Mail_261209_083600.m4a"
pullrun
check "the second recording is pulled once complete, transcribed, one new Talk line" '[[ -e $CALLD/2026/12/"Call Voice Mail_261209_083600.m4a.txt" && $(grep -c . "$FAKE_DASH_LOG") == 1 ]] && grep -q "083600" "$FAKE_DASH_LOG"'
# a call transcribed by an earlier run (before this fix) gets its Talk line once
rm -f "$CALLD/.talked"; : > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"
pullrun; pullrun
check "existing transcripts, no ledger: each call announced exactly once, stenographr not called" '[[ $(grep -c . "$FAKE_DASH_LOG") == 2 && ! -s $FAKE_STENO_LOG ]]'

echo "T31 call mp3s and transcripts run in a background unit: the pull returns first, the lock is free, failures are counted and said in Talk"
rm -rf "$CAMF"/* "$R/.pulled" "$CALLD" "$CR"; mkdir -p "$CR"
: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"; : > "$FAKE_UNIT_LOG"; : > "$FAKE_ADB_LOG"; : > "$FAKE_FF_LOG"; : > "$W/phone.log"
mk "$CR/Call recording Slow_261209_110000.m4a" 1200
t0=$(date +%s.%N)
( export FAKE_SYSTEMD_RUN_BG=1 FAKE_STENO_SLEEP=2; flock -n "$LOCK" true && echo LOCK-FREE-BEFORE; bash "$PROJECT/bin/phone-pull" --no-clips; echo "rc=$?"; flock -n "$LOCK" true && echo LOCK-FREE ) >"$W/out" 2>&1
t1=$(date +%s.%N)
check "pull returned before the job finished (did not wait for the 2 s transcript)" '(( $(echo "$t1 - $t0 < 1.5" | bc -l) )) && grep -q "rc=0" "$W/out" && grep -q "safe to unplug" "$W/out" && ! grep -q unit-end "$FAKE_UNIT_LOG"'
check "job is a phone-calls unit, started with PATH" 'grep -q "systemd-run phone-calls" "$FAKE_UNIT_LOG"'
check "pull lock is free while the job still runs" 'grep -q "^LOCK-FREE$" "$W/out"'
for i in $(seq 100); do grep -q unit-end "$FAKE_UNIT_LOG" && break; sleep 0.2; done
SL=$CALLD/2026/12/"Call recording Slow_261209_110000.m4a"
check "job finished the mp3 and the transcript and said it in Talk" '[[ -e ${SL%.m4a}.mp3 && -e $SL.txt ]] && grep -q "Call recorded: Slow" "$FAKE_DASH_LOG" && grep -qE "calls: 1 mp3 made, 0 failed; 1 transcript.* made, 0 failed" "$W/phone.log"'
check "no failure line in Talk when nothing failed" '! grep -q "⚠" "$FAKE_DASH_LOG"'
: > "$FAKE_DASH_LOG"; : > "$W/phone.log"; : > "$FAKE_UNIT_LOG"
mk "$CR/Call recording Bad_261209_120000.m4a" 1300
FAKE_STENO_FAIL=Bad FAKE_FF_FAIL=Bad pullrun
check "failures: one summary line with the count, one Talk warning, pull ok" '[[ $(cat $W/rc) == 0 ]] && grep -c "^.* calls: " "$W/phone.log" | grep -qx 1 && grep -qE "calls: 0 mp3 made, 1 failed; 0 transcript.* made, 1 failed" "$W/phone.log" && [[ $(grep -c "⚠" "$FAKE_DASH_LOG") == 1 ]] && grep -q "2 call" "$FAKE_DASH_LOG"'

echo "T32 md5: the phone is asked only when size or mtime differs; names are batched; failures are shown; the pulled size is recorded"
D0="$(date -d "5 days ago" +%F) 10:00:00"; D1="$(date -d "4 days ago" +%F) 10:00:00"; D2="$(date -d "3 days ago" +%F) 10:00:00"; D3="$(date -d "2 days ago" +%F) 10:00:00"   # recent: the old code asked the phone about these
dbreset; : > "$W/phone.log"
for n in a b c; do mk "$CAMF/$n.jpg" 300; settime "$D0" "$CAMF/$n.jpg"; done
dbpull
check "ledger line is name|size|md5|mtime" 'grep -qE "^a.jpg\|300\|[0-9a-f]{32}\|$(date -d "$D0" +%s)$" "$R/.pulled"'
: > "$FAKE_ADB_LOG"; dbpull
check "unchanged size and mtime: no md5 asked of the phone" '! grep -q "md5sum --" "$FAKE_ADB_LOG" && grep -qi "nothing new" "$W/out"'
settime "$D1" "$CAMF/a.jpg"; : > "$FAKE_ADB_LOG"; dbpull
check "mtime differs, same bytes: md5 asked once, nothing pulled" '[[ $(grep -c "md5sum --" "$FAKE_ADB_LOG") == 1 ]] && grep -qi "nothing new" "$W/out"'
: > "$FAKE_ADB_LOG"; dbpull
check "the new mtime was recorded: not asked again" '! grep -q "md5sum --" "$FAKE_ADB_LOG"'
mk "$CAMF/b.jpg" 300; settime "$D2" "$CAMF/b.jpg"; mb=$(md5of "$CAMF/b.jpg"); dbpull
check "mtime and content differ, same size: pulled beside the first" '[[ $(find "$R/photos" -name "b-${mb:0:8}.jpg" | wc -l) == 1 ]]'
settime "$D3" "$CAMF/c.jpg"; : > "$W/phone.log"; : > "$FAKE_ADB_LOG"
FAKE_ADB_MD5_FAIL=1 dbpull
check "md5 fetch failure is reported, not hidden; the file is not pulled twice" 'grep -qi "WARNING.*md5" "$W/phone.log" && grep -qi "nothing new" "$W/out"'
dbreset; : > "$W/phone.log"
for i in $(seq 30); do mk "$CAMF/photo number $i.jpg" 100; settime "$D0" "$CAMF/photo number $i.jpg"; done
dbpull
for i in $(seq 30); do settime "$D1" "$CAMF/photo number $i.jpg"; done
: > "$FAKE_ADB_LOG"; ( export MD5_BATCH_BYTES=150; dbpull )
check "30 names with a 150-byte limit: several md5 calls, each short, nothing re-pulled" '[[ $(grep -c "md5sum --" "$FAKE_ADB_LOG") -ge 5 ]] && ! grep "md5sum --" "$FAKE_ADB_LOG" | awk "length > 400 { bad=1 } END { exit !bad }" && grep -qi "nothing new" "$W/out"'
dbreset
mk "$CAMF/grow.jpg" 400; settime "$D0" "$CAMF/grow.jpg"
( export FAKE_ADB_GROW=grow.jpg; dbpull )
check "file grew after it was listed: the pulled size is recorded, not the listed one" 'grep -qE "^grow.jpg\|$(stat -c %s "$CAMF/grow.jpg")\|" "$R/.pulled" && ! grep -q "^grow.jpg|400|" "$R/.pulled"'
dbreset

echo "T33 calls: Talk with TRANSCRIBE=0, every call extension gets an mp3, a kept mp3 is no new call, old transcripts are not announced, transcripts stop after 3 tries"
rm -rf "$CAMF"/* "$R/.pulled" "$CALLD" "$CR"; mkdir -p "$CR" "$CALLD/2026/12"
: > "$FAKE_DASH_LOG"; : > "$FAKE_STENO_LOG"; : > "$FAKE_FF_LOG"; : > "$W/phone.log"
E=$CALLD/2026/12
echo x > "$E/Call Fresh_261209_090000.m4a"; echo t > "$E/Call Fresh_261209_090000.m4a.txt"
cp "$W/config" "$W/config.save"; echo "TRANSCRIBE=0" >> "$W/config"
pullrun
check "TRANSCRIBE=0: Talk line for an existing transcript, stenographr not called" '[[ $(grep -c "Call recorded: Call Fresh" "$FAKE_DASH_LOG") == 1 && ! -s $FAKE_STENO_LOG ]]'
mv "$W/config.save" "$W/config"
echo x > "$E/Call Amr_261209_091000.amr"; echo x > "$E/Call Opus_261209_092000.opus"; echo x > "$E/Call Wav_261209_093000.WAV"
: > "$FAKE_STENO_LOG"; : > "$FAKE_DASH_LOG"; : > "$FAKE_FF_LOG"; pullrun
check "mp3 made for .amr, .opus and .WAV calls too" '[[ -e $E/"Call Amr_261209_091000.mp3" && -e $E/"Call Opus_261209_092000.mp3" && -e $E/"Call Wav_261209_093000.mp3" ]]'
check "those mp3 copies are not calls of their own" '! grep -q "\.mp3" "$FAKE_STENO_LOG" && [[ $(grep -c "Call recorded" "$FAKE_DASH_LOG") == 3 ]]'
rm -f "$E/Call Amr_261209_091000.amr"          # the original is deleted to save space, the mp3 stays
rm -f "$E/Call Amr_261209_091000.amr.txt"; : > "$FAKE_STENO_LOG"; : > "$FAKE_DASH_LOG"; pullrun
check "a kept mp3 without its original is not transcribed or announced" '[[ ! -s $FAKE_STENO_LOG && ! -s $FAKE_DASH_LOG ]] && ! grep -q "Amr" "$FAKE_STENO_LOG"'
# first run after an upgrade: hundreds of old transcripts, no .talked
rm -rf "$CALLD"; mkdir -p "$E"
for i in 1 2 3; do echo x > "$E/Call Old${i}_26120${i}.m4a"; echo t > "$E/Call Old${i}_26120${i}.m4a.txt"; settime "2026-11-01 10:00:00" "$E/Call Old${i}_26120${i}.m4a.txt"; done
echo x > "$E/Call New_261209_150000.m4a"; echo t > "$E/Call New_261209_150000.m4a.txt"
: > "$FAKE_DASH_LOG"; pullrun; pullrun
check "old transcripts are not announced, the fresh one is, once" '[[ $(grep -c . "$FAKE_DASH_LOG") == 1 ]] && grep -q "Call recorded: Call New" "$FAKE_DASH_LOG"'
rm -rf "$CALLD" "$CR"; mkdir -p "$CR"; : > "$FAKE_STENO_LOG"; : > "$FAKE_DASH_LOG"; : > "$W/phone.log"
mk "$CR/Call recording Tri_261209_160000.m4a" 900
for i in 1 2 3 4 5; do FAKE_STENO_FAIL=Tri pullrun; done
check "a transcript that keeps failing: stenographr tried 3 times, then left alone" '[[ $(grep -c Tri "$FAKE_STENO_LOG") == 3 ]]'
check "reported once as given up, in .failed" '[[ $(grep -c "giving up on call Call recording Tri" "$W/phone.log") == 1 ]] && grep -q "Tri" "$CALLD/.failed"'
pullrun
check "it stays out of later runs even when stenographr would work" '[[ $(grep -c Tri "$FAKE_STENO_LOG") == 3 ]]'

echo "T33b call_tries with no .failed file prints 0 (mawk prints nothing and exits 2 on a missing file)"
mkdir -p "$W/mawkish" "$W/ct"
printf '#!/bin/bash\nfor a; do last=$a; done\n[[ -e $last ]] || { echo "awk: cannot open $last" >&2; exit 2; }\nexec /usr/bin/gawk "$@"\n' > "$W/mawkish/awk"; chmod +x "$W/mawkish/awk"
check "no .failed: prints 0 and the comparison has no arithmetic error" 'out=$( PATH="$W/mawkish:$PATH"; . "$PROJECT/lib/phone-lib"; CALLS=$W/ct; v=$(call_tries "$CALLS/x.m4a"); echo "v=[$v]"; (( $(call_tries "$CALLS/x.m4a") >= CALL_FAIL_MAX )) || echo queued ) 2>&1; [[ $out == "v=[0]"$'"'\n'"'queued ]]'
check "no line for the file: prints 0" '[[ $( . "$PROJECT/lib/phone-lib"; CALLS=$W/ct; printf "2\tother.m4a\n" > "$CALLS/.failed"; call_tries "$CALLS/x.m4a" ) == 0 ]]'
rm -f "$W/ct/.failed"

echo "T34 audio sync refuses an empty laptop listing when the manifest knows many files for it"
mkdir -p "$W/mhold"; mv "$MUS" "$W/mhold/music"; mkdir -p "$MUS"; cp "$MAN" "$W/man.t34"
for i in 1 2 3 4 5 6 7 8; do printf 'music/gone %d.mp3\t100\n' "$i" >> "$MAN"; done
runm "yes"
check "empty folder + 8+ manifest entries: refused, nothing pushed/pulled/deleted, clear warning" '[[ $(cat $W/rc) != 0 ]] && ! grep -qE "^(push|pull)|rm " "$FAKE_ADB_LOG" && grep -qi "refusing" "$W/out" && grep -q "ERROR" "$W/phone.log" && [[ -e "$PM/it'"'"'s here.mp3" ]]'
cp "$W/man.t34" "$MAN"; runm ""
check "a handful in the manifest is not refused (small folder)" '! grep -qi "refusing" "$W/out"'
rm -rf "$MUS"; mv "$W/mhold/music" "$MUS"; cp "$W/man.t34" "$MAN"

echo "T35 phone-dock status: last pull, today's counts, last failure, calls job, connection; read-only, never touches the phone"
S=$W/st; mkdir -p "$S/root/calls"; TODAY=$(date +%F); YEST=$(date -d yesterday +%F)
printf 'ROOT=%s/root\nCALLS=%s/root/calls\nLOG=%s/phone-pull.log\n' "$S" "$S" "$S" > "$S/config"
cat > "$S/phone-pull.log" <<LOGEOF
$YEST 09:00:00 pulled photos/2026/12/old.jpg (1.0KiB) md5 ok
$YEST 09:00:05 done: 1 photos, 0 videos pulled; 0 phone files older than 60 days already backed up (--trim)
$TODAY 08:00:00 ERROR: phone not found in adb within 30s (plugged in? USB debugging authorised?)
$TODAY 10:00:00 pulled photos/2026/12/a.jpg (1.0KiB) md5 ok
$TODAY 10:00:01 pulled photos/2026/12/b.jpg (1.0KiB) md5 ok
$TODAY 10:00:02 pulled videos/2026/12/c.mp4 (1.0MiB) md5 ok
$TODAY 10:00:03 pulled call 2026/12/call1.m4a (1.0KiB) md5 ok
$TODAY 10:00:09 done: 2 photos, 1 videos pulled, 1 call recordings; 0 phone files older than 60 days already backed up (--trim)
$TODAY 10:01:00 calls: 1 mp3 made, 0 failed; 0 transcript(s) made, 0 failed
LOGEOF
printf '3\t2026/12/call9.m4a\n' > "$S/root/calls/.failed"
sd() { PHONE_CONFIG=$S/config bash "$PROJECT/bin/phone-dock" status "$@"; }
: > "$FAKE_ADB_LOG"; cp "$S/phone-pull.log" "$S/log.before"
sd --json > "$W/status.json"
check "--json is valid JSON" 'jq -e . "$W/status.json" >/dev/null'
check "last pull time and result" '[[ $(jq -r .last_pull.time "$W/status.json") == "$TODAY 10:00:09" && $(jq -r .last_pull.ok "$W/status.json") == true ]]'
check "photos and calls pulled today (yesterday and videos not counted)" '[[ $(jq .today.photos "$W/status.json") == 2 && $(jq .today.calls "$W/status.json") == 1 ]]'
check "last failure: time and one line" '[[ $(jq -r .last_failure.time "$W/status.json") == "$TODAY 08:00:00" && $(jq -r .last_failure.line "$W/status.json") == "ERROR: phone not found"* ]]'
check "calls job: not running, last summary, one call given up" '[[ $(jq .calls.running "$W/status.json") == false && $(jq -r .calls.last "$W/status.json") == *"calls: 1 mp3 made"* && $(jq .calls.gave_up "$W/status.json") == 1 ]]'
check "connected now (adb devices)" '[[ $(jq .connected "$W/status.json") == true ]]'
check "never touches the phone: only adb devices" '[[ -s $FAKE_ADB_LOG ]] && ! grep -qvx "devices" "$FAKE_ADB_LOG"'
check "read-only: log untouched, no lock or ledger created" 'cmp -s "$S/phone-pull.log" "$S/log.before" && [[ ! -e $S/phone-pull.lock && ! -e $S/root/.pulled && ! -e $S/root/photos ]]'
check "text mode prints the same facts" 'out=$(sd); grep -q "connected" <<<"$out" && grep -q "phone not found" <<<"$out" && grep -q "2 photos" <<<"$out"'
FAKE_ADB_NODEV=1 FAKE_CALLS_ACTIVE=1 sd --json > "$W/status2.json"
check "no phone: connected false; running calls job: true" '[[ $(jq .connected "$W/status2.json") == false && $(jq .calls.running "$W/status2.json") == true ]]'
printf '%s 11:00:00 ERROR: could not list /sdcard/DCIM/Camera on the phone\n' "$TODAY" >> "$S/phone-pull.log"
printf '%s 11:00:01 done: 1 photos, 0 videos pulled, 2 FAILED (see log)\n' "$TODAY" >> "$S/phone-pull.log"
sd --json > "$W/status3.json"
check "a pull with failures is ok=false and the newest failure wins" '[[ $(jq .last_pull.ok "$W/status3.json") == false && $(jq -r .last_failure.line "$W/status3.json") == *"could not list"* ]]'
rm -f "$S/phone-pull.log" "$S/root/calls/.failed"
sd --json > "$W/status4.json"; rc4=$?
check "no log at all: valid JSON with nulls, exit 0" '[[ $rc4 == 0 && $(jq .last_pull "$W/status4.json") == null && $(jq .last_failure "$W/status4.json") == null && $(jq .today.photos "$W/status4.json") == 0 ]]'
sd --bogus >/dev/null 2>&1; rc5=$?
check "bad option: usage, exit 2" '[[ $rc5 == 2 ]]'
t0=$(date +%s%N); sd --json >/dev/null; t1=$(date +%s%N)
check "fast (< 1 s)" '(( t1 - t0 < 1000000000 ))'

echo; echo "$pass passed, $fail failed"; (( fail == 0 ))
