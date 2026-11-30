#!/bin/sh

. "$(dirname "$0")/lib.sh"

SESSION_FILE=".session"
# PID_FILE holds the ffmpeg PID on line 1 and the output file path on line 2
PID_FILE=".rec.pid"
ACTIVE_EXERCISE_FILE=".active_exercise"

# Default output directory for video captures
OUTPUT_DIR="${OUTPUT_DIR:-$HOME/Videos/exsess}"

# Default camera configuration (can be overridden via environment variables)
# e.g.: VIDEO_DEV=/dev/video1 VIDEO_SIZE=1920x1080 ./scripts/rec.sh start 01
VIDEO_DEV="${VIDEO_DEV:-/dev/video1}"
VIDEO_SIZE="${VIDEO_SIZE:-1920x1080}"
FRAMERATE="${FRAMERATE:-60}"
INPUT_FORMAT="${INPUT_FORMAT:-mjpeg}"

# Audio configuration
# AUDIO_SOURCE: pulse (default for GNOME/PipeWire), alsa, or none
AUDIO_SOURCE="${AUDIO_SOURCE:-pulse}"
# AUDIO_DEV: "default" for Pulse/PipeWire default mic, or ALSA device (e.g. "hw:Camera,0" or "hw:2,0")
AUDIO_DEV="${AUDIO_DEV:-default}"

usage() {
    echo "Usage: $0 {start [exercise_id]|stop|status}"
    echo ""
    echo "Commands:"
    echo "  start [exercise_id]  Start recording for a given Exercise ID (e.g. 01 or 1)."
    echo "                       If exercise_id is omitted, checks $ACTIVE_EXERCISE_FILE."
    echo "  stop                 Stop current recording and flush MP4 cleanly."
    echo "                       Exits non-zero if the recording failed."
    echo "  stop --aborted       Stop and rename the video to *.aborted-<time>.mp4"
    echo "                       (used by ex.sh when an exercise is cancelled)."
    echo "  status               Show recording status and details."
    echo ""
    echo "Environment Variables (optional overrides):"
    echo "  OUTPUT_DIR       Destination directory (default: ~/Videos/exsess)"
    echo "  VIDEO_DEV        Camera device node (default: /dev/video1)"
    echo "  VIDEO_SIZE       Capture resolution (default: 1920x1080)"
    echo "  FRAMERATE        Capture framerate (default: 60)"
    echo "  INPUT_FORMAT     Camera input format (default: mjpeg)"
    echo "  AUDIO_SOURCE     Audio system: 'pulse' (default), 'alsa', or 'none'"
    echo "  AUDIO_DEV        Audio device name (default: 'default', or e.g. 'hw:Camera,0')"
    exit 1
}

check_session() {
    if [ ! -f "$SESSION_FILE" ]; then
        echo "Error: No active session found. Please run './scripts/ses.sh open' first." >&2
        exit 1
    fi

    SESSION_DIR=$(cat "$SESSION_FILE")
    if [ ! -d "$SESSION_DIR" ]; then
        echo "Error: Session directory does not exist: $SESSION_DIR" >&2
        exit 1
    fi

    SESSION_YML="$SESSION_DIR/session.yml"
    if [ ! -f "$SESSION_YML" ]; then
        echo "Error: session.yml not found in $SESSION_DIR" >&2
        exit 1
    fi

    SESSION_CODE=$(awk -F': ' '/^code:/ {print $2}' "$SESSION_YML")
    if [ -z "$SESSION_CODE" ]; then
        echo "Error: Could not extract session code from $SESSION_YML" >&2
        exit 1
    fi
}

