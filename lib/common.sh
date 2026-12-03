# lib/common.sh: shared helpers for setup.sh and modules. Sourced, not run.

# Text prefixes instead of colors, so messages read the same on every terminal and for every reader.
info() { printf '%s\n' "$*" >&2; }
warn() { printf 'warning: %s\n' "$*" >&2; }
# Exit status meaning "already reported", so on_error doesn't print a second message for it.
# setup.sh turns it back into a plain 1 on the way out.
REPORTED=99

die() {
    printf 'error: %s\n' "$*" >&2
    exit "$REPORTED"
}

# ERR trap handler: errexit alone stops silently, so say where an unexpected failure happened.
on_error() {
    local status=$1 where=$2
    if [[ $status -ne $REPORTED ]]; then
        printf 'stopped: a command failed at %s (exit %s)\n' "$where" "$status" >&2
    fi
    exit "$REPORTED"
}

require_root() {
    if [[ $EUID -ne 0 ]]; then
        die "'$1' changes the system and must run as root (use sudo)"
    fi
}

# The release this was tested on. Another Debian release only gets a warning, so a new stable can be tried.
SUPPORTED_CODENAME="trixie"

require_debian() {
    local id codename
    [[ -r /etc/os-release ]] || die "can't read /etc/os-release, so can't tell if this is Debian"
    # Subshells keep os-release's variables (NAME, ID, ...) out of this shell, where NAME means a config entry.
    id=$(. /etc/os-release && printf '%s' "${ID:-}")
    codename=$(. /etc/os-release && printf '%s' "${VERSION_CODENAME:-}")
    [[ $id == debian ]] || die "this system is '${id:-unknown}', not Debian; refusing to change it"
    if [[ $codename != "$SUPPORTED_CODENAME" ]]; then
        warn "tested on Debian '$SUPPORTED_CODENAME', this is '${codename:-unknown}'"
    fi
}

# Two runs changing the system at once could leave the firewall or packages half-done.
take_lock() {
    local lock_file=${SETUP_LOCK_FILE:-/run/lock/debian-server-setup.lock}
    exec 9>"$lock_file" || die "can't open lock file $lock_file"
    flock -n 9 || die "another setup.sh run is in progress (lock: $lock_file)"
}
