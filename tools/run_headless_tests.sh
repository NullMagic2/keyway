#!/usr/bin/env bash
# Module: keyway.tools.run_headless_tests
# Purpose: Test the agent and extension against a real GNOME Shell, fully isolated.
# Created: 2026-11-08
# Architecture: The isolated environment must be set before dbus-run-session, because
# everything the bus activates inherits it. Otherwise dconf writes reach the real settings.
# KEYWAY_GNOME_ROOT tests the Shell of a complete system unpacked there, such as an older
# release's, in a sandbox; KEYWAY_BUILD_ROOT then names a system no newer to build Keyway on.
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$project_dir/tools/script_common.sh"

readonly TIMEOUT_SECONDS=120

work_dir="$project_dir/.build/headless"
gnome_root="${KEYWAY_GNOME_ROOT:-}"
screenshot_dir="${KEYWAY_SCREENSHOT_DIR:-}"

if [[ -n "$gnome_root" ]]; then
    if ! is_complete_system "$gnome_root"; then
        fail "KEYWAY_GNOME_ROOT is not a complete system: $gnome_root"
    fi

    # A build on this system needs this system's libraries, which that one may not have.
    if [[ -z "${KEYWAY_BUILD_ROOT:-}" ]]; then
        fail 'KEYWAY_GNOME_ROOT needs KEYWAY_BUILD_ROOT, a system to build Keyway on for it'
    fi
fi

cargo_build -p keyway -p keyway-settings

# Wayland socket paths are limited to 108 bytes, so this cannot live under the project.
runtime_dir="$(mktemp -d "/run/user/$(id -u)/keyway-test.XXXXXX")"
chmod 700 -- "$runtime_dir"
# Services the test bus started can outlive it briefly and still write here.
remove_runtime_dir() {
    for _attempt in 1 2 3 4 5; do
        rm -rf -- "$runtime_dir" 2>/dev/null && return 0
        sleep 1
    done

    printf 'WARNING: could not remove %s\n' "$runtime_dir" >&2
}
trap remove_runtime_dir EXIT

settings_before="$(real_settings_fingerprint)"
status=0

# Fills desktop_session with the command that starts a session bus for this system's Shell, and
# session_places with where its files and sockets are. An installed Keyway package's data is
# kept out of sight, so the build under test supplies its own through keyway setup.
on_this_system() {
    mkdir -m 700 -- "$runtime_dir/$1"
    link_system_data_without_keyway "$work_dir/system-data"

    session_places=(XDG_DATA_DIRS="$work_dir/system-data" XDG_RUNTIME_DIR="$runtime_dir/$1")
    desktop_session=(dbus-run-session --)
}

# The same for the Shell of the system unpacked at KEYWAY_GNOME_ROOT, in a sandbox. A system
# there has no system bus, which the Shell does not start without, so an empty private one
# stands in for it.
in_gnome_root() {
    local system_sandbox

    complete_system_sandbox "$gnome_root"

    session_places=(PATH=/usr/bin XDG_RUNTIME_DIR="/run/user/$(id -u)")
    desktop_session=(
        "${system_sandbox[@]}"
        --tmpfs /usr/share/keyway --perms 0700 --tmpfs "/run/user/$(id -u)"
        --bind "$project_dir/.build" "$project_dir/.build"
        ${screenshot_dir:+--bind "$screenshot_dir" "$screenshot_dir"}
        dbus-run-session -- sh -c
        'DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" exec dbus-run-session -- "$@"' sh
    )
}

# Runs the scenarios of one desktop in a home and a runtime directory of its own.
run_scenarios() {
    local session_places
    local desktop_session

    rm -rf -- "$work_dir"
    mkdir -p -- "$work_dir/home"

    if [[ -n "$gnome_root" ]]; then
        in_gnome_root
    else
        on_this_system "$1"
    fi

    env -u DBUS_SESSION_BUS_ADDRESS -u DBUS_SYSTEM_BUS_ADDRESS -u DISPLAY -u WAYLAND_DISPLAY \
        "${session_places[@]}" \
        HOME="$work_dir/home" \
        XDG_CONFIG_HOME="$work_dir/home/.config" \
        XDG_DATA_HOME="$work_dir/home/.local/share" \
        XDG_CACHE_HOME="$work_dir/home/.cache" \
        XDG_STATE_HOME="$work_dir/home/.local/state" \
        GSETTINGS_BACKEND=keyfile \
        LIBGL_ALWAYS_SOFTWARE=1 \
        GDK_BACKEND=wayland \
        GTK_THEME=Adwaita \
        NO_AT_BRIDGE=1 \
        LANGUAGE=en_US \
        LC_ALL=C.UTF-8 \
        timeout "$TIMEOUT_SECONDS" "${desktop_session[@]}" \
        python3 -I "$project_dir/tools/headless_agent_test.py" "$1" \
        "$target_dir/debug/keyway" "$project_dir/tools/headless_test_window.py" "$work_dir"
}

# A user's desktop first, then the Shell as GDM starts it for the login screen.
for scenarios in gnome gnome-login; do
    run_scenarios "$scenarios" || status=$?
done

if [[ "$(real_settings_fingerprint)" != "$settings_before" ]]; then
    printf 'WARNING: real input source or Shell settings changed during this run.\n' >&2
    status=1
fi

exit "$status"