start_recording() {
    check_session

    # Check if already recording
    if [ -f "$PID_FILE" ]; then
        PID=$(head -n 1 "$PID_FILE")
        if kill -0 "$PID" 2>/dev/null; then
            echo "Already recording (PID: $PID). Run '$0 stop' first."
            exit 1
        else
            # Stale PID file
            rm -f "$PID_FILE"
        fi
    fi

    # Determine EXERCISE_ID:
    # 1. First argument to start
    # 2. Or fallback to .active_exercise file
    EXERCISE_INPUT="$1"
    if [ -z "$EXERCISE_INPUT" ] && [ -f "$ACTIVE_EXERCISE_FILE" ]; then
        EXERCISE_INPUT=$(cat "$ACTIVE_EXERCISE_FILE")
    fi

    if [ -z "$EXERCISE_INPUT" ]; then
        echo "Error: Exercise ID is required."
        echo "Usage: $0 start <exercise_id>"
        exit 1
    fi

    # Validate as decimal and format to 2 digits (e.g. 1 -> 01, 08 -> 08)
    if ! EXERCISE_ID=$(normalize_id "$EXERCISE_INPUT"); then
        echo "Error: Exercise ID must be a positive number (e.g. 1, 01)." >&2
        exit 1
    fi

    # Check video device
    if [ ! -e "$VIDEO_DEV" ]; then
        echo "Error: Video device '$VIDEO_DEV' not found." >&2
        exit 1
    fi

    # Ensure session-specific output directory exists
    SESSION_OUTPUT_DIR="$OUTPUT_DIR/$SESSION_CODE"
    if ! mkdir -p "$SESSION_OUTPUT_DIR"; then
        echo "Error: Could not create output directory: $SESSION_OUTPUT_DIR" >&2
        exit 1
    fi

    OUTPUT_FILE="$SESSION_OUTPUT_DIR/${SESSION_CODE}_${EXERCISE_ID}.mp4"
    LOG_FILE="$SESSION_OUTPUT_DIR/${SESSION_CODE}_${EXERCISE_ID}.ffmpeg.log"

    # Never overwrite an existing recording
    if [ -e "$OUTPUT_FILE" ]; then
        echo "Error: Recording already exists: $OUTPUT_FILE" >&2
        echo "Refusing to overwrite it. Move or rename it first." >&2
        exit 1
    fi

    echo "Starting recording:"
    echo "  Session Code: $SESSION_CODE"
    echo "  Exercise ID:  $EXERCISE_ID"
    echo "  Video:        $VIDEO_DEV ($VIDEO_SIZE @ ${FRAMERATE}fps, $INPUT_FORMAT)"
    if [ "$AUDIO_SOURCE" = "none" ]; then
        echo "  Audio:        Disabled"
    else
        echo "  Audio:        $AUDIO_SOURCE ($AUDIO_DEV)"
    fi
    echo "  Output:       $OUTPUT_FILE"

    # Assemble ffmpeg arguments
    # Video input
    FFMPEG_ARGS="-f v4l2 -input_format $INPUT_FORMAT -framerate $FRAMERATE -video_size $VIDEO_SIZE -i $VIDEO_DEV"

    # Audio input (if enabled)
    if [ "$AUDIO_SOURCE" = "pulse" ]; then
        FFMPEG_ARGS="$FFMPEG_ARGS -f pulse -i $AUDIO_DEV"
        AUDIO_ENCODE="-c:a aac -b:a 192k"
    elif [ "$AUDIO_SOURCE" = "alsa" ]; then
        FFMPEG_ARGS="$FFMPEG_ARGS -f alsa -i $AUDIO_DEV"
        AUDIO_ENCODE="-c:a aac -b:a 192k"
    else
        AUDIO_ENCODE=""
    fi

    # Run ffmpeg in background
    # -nostdin: prevents ffmpeg from grabbing terminal stdin
    # -c:v libx264 -preset ultrafast -crf 23: fast, low-overhead x264 video compression
    # -c:a aac: standard AAC audio stream
    # -n: never overwrite the output file (second guard after the check above;
    # note ffmpeg then exits immediately, which the startup check reports)
    ffmpeg -nostdin -n \
        $FFMPEG_ARGS \
        -c:v libx264 -preset ultrafast -crf 23 \
        $AUDIO_ENCODE \
        "$OUTPUT_FILE" > "$LOG_FILE" 2>&1 &

    REC_PID=$!
    if ! printf '%s\n%s\n' "$REC_PID" "$OUTPUT_FILE" > "$PID_FILE"; then
        echo "Error: Could not write $PID_FILE. Stopping ffmpeg." >&2
        kill -INT "$REC_PID" 2>/dev/null
        exit 1
    fi

    # Give ffmpeg a brief moment to check if it immediately failed (e.g. format unsupported or audio busy)
    sleep 0.5
    if ! kill -0 "$REC_PID" 2>/dev/null; then
        echo "Error: ffmpeg failed to start. Check log:" >&2
        cat "$LOG_FILE" >&2
        rm -f "$PID_FILE"
        # Move any partial output aside (never delete) so a retry is not
        # blocked by "already exists"
        if [ -e "$OUTPUT_FILE" ]; then
            FAILED_FILE="${OUTPUT_FILE%.mp4}.failed-$(date +%Y%m%dT%H%M%S).mp4"
            mv -n "$OUTPUT_FILE" "$FAILED_FILE" && echo "Partial output moved to: $FAILED_FILE" >&2
        fi
        exit 1
    fi

    echo "Recording started successfully (PID: $REC_PID)."
}

