#!/usr/bin/env bash
# tests/run.sh: checks setup.sh's dispatch and config checks against throwaway config copies.
# Changes nothing on the system: it only writes inside its own temp folder, which it deletes.
# Run as a normal user: ./tests/run.sh
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
export SETUP_MODULES_DIR="$REPO/tests/modules"
export SETUP_CONFIG_DIR="$WORK/config"
export SETUP_LOCK_FILE="$WORK/lock"
pass=0 fail=0

# Fresh, correctly-permissioned copy of the example config for each case.
fresh_config() {
    rm -rf -- "$WORK/config"
    cp -r -- "$REPO/config.example" "$WORK/config"
    chmod -R go-w -- "$WORK/config"
}

# expect <ok|fail> <text the output must contain> <description> -- <setup.sh args...>
expect() {
    local want=$1 needle=$2 desc=$3 out status
    shift 4
    out=$("$REPO/setup.sh" "$@" 2>&1)
    status=$?
    if { [[ $want == ok && $status -eq 0 ]] || [[ $want == fail && $status -ne 0 ]]; } &&
        [[ $out == *"$needle"* ]]; then
        pass=$((pass + 1))
        printf 'PASS  %s\n' "$desc"
    else
        fail=$((fail + 1))
        printf 'FAIL  %s\n      wanted %s with "%s", got exit %s:\n%s\n' "$desc" "$want" "$needle" "$status" "$(sed 's/^/      | /' <<<"$out")"
    fi
}

# check_true <description> <bash test, evaluated with eval>
check_true() {
    if eval "$2"; then
        pass=$((pass + 1))
        printf 'PASS  %s\n' "$1"
    else
        fail=$((fail + 1))
        printf 'FAIL  %s\n      test was: %s\n' "$1" "$2"
    fi
}

fresh_config
expect ok "config OK" "example config passes check" -- check
expect ok "1 game servers, 1 services" "check counts entries" -- check
expect ok "demo" "list shows modules" -- list
expect ok "public NIC is enp1s0" "status loads server.conf and runs the module" -- demo status
expect fail "no module 'nope'" "unknown module is refused" -- nope status
expect fail "not a valid module name" "path-like module name is refused" -- ../demo status
expect fail "unknown action" "unknown action is refused" -- demo frobnicate
if [[ $EUID -ne 0 ]]; then
    expect fail "must run as root" "apply needs root" -- demo apply
    expect fail "must run as root" "remove needs root" -- demo remove
fi

# Exit codes and messages: one message per failure, exit 1 for errors, 2 for usage.
fresh_config
out=$("$REPO/setup.sh" broken status 2>&1); status=$?
check_true "unexpected failure is reported once, with exit 1" \
    "[[ $status -eq 1 && \$(grep -c 'stopped: a command failed' <<<\"\$out\") -eq 1 && \$out != *'should not get here'* ]]"
out=$("$REPO/setup.sh" nope status 2>&1); status=$?
check_true "reported error has exit 1 and no second message" "[[ $status -eq 1 && \$out != *stopped* ]]"
"$REPO/setup.sh" a b c >/dev/null 2>&1; status=$?
check_true "wrong argument count exits 2" "[[ $status -eq 2 ]]"

fresh_config
chmod g+w "$WORK/config/server.conf"
expect fail "written by group or others" "group-writable server.conf is refused" -- check

fresh_config
chmod o+w "$WORK/config/games.d"
expect fail "written by group or others" "world-writable games.d folder is refused" -- check

fresh_config
mv "$WORK/config/server.conf" "$WORK/real.conf"
ln -s "$WORK/real.conf" "$WORK/config/server.conf"
expect fail "is a symlink" "symlinked server.conf is refused" -- check

fresh_config
rm "$WORK/config/server.conf"
expect fail "missing" "missing server.conf is reported" -- check

rm -rf -- "$WORK/config"
expect fail "no config folder" "missing config folder is reported" -- check

fresh_config
sed -i 's/^PRIVATE_NIC=.*/PRIVATE_NIC="enp1s0"/' "$WORK/config/server.conf"
expect fail "must be different" "same NIC for public and private is refused" -- check

fresh_config
sed -i 's/^PUBLIC_NIC=.*/PUBLIC_NIC=""/' "$WORK/config/server.conf"
expect fail "PUBLIC_NIC is not set" "empty PUBLIC_NIC is refused" -- check

