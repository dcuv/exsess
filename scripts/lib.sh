# Shared helpers for EXSESS scripts. Source this file; do not execute it.

# normalize_id VALUE
# Parse VALUE as a decimal ID (e.g. 8, 08, 008) and print it zero-padded to two
# digits. Leading zeros are stripped first so printf does not read the value as
# octal (where 08 and 09 are invalid and 010 means 8).
# Returns non-zero, printing nothing, for empty, non-numeric, zero or absurdly
# long input.
normalize_id() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
    esac
    _n=$(printf '%s' "$1" | sed 's/^0*//')
    [ -n "$_n" ] || return 1
    [ ${#_n} -le 6 ] || return 1
    printf '%02d' "$_n"
}

# is_valid_user_id VALUE
# Participant identifiers (DNI/NIE) may only contain letters and digits, so
# they can be stored in CSV without quoting and compared literally.
is_valid_user_id() {
    case "$1" in
        ''|*[!A-Za-z0-9]*) return 1 ;;
    esac
    return 0
}

# csv_field_by_key FILE KEY FIELD
# Print column FIELD of the first row of FILE whose first column equals KEY
# exactly (literal string comparison: no regular expressions, and "0123" does
# not match "123"). Skips the header.
csv_field_by_key() {
    awk -F, -v key="$2" -v field="$3" \
        'NR > 1 && ($1 "") == (key "") { print $field; exit }' "$1"
}