stop_recording() {
    ABORTED=0
    [ "$1" = "--aborted" ] && ABORTED=1

    if [ ! -f "$PID_FILE" ]; then
        echo "No recording in progress (no $PID_FILE found)."
        exit 0
    fi

    PID=$(head -n 1 "$PID_FILE")
    OUTPUT_FILE=$(sed -n 2p "$PID_FILE")
    LOG_FILE="${OUTPUT_FILE%.mp4}.ffmpeg.log"
    FAILED=0

    if ! kill -0 "$PID" 2>/dev/null; then
        # ffmpeg exited on its own before we asked it to stop: the recording
        # was interrupted (camera unplugged, device busy, disk full, ...)
        echo "Error: ffmpeg (PID $PID) stopped unexpectedly during recording." >&2
        FAILED=1
    else
        echo "Stopping recording (PID: $PID)..."
        # Send SIGINT (interrupt) so ffmpeg finalizes the MP4 container and audio buffers properly
        kill -INT "$PID" 2>/dev/null

        # Wait up to 10 seconds for clean exit
        WAIT_COUNT=0
        while kill -0 "$PID" 2>/dev/null; do
            sleep 0.5
            WAIT_COUNT=$((WAIT_COUNT + 1))
            if [ "$WAIT_COUNT" -ge 20 ]; then
                echo "Warning: ffmpeg did not stop gracefully within 10s, forcing stop (SIGTERM)..." >&2
                kill -TERM "$PID" 2>/dev/null
                FAILED=1
                break
            fi
        done
    fi

    rm -f "$PID_FILE"

    # Exercise was aborted (no timing row will be written): keep the video
    # under a different name so the exercise ID can be recorded again
    if [ "$ABORTED" -eq 1 ] && [ -n "$OUTPUT_FILE" ]; then
        BASE="${OUTPUT_FILE%.mp4}.aborted-$(date +%Y%m%dT%H%M%S)"
        [ -e "$OUTPUT_FILE" ] && mv -n "$OUTPUT_FILE" "$BASE.mp4" && \
            echo "Aborted recording kept as: $BASE.mp4"
        [ -e "$LOG_FILE" ] && mv -n "$LOG_FILE" "$BASE.ffmpeg.log"
        exit 0
    fi

    # Check the result
    if [ -z "$OUTPUT_FILE" ]; then
        echo "Warning: Output file unknown (old $PID_FILE format); cannot verify recording." >&2
        echo "Recording stopped."
        exit 0
    fi
    if [ ! -s "$OUTPUT_FILE" ]; then
        echo "Error: Recording file is missing or empty: $OUTPUT_FILE" >&2
        FAILED=1
    elif command -v ffprobe >/dev/null 2>&1 && \
         ! ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUTPUT_FILE" >/dev/null 2>&1; then
        echo "Error: Recording file is not a readable video: $OUTPUT_FILE" >&2
        FAILED=1
    fi

    if [ "$FAILED" -ne 0 ]; then
        echo "Recording FAILED. See log: $LOG_FILE" >&2
        exit 1
    fi

    echo "Recording stopped: $OUTPUT_FILE"
}

status_recording() {
    if [ -f "$PID_FILE" ]; then
        PID=$(head -n 1 "$PID_FILE")
        if kill -0 "$PID" 2>/dev/null; then
            echo "Recording is ACTIVE (PID: $PID)."
            OUTPUT_FILE=$(sed -n 2p "$PID_FILE")
            [ -n "$OUTPUT_FILE" ] && echo "Output file: $OUTPUT_FILE"
            if [ -f "$SESSION_FILE" ]; then
                SESSION_DIR=$(cat "$SESSION_FILE")
                echo "Session directory: $SESSION_DIR"
            fi
            exit 0
        fi
        echo "Recording process (PID: $PID) is no longer running."
        echo "Run '$0 stop' to check the result and clean up."
        exit 1
    fi
    echo "No recording in progress."
}

case "$1" in
    start)
        start_recording "$2"
        ;;
    stop)
        stop_recording "$2"
        ;;
    status)
        status_recording
        ;;
    *)
        usage
        ;;
esac