fresh_config
sed -i 's/^NAME=.*/NAME="mc"/' "$WORK/config/games.d/minecraft.conf"
expect fail "NAME must match" "NAME not matching file name is refused" -- check

fresh_config
sed -i 's/^RUN_ON=.*/RUN_ON="host"/' "$WORK/config/games.d/minecraft.conf"
expect fail "needs HOST_REASON" "host entry without a reason is refused" -- check

fresh_config
sed -i 's/^RUN_ON=.*/RUN_ON="vm"/' "$WORK/config/games.d/minecraft.conf"
expect fail "RUN_ON must be" "unknown RUN_ON is refused" -- check

fresh_config
sed -i 's|^PORTS=.*|PORTS=("70000/tcp")|' "$WORK/config/games.d/minecraft.conf"
expect fail "is not a port" "port above 65535 is refused" -- check

fresh_config
sed -i 's|^PORTS=.*|PORTS=("2458-2456/udp")|' "$WORK/config/games.d/minecraft.conf"
expect fail "is not a port" "backwards port range is refused" -- check

fresh_config
sed -i 's|^PORTS=.*|PORTS=("2456-2458/udp" "27015/tcp")|' "$WORK/config/games.d/minecraft.conf"
expect ok "config OK" "port range and several ports pass" -- check

fresh_config
sed -i 's|^OUTGOING=.*|OUTGOING=("27015")|' "$WORK/config/games.d/minecraft.conf"
expect fail "is not a port" "outgoing port without protocol is refused" -- check

# The leak test: if a.conf's HOST_REASON carried over, b.conf would wrongly pass.
fresh_config
rm "$WORK/config/games.d/minecraft.conf"
printf 'NAME="a"\nRUN_ON="host"\nHOST_REASON="anti-cheat"\nPORTS=()\n' >"$WORK/config/games.d/a.conf"
printf 'NAME="b"\nRUN_ON="host"\nPORTS=()\n' >"$WORK/config/games.d/b.conf"
chmod go-w "$WORK/config/games.d/"*.conf
expect fail "b.conf: RUN_ON=\"host\" needs HOST_REASON" "settings don't leak between entries" -- check

fresh_config
printf 'NAME="wiki"\nRUN_ON="container"\nif then\n' >"$WORK/config/services.d/wiki.conf"
expect fail "failed to load" "syntax error in an entry is reported" -- check

fresh_config
printf 'NAME="Bad_Name"\nRUN_ON="container"\n' >"$WORK/config/services.d/Bad_Name.conf"
chmod go-w "$WORK/config/services.d/Bad_Name.conf"
expect fail "lowercase letters" "unsafe entry file name is refused" -- check

# Root-only paths: run these in a throwaway container (tests/in-container.sh), never on a real system.
if [[ $EUID -eq 0 ]]; then
    fresh_config
    expect ok "demo apply" "apply runs as root on Debian" -- demo apply
    expect ok "demo remove" "remove runs as root on Debian" -- demo remove

    exec 8>"$SETUP_LOCK_FILE"
    flock 8
    expect fail "another setup.sh run is in progress" "apply refuses while another run holds the lock" -- demo apply
    exec 8>&-
    expect ok "demo apply" "apply works again once the lock is free" -- demo apply

    printf 'ID=ubuntu\nVERSION_CODENAME=noble\n' >"$WORK/os-release"
    SETUP_OS_RELEASE="$WORK/os-release" expect fail "not Debian" "apply refuses a non-Debian system" -- demo apply
    printf 'ID=debian\nVERSION_CODENAME=forky\n' >"$WORK/os-release"
    SETUP_OS_RELEASE="$WORK/os-release" expect ok "warning: tested on Debian 'trixie', this is 'forky'" \
        "apply warns on another Debian release but goes on" -- demo apply

    fresh_config
    chown nobody "$WORK/config/server.conf"
    expect fail "owned by uid" "root refuses a config file owned by another user" -- check
    fresh_config
    sed -i 's/^PORTS=.*/PORTS=("99999\/tcp")/' "$WORK/config/games.d/minecraft.conf"
    expect fail "is not a port" "apply validates every config file before running" -- demo apply
else
    printf 'SKIP  root-only cases (run ./tests/in-container.sh for those)\n'
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
