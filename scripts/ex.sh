#!/bin/bash

SESSION_FILE=".session"
ACTIVE_EXERCISE_FILE=".active_exercise"
SCRIPT_DIR=$(dirname "$0")
REC_SCRIPT="$SCRIPT_DIR/rec.sh"
. "$SCRIPT_DIR/lib.sh"
RECORD_VIDEO=""

usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -r, --rec      Automatically record video without prompting"
    echo "      --no-rec   Skip video recording without prompting"
    echo "  -h, --help     Show this help message"
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        -r|--rec)
            RECORD_VIDEO="yes"
            shift
            ;;
        --no-rec)
            RECORD_VIDEO="no"
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Run '$0 --help' for usage." >&2
            exit 1
            ;;
    esac
done

# Ensure an active session exists
if [ ! -f "$SESSION_FILE" ]; then
    echo "No active session."
    exit 1
fi

SESSION_DIR=$(cat "$SESSION_FILE")
CSV_FILE="$SESSION_DIR/exercises.csv"

# Get session code from session.yml
SESSION_YML="$SESSION_DIR/session.yml"
SESSION_CODE=$(awk -F': ' '/^code:/ {print $2}' "$SESSION_YML" 2>/dev/null)
if [ -z "$SESSION_CODE" ]; then
    echo "Error: Could not read session code from $SESSION_YML" >&2
    exit 1
fi

# Create CSV if needed
if [ ! -f "$CSV_FILE" ]; then
    if ! echo "exercise_id,exercise_uuid,turn_id,user_uuid,start_time,stop_time,duration_seconds" > "$CSV_FILE"; then
        echo "Error: Could not create $CSV_FILE" >&2
        exit 1
    fi
fi

# Determine next exercise ID
LAST_EX_ID=$(tail -n 1 "$CSV_FILE" | cut -d, -f1)

if [ "$LAST_EX_ID" = "exercise_id" ] || [ -z "$LAST_EX_ID" ]; then
    EX_NUM=1
