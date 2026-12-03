#!/usr/bin/env bash
# setup.sh: entry point that runs a module's apply, remove or status using the config in config/.
#
# Usage (works from bash, zsh and fish):
#   ./setup.sh list                    list the modules
#   ./setup.sh check                   validate the config files, change nothing
#   ./setup.sh <module> status         read-only report
#   sudo ./setup.sh <module> apply     make the changes
#   sudo ./setup.sh <module> remove    undo them
set -Eeuo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# Overridable so tests can point at throwaway copies instead of the real config and modules.
CONFIG_DIR=${SETUP_CONFIG_DIR:-$ROOT_DIR/config}
MODULES_DIR=${SETUP_MODULES_DIR:-$ROOT_DIR/modules}

# shellcheck source=lib/common.sh
source "$ROOT_DIR/lib/common.sh"
# shellcheck source=lib/config.sh
source "$ROOT_DIR/lib/config.sh"

# -E above passes the ERR trap into functions and subshells, so failures inside modules are reported too.
trap 'on_error "$?" "${BASH_SOURCE[0]}:$LINENO"' ERR
trap 'if [[ $? -eq $REPORTED ]]; then exit 1; fi' EXIT

usage() {
    cat <<'EOF'
setup.sh: set up this Debian server from the bash config files in config/.

  ./setup.sh list                    list the modules
  ./setup.sh check                   validate the config files, change nothing
  ./setup.sh <module> status         read-only report
  sudo ./setup.sh <module> apply     make the changes
  sudo ./setup.sh <module> remove    undo them
EOF
}

module_file() {
    local name=$1
    # The name becomes a path, so only plain names: no "../" tricks.
    [[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "'$name' is not a valid module name"
    [[ -f $MODULES_DIR/$name.sh ]] || die "no module '$name' (see: ./setup.sh list)"
    printf '%s' "$MODULES_DIR/$name.sh"
}

cmd_list() {
    local file desc restore files
    restore=$(shopt -p nullglob || true) # shopt -p exits 1 when the option is off
    shopt -s nullglob
    files=("$MODULES_DIR"/*.sh)
    eval "$restore"
    if (( ${#files[@]} == 0 )); then
        info "no modules yet in $MODULES_DIR"
        return 0
    fi
    for file in "${files[@]}"; do
        # shellcheck source=/dev/null
        desc=$(source "$file" && printf '%s' "${MODULE_DESC:-}")
        printf '%-14s %s\n' "$(basename -- "$file" .sh)" "$desc"
    done
}

cmd_check() {
    config_check_all
    info "config OK: $CONFIG_DIR ($(config_count_entries games.d) game servers, $(config_count_entries services.d) services)"
}

run_module() {
    local name=$1 action=$2 file
    file=$(module_file "$name")
    case $action in
        apply | remove)
            require_root "$action"
            require_debian
            take_lock
            # Check every config file before changing anything, not just the ones this module reads.
            config_check_all
            ;;
        status)
            config_load_server
            config_check_server
            ;;
        *) die "unknown action '$action'; use apply, remove or status" ;;
    esac
    # A subshell keeps each module's functions and variables away from the next run.
    (
        # shellcheck source=/dev/null
        source "$file"
        declare -F "module_$action" >/dev/null || die "module '$name' has no module_$action function"
        "module_$action"
    )
}

main() {
    case ${1:-} in
        "" | -h | --help | help) usage ;;
        list) cmd_list ;;
        check) cmd_check ;;
        *)
            [[ $# -eq 2 ]] || {
                usage >&2
                exit 2
            }
            run_module "$1" "$2"
            ;;
    esac
}

main "$@"
