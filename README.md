# EXSESS - Experimentation Season Control System

A collection of shell scripts for managing secure scientific experiments within an encrypted VeraCrypt volume. EXSESS controls experimentation sessions, registers participants, and records precise temporal markers that are used to label and synchronize experimental data (video recordings and sensor readings).

## Project Structure

### Outside VeraCrypt Volume (Unencrypted)
```
exsess/
├── extra/
│   └── vc.sh       # Volume mount/unmount script (stays OUTSIDE volume)
└── README.md       # This file
```

### Inside VeraCrypt Volume (Encrypted)
```
exsess/ (mounted at ~/mnt/vera)
├── scripts/
│   ├── ses.sh      # Session management (open, close, status)
│   ├── new.sh      # Register new participant (interactive form)
│   ├── ex.sh       # Exercise timer and temporal logging
│   ├── rec.sh      # Webcam & audio video recording
│   ├── lib.sh      # Shared helpers (ID parsing, validation), sourced by other scripts
│   └── migrate.sh  # Migrate existing data to include user_uuid
├── tests/
│   └── run.sh      # Test suite (synthetic data, fake gum/ffmpeg)
└── data/
    ├── users.csv    # Global persistent user UUID mapping
    ├── sessions.csv # Registry mapping session code to session path and creation date
    └── sessions/
        └── A1B2C3/  # Session directory named by SESSION_CODE
            ├── session.yml
            ├── subjects.csv
            └── exercises.csv
```

## Encrypted Storage Architecture

**All experimental scripts and data are stored within an encrypted VeraCrypt volume** for secure handling of sensitive experimental records and sensor data. The volume must be mounted before accessing the scripts.

**Key Points:**
- `extra/vc.sh` lives **outside** the volume and serves as the access mechanism
- `scripts/` and `data/` folders live **inside** the encrypted volume
- Mount the volume using `extra/vc.sh` before running any experiments
- Unmount when finished to re-encrypt all data

**Configuration in `extra/vc.sh`:**
```bash
VOLUME="$HOME/subes.hc"        # Path to VeraCrypt container file
MAPPER="vc"                     # Device mapper name
MOUNTPOINT="$HOME/mnt/vera"    # Where volume mounts
```

Customize these paths in `extra/vc.sh` to match your environment.

## Prerequisites

- **VeraCrypt** - Encryption software for creating/mounting volumes
- **cryptsetup** - Command-line tool for managing encrypted volumes (used by `vc.sh`)
- `gum` - Terminal UI/UX library for interactive prompts (used by `new.sh` and `ex.sh`)
- `uuidgen` - UUID generation utility (used by `ses.sh`, `new.sh`, and `user.sh`)
- Standard shell utilities: `date`, `awk`, `grep`, `tr`
- **sudo** access - Required for mounting/unmounting encrypted volumes

### Installation

