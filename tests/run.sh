#!/bin/bash
# EXSESS test suite. Uses only synthetic data in a temporary directory, and
# fake gum/ffmpeg/ffprobe binaries, so no camera, terminal or real participant
# data is needed.
#
# Usage: ./tests/run.sh

REPO=$(cd "$(dirname "$0")/.." && pwd)
SCRIPTS="$REPO/scripts"

PASS=0
FAIL=0
WORK=$(mktemp -d)
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [ -n "$2" ] && printf '       %s\n' "$2"; }
check() { # check DESCRIPTION COMMAND...
    desc="$1"; shift
    if "$@"; then ok "$desc"; else fail "$desc"; fi
}
eq() { # eq DESCRIPTION EXPECTED ACTUAL
    if [ "$2" = "$3" ]; then ok "$1"; else fail "$1" "expected [$2], got [$3]"; fi
}

# ---------------------------------------------------------------- fake tools
STUBS="$WORK/stubs"
mkdir -p "$STUBS"

# gum: input/choose/confirm answers are popped from $GUM_ANSWERS, one per line.
cat > "$STUBS/gum" <<'EOF'
#!/bin/bash
pop() {
    line=$(head -n 1 "$GUM_ANSWERS")
    tail -n +2 "$GUM_ANSWERS" > "$GUM_ANSWERS.tmp" && mv "$GUM_ANSWERS.tmp" "$GUM_ANSWERS"
    printf '%s' "$line"
}
case "$1" in
    input|choose) pop ;;
    confirm) [ "$(pop)" = "y" ] ;;
    style) echo "${@: -1}" ;;
esac
EOF

# ffmpeg: behaviour chosen by FAKE_FFMPEG_MODE
# (ok, startfail, startfail_partial, die, empty).
# Python is used because a background shell script cannot trap SIGINT.
cat > "$STUBS/ffmpeg" <<'EOF'
#!/usr/bin/env python3
import os, signal, sys, time
out = sys.argv[-1]
mode = os.environ.get("FAKE_FFMPEG_MODE", "ok")
if "-n" in sys.argv and os.path.exists(out):
    sys.exit(1)
if mode == "startfail":
    sys.exit(1)
if mode == "startfail_partial":
    open(out, "w").write("PARTIAL\n")
    sys.exit(1)
if mode != "empty":
    with open(out, "w") as f:
        f.write("FAKEVIDEO\n")
if mode == "die":
    time.sleep(1)
    sys.exit(1)
signal.signal(signal.SIGINT, lambda *a: sys.exit(0))
while True:
    time.sleep(0.1)
EOF

# ffprobe: accepts only files written by the fake ffmpeg
cat > "$STUBS/ffprobe" <<'EOF'
#!/bin/bash
grep -q FAKEVIDEO "${@: -1}" 2>/dev/null
EOF

