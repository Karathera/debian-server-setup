# lib/config.sh: find, safety-check, load and validate the bash config files. Sourced, not run.
# Expects CONFIG_DIR to be set and lib/common.sh to be loaded.

# Config files are sourced, so they run as code with the caller's rights (root in real use).
# Refuse any that another user could have written, the same rule ssh applies to its own files.
config_check_path() {
    local path=$1 kind=$2 owner mode me
    me=$(id -un)
    if [[ -L $path ]]; then
        die "$path is a symlink; config files and folders must be real ones"
    fi
    if [[ $kind == dir && ! -d $path ]]; then
        die "$path is not a folder"
    fi
    if [[ $kind == file && ! -f $path ]]; then
        die "$path is not a regular file"
    fi
    read -r owner mode < <(stat -c '%u %a' -- "$path") || die "can't read the owner of $path"
    if [[ $owner != "$EUID" ]]; then
        die "$path is owned by uid $owner, not by $me who is running this; fix: chown $me '$path'"
    fi
    if (( 8#$mode & 8#022 )); then
        die "$path can be written by group or others (mode $mode); fix: chmod go-w '$path'"
    fi
}

config_load_server() {
    local file="$CONFIG_DIR/server.conf"
    [[ -e $CONFIG_DIR ]] || die "no config folder at $CONFIG_DIR; start by copying config.example/ (see README)"
    config_check_path "$CONFIG_DIR" dir
    [[ -e $file ]] || die "missing $file; start from config.example/server.conf"
    config_check_path "$file" file
    # shellcheck source=/dev/null
    source "$file" || die "$file failed to load"
}

config_check_server() {
    local var
    for var in PUBLIC_NIC PRIVATE_NIC; do
        [[ -n ${!var:-} ]] || die "server.conf: $var is not set"
        # Linux interface names are at most 15 characters.
        [[ ${!var} =~ ^[A-Za-z0-9_.:-]{1,15}$ ]] || die "server.conf: $var=\"${!var}\" is not a valid interface name"
    done
    if [[ $PUBLIC_NIC == "$PRIVATE_NIC" ]]; then
        die "server.conf: PUBLIC_NIC and PRIVATE_NIC must be different interfaces"
    fi
}

# Runs CALLBACK FILE once per *.conf file in CONFIG_DIR/SUBDIR. Each runs in its own subshell,
# so one entry's settings (say HOST_REASON) can't leak into the next and hide a missing value.
config_each_entry() {
    local subdir=$1 callback=$2 dir="$CONFIG_DIR/$1" file files restore
    [[ -e $dir ]] || return 0
    config_check_path "$dir" dir
    restore=$(shopt -p nullglob || true) # shopt -p exits 1 when the option is off
    shopt -s nullglob
    files=("$dir"/*.conf)
    eval "$restore"
    for file in "${files[@]}"; do
        config_check_path "$file" file
        # errexit is off inside a subshell followed by ||, so every failure below must be explicit.
        (
            # shellcheck source=/dev/null
            source "$file" || die "$file failed to load"
            "$callback" "$file"
        ) || return # keeps the subshell's status, so on_error knows it was already reported
    done
}

config_count_entries() {
    local dir="$CONFIG_DIR/$1" files restore
    restore=$(shopt -p nullglob || true) # shopt -p exits 1 when the option is off
    shopt -s nullglob
    files=("$dir"/*.conf)
    eval "$restore"
    printf '%s' "${#files[@]}"
}

# A port spec is PORT/PROTO or FIRST-LAST/PROTO, e.g. 25565/tcp or 2456-2458/udp.
port_spec_valid() {
    local lo hi
    [[ $1 =~ ^([0-9]{1,5})(-([0-9]{1,5}))?/(tcp|udp)$ ]] || return 1
    lo=$((10#${BASH_REMATCH[1]}))
    hi=$((10#${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}))
    (( lo >= 1 && hi <= 65535 && lo <= hi ))
}

# Checks the shared fields of a game or service entry already sourced into this subshell.
config_check_entry() {
    local file=$1 base spec
    base=$(basename -- "$file" .conf)
    # The name ends up in container, unit and firewall rule names, so keep it to safe characters.
    [[ $base =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "$file: file name must be lowercase letters, digits and dashes"
    [[ ${NAME:-} == "$base" ]] || die "$file: NAME must match the file name (\"$base\"), got \"${NAME:-}\""
    case ${RUN_ON:-} in
        container) ;;
        host) [[ -n ${HOST_REASON:-} ]] || die "$file: RUN_ON=\"host\" needs HOST_REASON (why it can't be a container)" ;;
        *) die "$file: RUN_ON must be \"container\" or \"host\", got \"${RUN_ON:-}\"" ;;
    esac
    for spec in ${PORTS[@]+"${PORTS[@]}"} ${OUTGOING[@]+"${OUTGOING[@]}"}; do
        port_spec_valid "$spec" || die "$file: \"$spec\" is not a port like 25565/tcp or 2456-2458/udp (1-65535)"
    done
}

# Validates everything; apply and remove call this before touching the system.
config_check_all() {
    config_load_server
    config_check_server
    config_each_entry games.d config_check_entry
    config_each_entry services.d config_check_entry
}