**VeraCrypt & cryptsetup:**
- **Ubuntu/Debian**: `sudo apt-get install veracrypt cryptsetup`
- **macOS**: `brew install veracrypt`
- **Other**: See [VeraCrypt documentation](https://www.veracrypt.fr/)

Install `gum`:
- **Ubuntu/Debian**: `sudo apt-get install gum`
- **macOS**: `brew install gum`
- **Other**: See [charm.sh/gum](https://github.com/charmbracelet/gum)

## Scripts

### `extra/vc.sh` - VeraCrypt Volume Management

**Location:** Outside the VeraCrypt volume (stays unencrypted for access control)

Mounts and unmounts the encrypted VeraCrypt volume containing all experimental scripts and data.

**Usage:**
```bash
./extra/vc.sh {mount|umount|status}
```

**Configuration (edit `extra/vc.sh` to customize):**
```bash
VOLUME="$HOME/subes.hc"        # VeraCrypt container file path
MAPPER="vc"                     # Device mapper identifier
MOUNTPOINT="$HOME/mnt/vera"    # Mount location
```

**Commands:**

- **`mount`** - Mount the VeraCrypt volume
  - Prompts for passphrase (interactive)
  - Makes scripts and data accessible at `$MOUNTPOINT`
  - Requires sudo access

- **`umount`** - Safely unmount the VeraCrypt volume
  - Closes all file handles
  - Re-encrypts all data at rest
  - Requires sudo access

- **`status`** - Check if volume is currently mounted
  - Shows mount point and disk usage if mounted
  - Shows "Not mounted" if volume is closed

**Security Workflow:**
```bash
# Start session
./extra/vc.sh mount
# ... run experiments using scripts inside volume ...
# End session
./extra/vc.sh umount
```

**Security Note:** 
- Always unmount the volume when finished to ensure experimental data remains encrypted
- Keep `extra/vc.sh` secure—it's the key to accessing sensitive experimental data
- The script requires `sudo` for cryptographic operations

### `ses.sh` - Session Management

Manages experiment sessions with hierarchical directory structure and metadata.

**Usage:**
```bash
./scripts/ses.sh {open|close|status|path}
```

**Commands:**

- **`open`** - Create a new session
  - Generates a session directory: `data/sessions/SESSION_CODE/`
  - Creates `session.yml` with:
    - Unique UUID (time-based v7)
    - 6-character alphanumeric code
    - Creation timestamp
    - Placeholder fields for description and location
  - Stores session path in `.session` file (active session marker)

- **`close`** - Close the current session
  - Exports `exercises.csv` to `data/` as `YYMMDD_CODE.exercises.csv`
  - Removes `.session` marker file
  - If the export fails (e.g. disk full, permissions), the session is **not** closed: `.session` is kept so you can fix the problem and run `close` again

- **`status`** - Display current session information
  - Shows session directory, ID, code, creation time, description, and location

- **`path`** - Print the current session directory path
  - Useful for scripting and automation

### `new.sh` - Interactive Participant Registration

Comprehensive participant registration with form-based input using `gum`. Registers experimental subjects with demographic and consent information.

**Usage:**
```bash
./scripts/new.sh
```

**Collected Data:**
- **DNI** - National ID (required, letters and digits only, e.g. `12345678Z`; spaces, commas, hyphens and symbols are rejected)
- **Age** - Years (numeric, optional)
- **Height** - Centimeters (numeric, optional)
- **Weight** - Kilograms (numeric, optional)
- **Gender** - Choice: Male, Female, Other
- **Main Hand** - Choice: Right, Left
- **Share Data** - Consent: Yes, No

**Output:**
- Appends record to `session_dir/subjects.csv`
- Displays assigned Turn ID (formatted as 2 digits, e.g., "01", "02")
- Generates time-based UUID v7 for record identification
- Returning participants are matched by exact DNI in `data/users.csv` and keep their `user_uuid`
- If any file cannot be written, the participant is reported as **not registered**

### `user.sh` - Quick User Registration

Lightweight participant registration using simple `read` input (no `gum` dependency).

**Usage:**
```bash
./scripts/user.sh
```

**Collected Data:**
- User ID (required)
- Age (years, optional)
- Weight (kg, optional)
- Height (cm, optional)
- Gender (optional)
- Main Hand (optional)

**Output:**
- Appends record to `session_dir/subjects.csv`
- Displays assigned Turn ID
- Generates time-based UUID v7 for record identification

### `ex.sh` - Exercise/Task Timer & Temporal Logging

Records the precise start and stop times when each participant performs their assigned experimental task. This temporal data is critical for synchronizing with video recordings and sensor data collected during the experiment.

**Usage:**
```bash
./scripts/ex.sh [--rec | --no-rec]
```

**Options:**
- `-r`, `--rec`: Automatically start and stop webcam/audio recording via `rec.sh` without prompting
- `--no-rec`: Skip video recording without prompting
- `-h`, `--help`: Show help message

**Interactive Flow:**
1. Prompts for Turn ID (numeric input only; `8`, `08` and `008` all mean turn 08)
2. Asks whether to record video automatically (unless `--rec` or `--no-rec` is passed)
3. Starts `rec.sh` (if enabled) and displays live timer (`HH:MM:SS` format)
4. Press 'q' or 'Q' to stop the timer (and cleanly finalize video recording)
5. Automatically records elapsed time with ISO 8601 timestamps

**Output:**
- Appends record to `session_dir/exercises.csv` with:
  - `exercise_id` - Auto-incrementing (01, 02, 03...), identifies the exercise
  - `exercise_uuid` - `SESSION_CODE_EXERCISE_ID` (e.g. `A1B2C3_01`), same name as the video file
  - `turn_id` - Participant who performed the exercise (from `subjects.csv`)
  - `user_uuid` - Persistent participant UUID
  - `start_time` - ISO 8601 timestamp (UTC) — when participant began task
  - `stop_time` - ISO 8601 timestamp (UTC) — when participant finished task
  - `duration_seconds` - Elapsed time in seconds

**Exit codes:** `0` success, `1` error (no row written, or the row could not be written — it is then printed so you can add it by hand), `2` timing row saved but the **video recording failed** (a red warning is shown).

**Video failures:** If ffmpeg stops during the exercise (camera unplugged, disk full, ...) or the file is missing or unreadable, the exercise timing is still saved to `exercises.csv` and a warning is shown. `exercises.csv` has no column for recording status, so the CSV format stays the same for existing tools. To check whether an exercise has a video, look for `SESSION_CODE_EXERCISE_ID.mp4`, and read the `.ffmpeg.log` next to it for details.

**Data Labeling:** Use `start_time`, `stop_time`, and `user_uuid` to label corresponding video frames and sensor readings collected during the participant's performance.

**Key Feature:** Each exercise record includes `user_uuid`, making `exercises.csv` self-contained for external video/IMU labeling tools without needing to reference other files.

> **`turn_id` vs `exercise_id`:** `turn_id` identifies a **participant** within a session (assigned by `new.sh`/`user.sh`). `exercise_id` identifies an **exercise** (one timed run of `ex.sh`). A participant can perform several exercises, so video recordings are named by `exercise_id`, never by `turn_id`.

### `rec.sh` - Webcam & Audio Recording

Records webcam video and microphone audio with `ffmpeg`. Normally started and stopped automatically by `ex.sh`, but can be used standalone.

**Usage:**
```bash
./scripts/rec.sh start [exercise_id]   # Start recording for an exercise (e.g. 1 or 01)
./scripts/rec.sh stop                  # Stop and cleanly finalize the MP4
./scripts/rec.sh status                # Show recording status
```

If `exercise_id` is omitted, `rec.sh` reads it from `.active_exercise` (written by `ex.sh` while an exercise is running).

**Safety checks:**
- `start` refuses to overwrite an existing recording and exits with an error. Move or rename the old file first.
- `stop` exits non-zero and prints `Recording FAILED` if ffmpeg stopped on its own during the recording, had to be force-killed, or left a missing, empty or unreadable file (checked with `ffprobe`).
- `status` exits non-zero if the recording process died; run `stop` to check the result and clean up.
- Nothing is deleted. If ffmpeg fails at startup, any partial file is renamed to `*.failed-<time>.mp4`. If an exercise is cancelled (Ctrl-C in `ex.sh`), the video is renamed to `*.aborted-<time>.mp4`. Either way the exercise ID can be recorded again.

**Output:**
- `$OUTPUT_DIR/SESSION_CODE/SESSION_CODE_EXERCISE_ID.mp4` (e.g. `~/Videos/exsess/A1B2C3/A1B2C3_01.mp4`)
- `SESSION_CODE_EXERCISE_ID.ffmpeg.log` alongside it
- The file name matches the `exercise_uuid` column in `exercises.csv`

**Environment Variables (optional):** `OUTPUT_DIR` (default `~/Videos/exsess`), `VIDEO_DEV` (default `/dev/video1`), `VIDEO_SIZE` (default `1920x1080`), `FRAMERATE` (default `60`), `INPUT_FORMAT` (default `mjpeg`), `AUDIO_SOURCE` (`pulse`, `alsa` or `none`), `AUDIO_DEV` (default `default`).

### `migrate.sh` - Data Migration Tool

Migrates existing session data to include persistent user UUIDs. Use this when upgrading from earlier versions without user UUID support.

**Usage:**
```bash
./scripts/migrate.sh
```

**What it does:**
1. Checks the header of every `subjects.csv` and `exercises.csv` first. Only these schemas are supported:
   - `subjects.csv`: `turn_id,record_uuid,user_id,age,weight,height,gender,main_hand,share` (legacy, migrated) or the current schema (skipped)
   - `exercises.csv`: `exercise_id,turn_id,start_time,stop_time,duration_seconds` (legacy, migrated) or the current schema (skipped)
   - Any other header aborts the migration **before any file is modified**
2. Creates `data/users.csv` if it doesn't exist
3. Finds all existing `subjects.csv` files in session directories
4. For each file with the legacy schema:
   - Generates persistent UUID for each unique user_id
   - Adds `user_uuid` column to subjects.csv
   - Updates data/users.csv with user registry
   - Creates backup as `subjects.csv.backup`
5. Reuses existing UUIDs if user registered in multiple sessions

**Output:**
- Updated subjects.csv files with new `user_uuid` column
- Populated data/users.csv with all participants
- Backup files for safety

**When to use:**
- After upgrading EXSESS with user_uuid feature
- Before exporting exercises.csv for video/IMU labeling
- One-time operation (safe to run multiple times)

## Data Files

### Global User Registry (`data/users.csv`)
```
user_id,user_uuid,first_registration,last_registration
12345678Z,<UUID v7>,2026-11-23T10:05:30Z,2026-11-23T15:30:00Z
87654321A,<UUID v7>,2026-11-20T14:22:15Z,2026-11-23T11:30:00Z
```

**Purpose:** Persistent user identification across all sessions
- `user_id`: Participant's identifier (repeats across sessions)
- `user_uuid`: Stable UUID (never changes, enables ML tracking)
- `first_registration`: When participant first joined study
- `last_registration`: Most recent session timestamp

### Session Metadata (`session.yml`)
```yaml
id: <UUID v7>
code: <6-character alphanumeric>
created: <ISO 8601 timestamp>
description: ""
location: ""
```

### Subjects Data (`subjects.csv`)
```
turn_id,record_uuid,user_uuid,user_id,age,weight,height,gender,main_hand,share
01,<record_uuid>,<user_uuid>,12345678Z,27,75,175,Male,Right,Yes
```

**Fields:**
- `turn_id`: Session-specific participant ID
- `record_uuid`: Unique session recording identifier
- `user_uuid`: Persistent participant UUID (same across sessions)
- `user_id`: User's identifier (DNI)
- Remaining fields: Session-specific demographics (can change)

### Exercises Data (`exercises.csv`)
```
exercise_id,exercise_uuid,turn_id,user_uuid,start_time,stop_time,duration_seconds
01,A1B2C3_01,01,<user_uuid>,2026-11-23T10:05:30Z,2026-11-23T10:06:45Z,75
02,A1B2C3_02,01,<user_uuid>,2026-11-23T10:07:10Z,2026-11-23T10:08:00Z,50
03,A1B2C3_03,02,<different_user_uuid>,2026-11-23T10:08:00Z,2026-11-23T10:09:30Z,90
```

**Purpose:** Self-contained temporal labeling for external tools
- `exercise_id`: Session-specific exercise sequence (one per `ex.sh` run)
- `exercise_uuid`: `SESSION_CODE_EXERCISE_ID`; also the video file name (`A1B2C3_01.mp4`)
- `turn_id`: Participant who performed the exercise; links to demographics in subjects.csv
- `user_uuid`: Persistent participant ID for multi-session correlation
- `start_time`, `stop_time`: Exact temporal bounds for video/IMU extraction
- `duration_seconds`: Total elapsed time

## Workflow Example

1. **Mount the VeraCrypt volume (from project root):**
   ```bash
   ./extra/vc.sh mount
   ```
   Volume decrypts and mounts at `~/mnt/vera`
   Scripts and data are now accessible

2. **Navigate to mounted volume and start an experiment session:**
   ```bash
   cd ~/mnt/vera
   ./scripts/ses.sh open
   ```
   Output: `data/sessions/A1B2C3` with code `A1B2C3`

3. **Register first participant:**
   ```bash
   ./scripts/new.sh
   ```
   Participant assigned Turn ID: `01`

4. **Start recording video and sensor data**
   - Begin collecting video footage and sensor readings
   - Note that `ex.sh` will log precise timestamps

5. **Record participant's task execution:**
   ```bash
   ./scripts/ex.sh
   ```
   Enter Turn ID: `01`, press 'q' when task completes
   - Logs: `start_time=2026-11-23T10:05:30Z`, `stop_time=2026-11-23T10:06:45Z`

6. **Use timestamps to label data**
   - Frame extraction: Extract video frames from 10:05:30 to 10:06:45 UTC
   - Sensor sync: Isolate sensor data within the same time window
   - Annotation: Tag extracted data with participant Turn ID and Exercise ID

7. **Register additional participants and repeat steps 3-6**

8. **Check session summary:**
   ```bash
   ./scripts/ses.sh status
   ```

9. **Close the experiment session:**
   ```bash
   ./scripts/ses.sh close
   ```
   Exercises exported to: `data/261123_A1B2C3.exercises.csv`

10. **Unmount the VeraCrypt volume (from project root):**
    ```bash
    ./extra/vc.sh umount
    ```
    Data is now encrypted and secure.

## Directory Structure Created

```
data/
├── users.csv
├── sessions.csv
├── sessions/
│   └── A1B2C3/
│       ├── session.yml
│       ├── subjects.csv
│       └── exercises.csv
└── 261123_A1B2C3.exercises.csv  (exported after close)
```

## Notes

- **VeraCrypt Security:** Always mount before use and unmount when finished
- A `.session` file tracks the currently active experiment session
- Scripts prevent overlapping sessions (can't open while one is active)
- All timestamps are in ISO 8601 format (UTC) for precise cross-system synchronization
- Turn IDs and exercise IDs are zero-padded to 2 digits (01, 02, 03...) and always read as decimal (`08` is eight, `010` is ten)
- Exercise IDs auto-increment per session
- UUID v7 enables natural time-based sorting of records
- **User UUID Persistence:** `user_uuid` remains constant across sessions for multi-session ML training
- **Self-Contained Exports:** `exercises.csv` includes `user_uuid` for direct external labeling tools
- **Temporal Precision:** Timestamps recorded by `ex.sh` are the reference points for labeling video frames and sensor data
- **Data Integrity:** Store the exported CSV files (`*.exercises.csv`, `subjects.csv`) with your video/sensor recordings for complete traceability
- **Participant Tracking:** Returning participants reuse their existing `user_uuid`, automatically tracked via `data/users.csv`

## Troubleshooting

| Issue | Solution |
|-------|----------|
| "No active session" | Run `./scripts/ses.sh open` first |
| Session already active | Run `./scripts/ses.sh close` to close the current session |
| `gum: command not found` | Install gum (see Prerequisites) or use `user.sh` instead of `new.sh` |
| `uuidgen: command not found` | Install uuid-runtime (Ubuntu/Debian) or uuid package for your OS |
| `cryptsetup: command not found` | Install cryptsetup (see Prerequisites) |
| "Permission denied" when mounting | Ensure you have sudo access; `extra/vc.sh` requires root privileges |
| Volume already mounted | Run `./extra/vc.sh umount` first, then try again |
| `rec.sh`: "Recording already exists" | A video for that exercise is already there. Move or rename it, then start again |
| `ex.sh` warns "Video recording ... FAILED" | Timing was saved. Check the `.ffmpeg.log` next to the video, the camera connection and free disk space |
| `ses.sh close`: "Session NOT closed" | The exercises export failed. Fix the error shown (disk space, permissions) and run `close` again |
| Timer not responding to 'q' | Ensure terminal is in proper state; use Ctrl+C as backup |
| "Device or resource busy" on unmount | Close all file handles: `lsof +D ~/mnt/vera` to find open files |

## Tests

```bash
./tests/run.sh
```

Runs in a temporary directory using synthetic data and fake `gum`, `ffmpeg` and `ffprobe`, so no camera or real participant data is needed. Covers padded turn/exercise IDs, overwrite protection, recording failures, write failures, participant ID validation and migration.

## License

[Add your license here]

## Author

[Add author information here]