elif LAST_EX_ID=$(normalize_id "$LAST_EX_ID"); then
    # 10# forces decimal so 08/09 are not read as octal
    EX_NUM=$((10#$LAST_EX_ID + 1))
else
    echo "Error: Last row of $CSV_FILE has an invalid exercise_id." >&2
    exit 1
fi

EXERCISE_ID=$(printf "%02d" "$EX_NUM")

SUBJECTS_CSV="$SESSION_DIR/subjects.csv"

# Ask for TURN_ID with numeric validation and existence check
clear
while true; do
    TURN_INPUT=$(gum input --prompt "Turn ID (numbers only, e.g., 1): " --placeholder "1")

    # Parse as a decimal number and format with two digits (e.g. 1 -> 01, 08 -> 08)
    if ! TURN_ID=$(normalize_id "$TURN_INPUT"); then
        gum style --foreground 196 "Invalid input. Turn ID must be a positive number." >&2
        gum confirm "Retry?" || exit 1
        clear
        continue
    fi

    # Check if the TURN_ID exists in subjects.csv
    if [ ! -f "$SUBJECTS_CSV" ]; then
        gum style --foreground 196 "No participants registered. Please register participants first." >&2
        exit 1
    fi

    if [ -n "$(csv_field_by_key "$SUBJECTS_CSV" "$TURN_ID" 1)" ]; then
        # Turn ID found, get user_uuid from subjects.csv
        USER_UUID=$(csv_field_by_key "$SUBJECTS_CSV" "$TURN_ID" 3)
        if [ -z "$USER_UUID" ]; then
            gum style --foreground 196 "Error: Could not find user_uuid for Turn ID $TURN_ID" >&2
            exit 1
        fi
        break
    fi

    gum style --foreground 196 "Turn ID $TURN_ID not found. Please register this participant first or try another ID." >&2
    gum confirm "Retry?" || exit 1
    clear
done

# Ask whether to record video if not specified via CLI flags
if [ -z "$RECORD_VIDEO" ]; then
    if gum confirm "Record video for Turn ID $TURN_ID?"; then
        RECORD_VIDEO="yes"
    else
        RECORD_VIDEO="no"
    fi
fi

RECORDING_ACTIVE=0
RECORDING_OK=0
ABORTED=0
printf '%s\n' "$EXERCISE_ID" > "$ACTIVE_EXERCISE_FILE"

cleanup() {
    stty echo 2>/dev/null || true
    if [ "$RECORDING_ACTIVE" -eq 1 ] && [ -x "$REC_SCRIPT" ]; then
        # rec.sh stop exits non-zero if ffmpeg died or the file is unusable.
        # On abort the video is renamed so this exercise ID can be reused.
        if [ "$ABORTED" -eq 1 ]; then
            "$REC_SCRIPT" stop --aborted
        elif "$REC_SCRIPT" stop; then
            RECORDING_OK=1
        fi
        RECORDING_ACTIVE=0
    fi
    rm -f "$ACTIVE_EXERCISE_FILE"
}

trap 'ABORTED=1; cleanup; exit 130' INT TERM

if [ "$RECORD_VIDEO" = "yes" ]; then
    if [ ! -x "$REC_SCRIPT" ]; then
        gum style --foreground 196 "Recording script not found or not executable: $REC_SCRIPT" >&2
        gum confirm "Continue exercise without video?" || { cleanup; exit 1; }
    elif "$REC_SCRIPT" start "$EXERCISE_ID"; then
        RECORDING_ACTIVE=1
    else
        gum style --foreground 196 "Failed to start video recording." >&2
        gum confirm "Continue exercise without video?" || { cleanup; exit 1; }
    fi
fi

clear
gum style --bold "Exercise $EXERCISE_ID Started for Turn ID: $TURN_ID"
if [ "$RECORDING_ACTIVE" -eq 1 ]; then
    gum style --foreground 196 --bold "● REC: Video recording active (${SESSION_CODE}_${EXERCISE_ID}.mp4)"
fi
echo "Press 'q' to stop the timer."
echo

# Record start time (ISO 8601 format)
START_EPOCH=$(date +%s)
START_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

stty -echo
# Stopwatch loop running until 'q' is pressed
while true; do
    CURRENT_EPOCH=$(date +%s)
    ELAPSED=$((CURRENT_EPOCH - START_EPOCH))
    
    HOURS=$((ELAPSED / 3600))
    MINUTES=$(( (ELAPSED % 3600) / 60 ))
    SECONDS=$((ELAPSED % 60))

    # Print live timer overwriting the same line
    printf "\r⏱️  Elapsed Time: %02d:%02d:%02d" "$HOURS" "$MINUTES" "$SECONDS"

    # Non-blocking check for 'q' key press
    read -t 1 -n 1 key
    if [ "$key" = "q" ] || [ "$key" = "Q" ]; then
        echo
        break
    fi
done
stty echo

# Record stop time immediately before stopping ffmpeg
STOP_EPOCH=$(date +%s)
STOP_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
DURATION=$((STOP_EPOCH - START_EPOCH))

VIDEO_RECORDED=$RECORDING_ACTIVE
cleanup

# Generate exercise_uuid with session code as prefix
EXERCISE_UUID="${SESSION_CODE}_$(printf '%02d' "$EX_NUM")"

# Append to exercises CSV. The timing record is always kept, even if the
# video recording failed (the failure is reported below and in the ffmpeg log).
ROW=$(printf '%s,%s,%s,%s,%s,%s,%s' \
    "$EXERCISE_ID" \
    "$EXERCISE_UUID" \
    "$TURN_ID" \
    "$USER_UUID" \
    "$START_TIME" \
    "$STOP_TIME" \
    "$DURATION")
if ! printf '%s\n' "$ROW" >> "$CSV_FILE"; then
    echo >&2
    gum style --foreground 196 --bold "ERROR: Could not write to $CSV_FILE" >&2
    echo "Record this row manually:" >&2
    echo "$ROW" >&2
    exit 1
fi

if [ "$VIDEO_RECORDED" -eq 1 ] && [ "$RECORDING_OK" -ne 1 ]; then
    # Keep the screen so the rec.sh error stays visible
    echo
else
    clear
    echo
fi
gum style --foreground 46 --bold "Exercise $EXERCISE_ID saved successfully! Duration: ${DURATION}s"
if [ "$VIDEO_RECORDED" -eq 1 ]; then
    if [ "$RECORDING_OK" -eq 1 ]; then
        gum style --foreground 46 "Video recording saved (${SESSION_CODE}_${EXERCISE_ID}.mp4)."
    else
        gum style --foreground 196 --bold "WARNING: Video recording for exercise $EXERCISE_ID FAILED (${SESSION_CODE}_${EXERCISE_ID}.mp4)."
        gum style --foreground 196 "The timing record was saved. See the .ffmpeg.log next to the video for details."
        exit 2
    fi
fi
