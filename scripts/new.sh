#!/bin/sh

. "$(dirname "$0")/lib.sh"

SESSION_FILE=".session"

# Ensure an active session exists
if [ ! -f "$SESSION_FILE" ]; then
    echo "No active session."
    exit 1
fi

SESSION_DIR=$(cat "$SESSION_FILE")
CSV_FILE="$SESSION_DIR/subjects.csv"

# Get or create persistent user UUID.
# user_id must already be validated with is_valid_user_id. Matching is literal
# (awk string comparison), never a regular expression.
get_or_create_user_uuid() {
    user_id="$1"
    users_file="data/users.csv"

    # Initialize global users file if needed
    if [ ! -f "$users_file" ]; then
        if ! echo "user_id,user_uuid,first_registration,last_registration" > "$users_file"; then
            echo "Error: Could not create $users_file" >&2
            return 1
        fi
    fi

    timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    existing_uuid=$(csv_field_by_key "$users_file" "$user_id" 2)

    if [ -n "$existing_uuid" ]; then
        # User exists - update last_registration in place (via temp file)
        tmp_file="${users_file}.tmp.$$"
        if ! awk -F, -v OFS=, -v id="$user_id" -v ts="$timestamp" \
                'NR > 1 && ($1 "") == (id "") { $4 = ts } { print }' "$users_file" > "$tmp_file" \
           || ! mv -f "$tmp_file" "$users_file"; then
            rm -f "$tmp_file"
            echo "Error: Could not update $users_file" >&2
            return 1
        fi
        echo "$existing_uuid"
    else
        # New user - create entry
        user_uuid=$(uuidgen --random)
        if [ -z "$user_uuid" ] || \
           ! printf '%s,%s,%s,%s\n' "$user_id" "$user_uuid" "$timestamp" "$timestamp" >> "$users_file"; then
            echo "Error: Could not add user to $users_file" >&2
            return 1
        fi
        echo "$user_uuid"
    fi
}

# Create CSV if needed
if [ ! -f "$CSV_FILE" ]; then
    if ! echo "turn_id,record_uuid,user_uuid,user_id,age,weight,height,gender,main_hand,share" > "$CSV_FILE"; then
        echo "Error: Could not create $CSV_FILE" >&2
        exit 1
    fi
fi

# get_user_id: ask for the DNI until it contains only letters and digits, so
# it can be stored in CSV without quoting and matched literally
get_user_id() {
    while true; do
        value=$(gum input --prompt "DNI: " --placeholder "12345678Z")
        if is_valid_user_id "$value"; then
            printf '%s' "$value"
            return
        fi
        gum style --foreground 196 "Invalid DNI. Use letters and digits only (no spaces, commas or symbols)." >&2
        gum confirm "Retry?" || exit 1
    done
}

get_number() {
    prompt="$1"
    placeholder="$2"

    while true; do
        value=$(gum input --prompt "$prompt" --placeholder "$placeholder")

        [ -z "$value" ] && {
            printf '%s' ""
            return
        }

        printf '%s\n' "$value" | grep -Eq '^[0-9]+(\.[0-9]+)?$' && {
            printf '%s' "$value"
            return
        }

        gum confirm "Invalid number. Retry?" || exit 1
    done
}

clear

gum style --bold "Register Participant"

USER_ID=$(get_user_id) || exit 1
AGE=$(get_number "Age (years): " "27") || exit 1
HEIGHT=$(get_number "Height (cm): " "175") || exit 1
WEIGHT=$(get_number "Weight (kg): " "75") || exit 1

clear
echo "Gender"
GENDER=$(gum choose Male Female Other)

clear
echo "Main hand"
MAIN_HAND=$(gum choose Right Left)

clear
echo "Share anonymous data"
SHARE=$(gum choose Yes No)

RECORD_UUID=$(uuidgen --time-v7)
if ! USER_UUID=$(get_or_create_user_uuid "$USER_ID") || [ -z "$USER_UUID" ]; then
    gum style --foreground 196 --bold "Participant NOT registered." >&2
    exit 1
fi

# Determine next turn ID
LAST_TURN=$(tail -n 1 "$CSV_FILE" | cut -d, -f1)

if [ "$LAST_TURN" = "turn_id" ] || [ -z "$LAST_TURN" ]; then
    TURN_NUM=1
elif LAST_TURN=$(normalize_id "$LAST_TURN"); then
    # expr parses decimal, so 08 + 1 = 9
    TURN_NUM=$(expr "$LAST_TURN" + 1)
else
    echo "Error: Last row of $CSV_FILE has an invalid turn_id." >&2
    exit 1
fi
clear

TURN_ID=$(normalize_id "$TURN_NUM")

# Append participant
printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
    "$TURN_ID" \
    "$RECORD_UUID" \
    "$USER_UUID" \
    "$USER_ID" \
    "$AGE" \
    "$WEIGHT" \
    "$HEIGHT" \
    "$GENDER" \
    "$MAIN_HAND" \
    "$SHARE" \
    >> "$CSV_FILE" || {
    gum style --foreground 196 --bold "ERROR: Could not write to $CSV_FILE. Participant NOT registered." >&2
    exit 1
}

gum style --foreground 46 --bold "Participant registered."

gum style --foreground 214 --bold "Please remember your turn ID: $TURN_ID"
