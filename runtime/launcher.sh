#!@bash@/bin/bash
# Runs a Windows program in a Wine folder that exists only for this run.
# WINEDEBUG=... turns on Wine's own messages.
set -u
name=@name@
wine=@wine@
template=@template@
user=@user@
retina=@retina@ # whether to ask if the Mac has a Retina screen
displayScale=@displayScale@
bin=@coreutils@/bin
awk=@awk@/bin/awk

say() { printf '%s: %s\n' "$name" "$1" >&2; }

# --- your own files

# The folders that `bind` paths can start with, by the XDG standards.
: "${HOME:=/}"
XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}
XDG_STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/state}
XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache}

user_folder() { # <variable> <default name in $HOME>
    local line value=
    [ -z "${!1:-}" ] || return 0
    if [ -r "$XDG_CONFIG_HOME/user-dirs.dirs" ]; then
        while IFS= read -r line; do
            case $line in "$1="*) value=${line#*=}; value=${value#\"}; value=${value%\"}; value=${value/#\$HOME/$HOME} ;; esac
        done < "$XDG_CONFIG_HOME/user-dirs.dirs"
    fi
    printf -v "$1" %s "${value:-$HOME/$2}"
}

host_path() { # <path> -> $REPLY
    REPLY=$1
    case $1 in \$*)
        local variable=${1%%/*}; variable=${variable#\$}
        case $variable in
            XDG_DESKTOP_DIR) user_folder $variable Desktop ;;
            XDG_DOCUMENTS_DIR) user_folder $variable Documents ;;
            XDG_DOWNLOAD_DIR) user_folder $variable Downloads ;;
            XDG_MUSIC_DIR) user_folder $variable Music ;;
            XDG_PICTURES_DIR) user_folder $variable Pictures ;;
            XDG_VIDEOS_DIR) user_folder $variable Videos ;;
        esac
        REPLY=${!variable}/${1#*/} ;;
    esac
}

each_bind() { # <function>: called with <kind> <path in the Wine folder> <your path> <first version, or ->
    local kind path host first
    while IFS=$'\t' read -r kind path host first; do
        host_path "$host"
        "$1" "$kind" "$prefix/drive_c/${path//@host-user@/$user}" "$REPLY" "$first" || return
    done < "$template/binds"
}

bind() {
    if [ ! -e "$3" ]; then
        "$bin/mkdir" -p "$("$bin/dirname" "$3")" || return
        if [ "$4" != - ]; then
            "$bin/cp" -R "$4" "$3" && "$bin/chmod" -R u+w "$3" || return
        elif [ "$1" = folder ]; then
            "$bin/mkdir" "$3" || return
        fi
    fi
    "$bin/ln" -s "$3" "$2"
}

# Reading, writing, deleting and moving a bound file all reach yours. Only a program that puts
# another file in its place takes the link away: bring that file to yours.
bring_back() {
    [ "$1" = file ] && [ -f "$2" ] && [ ! -L "$2" ] || return 0
    local target
    target=$("$bin/realpath" -m "$3")
    if "$bin/cp" "$2" "$target.micro-wine-$$" && "$bin/mv" -f "$target.micro-wine-$$" "$target"; then return 0; fi
    "$bin/rm" -f "$target.micro-wine-$$"
    kept=1
    say "can't write $3; what the program saved is in $2"
}

# --- the Wine folder

prefix= child= status=1 kept=

clean() {
    trap - EXIT
    trap '' INT TERM HUP
    if [ -n "$prefix" ]; then
        if [ -d "$prefix/drive_c" ]; then
            "$wine/bin/wineserver" -k 2>/dev/null; "$wine/bin/wineserver" -w 2>/dev/null
            each_bind bring_back
        fi
        # Wine's server keeps a folder in /tmp for every Wine folder, named after its device and inode
        local id
        if id=$("$bin/stat" -c '%d %i' "$prefix"); then
            printf -v id 'server-%x-%x' $id
            "$bin/rm" -rf "/tmp/.wine-$("$bin/id" -u)/$id"
        fi
        [ -n "$kept" ] || "$bin/rm" -rf "$prefix"
    fi
    exit "$status"
}

stop() { # <exit status>
    status=$1
    [ -z "$child" ] || kill -TERM "$child" 2>/dev/null
    clean
}

trap clean EXIT
trap 'stop 130' INT
trap 'stop 143' TERM
trap 'stop 129' HUP

if [ -n "$retina" ]; then
    exec 3< <(/usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); Math.max(...$.NSScreen.screens.js.map(s => s.backingScaleFactor))' 2>/dev/null)
fi
tmp=${TMPDIR:-/tmp}
prefix=$("$bin/mktemp" -d "${tmp%/}/micro-wine.XXXXXX") || exit
"$bin/cp" -R "$template/prefix/." "$prefix/" && "$bin/chmod" -R u+w "$prefix" || exit
[ -n "$user" ] || user=$("$bin/id" -un)
if [ -d "$prefix/drive_c/users/@host-user@" ]; then
    "$bin/mv" "$prefix/drive_c/users/@host-user@" "$prefix/drive_c/users/$user" || exit
fi
each_bind bind || exit
if [ -n "$retina" ]; then
    read -r backing <&3; exec 3<&-
    # 96 dpi at 1×, 192 at Retina (2×), then display.scale (e.g. 1.25 → 240 on Retina)
    pixels=$("$awk" -v b="$backing" -v s="$displayScale" 'BEGIN { printf "%d", int(96*((b+0)>1?2:1)*s+0.5) }')
    hex=$("$bin/printf" %08x "$pixels")
    @sed@/bin/sed -i "s/^\"LogPixels\"=dword:[0-9a-f]*$/\"LogPixels\"=dword:$hex/" "$prefix/user.reg" "$prefix/system.reg" || exit
fi

unset WINEARCH WINELOADER WINESERVER WINEDLLPATH WINEDLLOVERRIDES WINEUSERNAME
export WINEPREFIX=$prefix WINEDEBUG=${WINEDEBUG:--all} MVK_CONFIG_LOG_LEVEL=${MVK_CONFIG_LOG_LEVEL:-0}

program=$(< "$template/program")
# Wine starts the program in the folder that it is started in (template.py says which)
folder=$(< "$template/folder")
cd "$prefix/drive_c/${folder//@host-user@/$user}" || exit
# in the background, so that a signal is handled right away; with <&0, as it would lose its input
USER=$user "$wine/bin/wine" "${program//@host-user@/$user}" "$@" <&0 &
child=$!
wait "$child"
status=$?
exit