chmod +x "$STUBS"/*
export PATH="$STUBS:$PATH"
export TERM=dumb
export VIDEO_DEV=/dev/null AUDIO_SOURCE=none

# ------------------------------------------------------------ fixture helpers
# new_env: fresh working dir with an open session "TEST01" and 10 participants
new_env() {
    ENV="$WORK/env$RANDOM$RANDOM"
    SDIR="$ENV/data/sessions/TEST01"
    mkdir -p "$SDIR"
    printf 'id: x\ncode: TEST01\ncreated: 2026-11-30T10:00:00Z\ndescription: ""\nlocation: ""\n' > "$SDIR/session.yml"
    echo "turn_id,record_uuid,user_uuid,user_id,age,weight,height,gender,main_hand,share" > "$SDIR/subjects.csv"
    for i in 01 02 03 04 05 06 07 08 09 10; do
        echo "$i,rec-$i,uuid-$i,DNI$i,30,70,170,Male,Right,Yes" >> "$SDIR/subjects.csv"
    done
    echo "$SDIR" > "$ENV/.session"
    export OUTPUT_DIR="$ENV/videos"
    export GUM_ANSWERS="$ENV/answers"
    : > "$GUM_ANSWERS"
    cd "$ENV" || exit 1
}
answers() { printf '%s\n' "$@" > "$GUM_ANSWERS"; }
last_row() { tail -n 1 "$SDIR/exercises.csv"; }

# Run ex.sh, pressing 'q' after DELAY seconds
run_ex() { # run_ex DELAY ARGS...
    delay="$1"; shift
    (sleep "$delay"; printf q) | bash "$SCRIPTS/ex.sh" "$@" > "$ENV/ex.out" 2>&1
}

# ------------------------------------------------------------------- tests
echo "normalize_id"
. "$SCRIPTS/lib.sh"
for pair in 1:01 8:08 08:08 09:09 010:10 0010:10 123:123; do
    eq "normalize_id ${pair%%:*} -> ${pair##*:}" "${pair##*:}" "$(normalize_id "${pair%%:*}")"
done
for bad in "" 0 00 abc 1a -1 " 1" 1234567; do
    check "normalize_id rejects '$bad'" bash -c ". '$SCRIPTS/lib.sh'; ! normalize_id '$bad' >/dev/null"
done

echo "is_valid_user_id"
for good in 12345678Z X1234567L; do
    check "accepts $good" is_valid_user_id "$good"
done
for bad in "" "123,45" "1.*" "12 34" '12"34' "12345678-Z"; do
    check "rejects '$bad'" bash -c ". '$SCRIPTS/lib.sh'; ! is_valid_user_id '$bad'"
done

echo "rec.sh: padded exercise IDs and overwrite protection"
new_env
sh "$SCRIPTS/rec.sh" start 08 > /dev/null 2>&1 && sh "$SCRIPTS/rec.sh" stop > /dev/null 2>&1
check "start 08 records TEST01_08.mp4" test -s "$OUTPUT_DIR/TEST01/TEST01_08.mp4"
sh "$SCRIPTS/rec.sh" start 9 > /dev/null 2>&1 && sh "$SCRIPTS/rec.sh" stop > /dev/null 2>&1
check "start 9 records TEST01_09.mp4" test -s "$OUTPUT_DIR/TEST01/TEST01_09.mp4"
check "no TEST01_00.mp4 created" test ! -e "$OUTPUT_DIR/TEST01/TEST01_00.mp4"
echo "ORIGINAL" > "$OUTPUT_DIR/TEST01/TEST01_08.mp4"
sh "$SCRIPTS/rec.sh" start 08 > /dev/null 2>&1
eq "start refuses an existing recording" "1" "$?"
eq "existing recording left untouched" "ORIGINAL" "$(cat "$OUTPUT_DIR/TEST01/TEST01_08.mp4")"
check "no pid file after refusal" test ! -e .rec.pid
sh "$SCRIPTS/rec.sh" start 0 > /dev/null 2>&1
eq "start rejects exercise 0" "1" "$?"

echo "rec.sh: failure detection"
new_env
FAKE_FFMPEG_MODE=startfail sh "$SCRIPTS/rec.sh" start 01 > /dev/null 2>&1
eq "ffmpeg failing at startup -> start exits 1" "1" "$?"
check "no pid file after failed start" test ! -e .rec.pid
FAKE_FFMPEG_MODE=die sh "$SCRIPTS/rec.sh" start 02 > /dev/null 2>&1
sleep 1.5
sh "$SCRIPTS/rec.sh" status > /dev/null 2>&1
eq "status reports a dead recording (exit 1)" "1" "$?"
sh "$SCRIPTS/rec.sh" stop > "$ENV/stop.out" 2>&1
eq "ffmpeg dying mid-recording -> stop exits 1" "1" "$?"
check "stop says the recording failed" grep -q "FAILED" "$ENV/stop.out"
check "pid file cleaned up" test ! -e .rec.pid
FAKE_FFMPEG_MODE=empty sh "$SCRIPTS/rec.sh" start 03 > /dev/null 2>&1
sh "$SCRIPTS/rec.sh" stop > /dev/null 2>&1
eq "missing output file -> stop exits 1" "1" "$?"
FAKE_FFMPEG_MODE=startfail_partial sh "$SCRIPTS/rec.sh" start 04 > /dev/null 2>&1
eq "partial output on failed start -> exit 1" "1" "$?"
check "partial output moved aside, not deleted" bash -c "ls '$OUTPUT_DIR'/TEST01/TEST01_04.failed-*.mp4 >/dev/null 2>&1"
sh "$SCRIPTS/rec.sh" start 04 > /dev/null 2>&1 && sh "$SCRIPTS/rec.sh" stop > /dev/null 2>&1
eq "retry after failed start records exercise 04" "0" "$?"

echo "ex.sh: decimal turn IDs and exercise numbering"
new_env
answers 08
run_ex 0.5 --no-rec
eq "turn input 08 selects turn 08" "01,TEST01_01,08,uuid-08" "$(last_row | cut -d, -f1-4)"
answers 8
run_ex 0.5 --no-rec
eq "turn input 8 selects turn 08" "02,TEST01_02,08,uuid-08" "$(last_row | cut -d, -f1-4)"
answers 010
run_ex 0.5 --no-rec
eq "turn input 010 selects turn 10 (not octal 8)" "03,TEST01_03,10,uuid-10" "$(last_row | cut -d, -f1-4)"
answers abc n
run_ex 0.5 --no-rec
eq "invalid turn input aborts" "1" "$?"
eq "invalid turn input writes no row" "4" "$(wc -l < "$SDIR/exercises.csv")"
# Continue numbering after exercise 08 (octal trap: 08 + 1)
echo "08,TEST01_08,01,uuid-01,t,t,1" >> "$SDIR/exercises.csv"
answers 1
run_ex 0.5 --no-rec
eq "exercise after 08 is 09" "09,TEST01_09" "$(last_row | cut -d, -f1-2)"
answers 1
run_ex 0.5 --no-rec
eq "exercise after 09 is 10" "10,TEST01_10" "$(last_row | cut -d, -f1-2)"

echo "ex.sh: recording"
new_env
answers 3
run_ex 0.8 --rec
eq "successful recording -> exit 0" "0" "$?"
check "video named after exercise ID" test -s "$OUTPUT_DIR/TEST01/TEST01_01.mp4"
check "reports video saved" grep -q "Video recording saved" "$ENV/ex.out"
answers 3
FAKE_FFMPEG_MODE=die run_ex 2 --rec
eq "recording dying mid-exercise -> exit 2" "2" "$?"
eq "timing row still saved" "02,TEST01_02,03" "$(last_row | cut -d, -f1-3)"
check "reports video FAILED" grep -q "FAILED" "$ENV/ex.out"
check "does not claim video saved" bash -c "! grep -q 'Video recording saved' '$ENV/ex.out'"
check ".active_exercise cleaned up" test ! -e .active_exercise

echo "ex.sh: aborted exercise"
new_env
answers 3
bash "$SCRIPTS/ex.sh" --rec < /dev/null > "$ENV/ex.out" 2>&1 &
EXPID=$!
sleep 1.5
kill -TERM "$EXPID"
wait "$EXPID"
eq "abort -> exit 130" "130" "$?"
check "abort writes no row" test "$(wc -l < "$SDIR/exercises.csv")" -eq 1
check "aborted video renamed" bash -c "ls '$OUTPUT_DIR'/TEST01/TEST01_01.aborted-*.mp4 >/dev/null 2>&1"
check "no recording left running" test ! -e .rec.pid
answers 3
run_ex 0.8 --rec
eq "rerun after abort -> exit 0" "0" "$?"
check "rerun records exercise 01" test -s "$OUTPUT_DIR/TEST01/TEST01_01.mp4"
eq "rerun row is exercise 01" "01,TEST01_01,03" "$(last_row | cut -d, -f1-3)"

echo "ex.sh: write failures"
new_env
answers 1
run_ex 0.5 --no-rec
chmod 444 "$SDIR/exercises.csv"
answers 1
run_ex 0.5 --no-rec
rc=$?
chmod 644 "$SDIR/exercises.csv"
if [ "$(id -u)" -eq 0 ]; then
    echo "  skip (running as root, permissions not enforced)"
else
    eq "unwritable exercises.csv -> exit 1" "1" "$rc"
    check "prints the row for manual recovery" grep -q "02,TEST01_02,01" "$ENV/ex.out"
fi

echo "ses.sh: open/close round trip"
new_env
rm -f .session
sh "$SCRIPTS/ses.sh" open > "$ENV/open.out" 2>&1
eq "open -> exit 0" "0" "$?"
NEWDIR=$(cat .session 2>/dev/null)
NEWCODE=$(basename "$NEWDIR")
check "session.yml written" grep -q "^code: $NEWCODE$" "$NEWDIR/session.yml"
check "session recorded in sessions.csv" grep -q "^$NEWCODE,sessions/$NEWCODE," data/sessions.csv
sh "$SCRIPTS/ses.sh" open > /dev/null 2>&1
eq "second open refused" "1" "$?"
sh "$SCRIPTS/ses.sh" close > /dev/null 2>&1
eq "close without exercises -> exit 0" "0" "$?"
check ".session removed" test ! -e .session

echo "ses.sh: close keeps the session if export fails"
new_env
echo "exercise_id,exercise_uuid,turn_id,user_uuid,start_time,stop_time,duration_seconds" > "$SDIR/exercises.csv"
echo "01,TEST01_01,01,uuid-01,a,b,1" >> "$SDIR/exercises.csv"
chmod 555 "$ENV/data"
sh "$SCRIPTS/ses.sh" close > "$ENV/close.out" 2>&1
rc=$?
chmod 755 "$ENV/data"
if [ "$(id -u)" -eq 0 ]; then
    echo "  skip (running as root, permissions not enforced)"
else
    eq "failed export -> exit 1" "1" "$rc"
    check ".session kept for retry" test -f .session
    check "no partial export left behind" bash -c "! ls '$ENV/data'/*.exercises.csv* >/dev/null 2>&1"
fi
sh "$SCRIPTS/ses.sh" close > /dev/null 2>&1
eq "retry succeeds" "0" "$?"
check ".session removed after successful close" test ! -e .session
check "export written" test -s "$ENV/data/261130_TEST01.exercises.csv"

echo "new.sh: participant identifiers"
new_env
echo "user_id,user_uuid,first_registration,last_registration" > data/users.csv
echo "DNI08,uuid-08,2026-01-01T00:00:00Z,2026-01-01T00:00:00Z" >> data/users.csv
cp data/users.csv users.before; cp "$SDIR/subjects.csv" subjects.before
answers "123,45" n
sh "$SCRIPTS/new.sh" > /dev/null 2>&1
eq "DNI with comma -> exit 1" "1" "$?"
check "users.csv unchanged" cmp -s users.before data/users.csv
check "subjects.csv unchanged" cmp -s subjects.before "$SDIR/subjects.csv"
answers 'DNI.*' n
sh "$SCRIPTS/new.sh" > /dev/null 2>&1
eq "DNI with regex characters -> exit 1" "1" "$?"
answers DNI08 30 170 70 Male Right Yes
sh "$SCRIPTS/new.sh" > /dev/null 2>&1
eq "existing DNI registers (exit 0)" "0" "$?"
eq "existing DNI reuses its user_uuid" "11,uuid-08,DNI08" "$(tail -n 1 "$SDIR/subjects.csv" | cut -d, -f1,3,4)"
eq "first_registration preserved" "2026-01-01T00:00:00Z" "$(grep '^DNI08,' data/users.csv | cut -d, -f3)"
check "last_registration updated" bash -c "[ \"\$(grep '^DNI08,' data/users.csv | cut -d, -f4)\" != 2026-01-01T00:00:00Z ]"
eq "users.csv still has one row for DNI08" "1" "$(grep -c '^DNI08,' data/users.csv)"
# Digit-only IDs must match as strings: 123 is not 0123
echo "0123,uuid-0123,2026-01-01T00:00:00Z,2026-01-01T00:00:00Z" >> data/users.csv
answers 123 "" "" "" Male Right Yes
sh "$SCRIPTS/new.sh" > /dev/null 2>&1
check "DNI 123 does not reuse 0123's user_uuid" bash -c "[ \"\$(tail -n 1 '$SDIR/subjects.csv' | cut -d, -f3)\" != uuid-0123 ]"
eq "DNI 0123 row untouched" "0123,uuid-0123,2026-01-01T00:00:00Z,2026-01-01T00:00:00Z" "$(grep '^0123,' data/users.csv)"
answers NEW1 "" "" "" Female Left No
sh "$SCRIPTS/new.sh" > /dev/null 2>&1
eq "new DNI gets turn 13" "13,NEW1" "$(tail -n 1 "$SDIR/subjects.csv" | cut -d, -f1,4)"
eq "new DNI added to users.csv" "1" "$(grep -c '^NEW1,' data/users.csv)"

echo "migrate.sh"
new_env
rm -f .session
LDIR="$ENV/data/2026/01/01/1000"
mkdir -p "$LDIR"
printf 'id: x\ncode: OLD001\ncreated: 2026-01-01T10:00:00Z\n' > "$LDIR/session.yml"
printf 'turn_id,record_uuid,user_id,age,weight,height,gender,main_hand,share\n01,r1,AAA1,20,60,160,Female,Left,No\n' > "$LDIR/subjects.csv"
printf 'exercise_id,turn_id,start_time,stop_time,duration_seconds\n01,01,s1,e1,5\n' > "$LDIR/exercises.csv"
bash "$SCRIPTS/migrate.sh" > "$ENV/mig.out" 2>&1
eq "legacy migration -> exit 0" "0" "$?"
UUID=$(grep '^AAA1,' data/users.csv | cut -d, -f2)
check "user_uuid created" test -n "$UUID"
eq "subjects.csv migrated" "01,r1,$UUID,AAA1,20,60,160,Female,Left,No" "$(tail -n 1 "$LDIR/subjects.csv")"
eq "exercises.csv migrated" "01,OLD001_01,01,$UUID,s1,e1,5" "$(tail -n 1 "$LDIR/exercises.csv")"
check "backups kept" test -f "$LDIR/subjects.csv.backup" -a -f "$LDIR/exercises.csv.backup"
cp "$LDIR/subjects.csv" s.after; cp "$LDIR/exercises.csv" e.after; cp data/users.csv u.after
bash "$SCRIPTS/migrate.sh" > /dev/null 2>&1
eq "rerun -> exit 0" "0" "$?"
check "rerun leaves subjects.csv unchanged" cmp -s s.after "$LDIR/subjects.csv"
check "rerun leaves exercises.csv unchanged" cmp -s e.after "$LDIR/exercises.csv"
check "rerun leaves users.csv unchanged" cmp -s u.after data/users.csv
# Exercises with user_uuid but no exercise_uuid: unsupported, must be rejected
printf 'exercise_id,turn_id,user_uuid,start_time,stop_time,duration_seconds\n01,01,u,s,e,5\n' > "$LDIR/exercises.csv"
cp "$LDIR/exercises.csv" e.bad
bash "$SCRIPTS/migrate.sh" > "$ENV/mig.out" 2>&1
eq "unsupported exercises schema -> exit 1" "1" "$?"
check "unsupported file left unchanged" cmp -s e.bad "$LDIR/exercises.csv"
check "error names the unsupported header" grep -q "Unsupported exercises.csv header" "$ENV/mig.out"

echo
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
