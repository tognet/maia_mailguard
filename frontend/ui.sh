# frontend/ui.sh: how the installers' front end asks, read by
# frontend/questions.sh (a new install's questions) and frontend/found.sh
# (what to do with a Maia Mailguard that is here already), from the top of
# the source tree.
#
# It asks with menus where the system has a program for them: bsddialog
# (FreeBSD's base system), whiptail or dialog; else as plain text, and says
# which package brings menus. MAIA_INSTALL_PLAIN=1 asks as plain text
# anyway; so does a terminal that is not one (answers on standard input).
# MAIA_INSTALL_MENUS=whiptail (or dialog, bsddialog) picks among the
# programs that are here. The boxes are drawn on the terminal itself, and
# plain questions go to standard error, so that what a script prints is its
# answer alone.

case "$(uname -s)" in
FreeBSD) OS=freebsd ;;
OpenBSD) OS=openbsd ;;
NetBSD) OS=netbsd ;;
*) OS=linux ;;
esac
# the messages, tmpl, tmpl_check and the mail setup's functions
. "./$OS/scripts/installer-lib.sh"

say() { printf '%s\n' "$*" >&2; }

# --------------------------------------------------------------------------
# Asking: with menus on the terminal ($menu_prog), or as plain text
# --------------------------------------------------------------------------
mode=plain
menu_prog=
backtitle="Maia Mailguard: the installer"
no_names= default_no= text_as_is=

# menus_hint: no program for menus here: which package brings one
menus_hint() {
    case "$OS" in
    freebsd) _how="bsddialog is in FreeBSD's base system from 13.2; or: pkg install dialog" ;;
    openbsd) _how="pkg_add dialog" ;;
    netbsd) _how="pkgin install dialog" ;;
    *)
        _how="install whiptail (often packaged as newt) or dialog"
        if [ -r /etc/os-release ]; then
            _like=$(. /etc/os-release 2>/dev/null; printf '%s %s' "${ID:-}" "${ID_LIKE:-}")
            case " $_like " in
            *" debian "* | *" ubuntu "*) _how="apt install whiptail" ;;
            *" arch "*) _how="pacman -S libnewt" ;;
            *" fedora "* | *" rhel "* | *" centos "*) _how="dnf install newt" ;;
            esac
        fi
        ;;
    esac
    say "No program for menus was found here, so the questions come as plain text."
    say "For menus instead: $_how, and run the installer again."
}
if [ "${MAIA_INSTALL_PLAIN:-0}" = 1 ] || [ ! -t 0 ] || [ "${TERM:-dumb}" = dumb ] \
    || ! (: >/dev/tty) 2>/dev/null; then
    mode=plain
else
    # (MAIA_INSTALL_MENUS names the one to use, of those that are here)
    for _p in ${MAIA_INSTALL_MENUS:-} bsddialog whiptail dialog; do
        # (bsddialog first on FreeBSD, where it is the system's own; dialog
        # first on OpenBSD and NetBSD, whose packages have it)
        case "$OS:$_p" in
        linux:bsddialog) continue ;;
        esac
        if command -v "$_p" >/dev/null 2>&1; then
            menu_prog=$_p
            break
        fi
    done
    case "$menu_prog" in
    bsddialog) mode=menus; no_names=--no-names; default_no=--default-no; text_as_is=--text-unchanged ;;
    whiptail) mode=menus; no_names=--notags; default_no=--defaultno ;;
    dialog) mode=menus; no_names=--no-tags; default_no=--defaultno; text_as_is="--no-collapse --cr-wrap" ;;
    *) mode=plain; menus_hint ;;
    esac
fi

# leave: Cancel, Esc, "no" at the summary, or the end of the answers
leave() {
    if [ "$mode" = menus ]; then
        clear >/dev/tty 2>/dev/null || true
    fi
    say ""
    say "The installer was left: nothing was installed, and nothing changed."
    exit 1
}

# box_height TEXT EXTRA: rows for a box with that text, wrapped at 68
# columns: no more than the terminal has (24, where it does not say),
# less the lines around a box
box_rows() {
    _rows=$(stty size </dev/tty 2>/dev/null) || _rows=
    _rows=${_rows%% *}
    case "$_rows" in "" | *[!0-9]*) _rows=24 ;; esac
    [ "$_rows" -ge 12 ] || _rows=24
    echo $((_rows - 3))
}
box_need() {
    printf '%s\n' "$1" | awk -v extra="$2" '
        { n += (length($0) == 0) ? 1 : int((length($0) + 67) / 68) }
        END { print n + extra }'
}
box_height() {
    _need=$(box_need "$1" "$2") _most=$(box_rows)
    if [ "$_need" -gt "$_most" ]; then echo "$_most"; else echo "$_need"; fi
}
# scroll_if_tall TEXT EXTRA: whiptail cuts a text taller than its box
# short, unless told to let it scroll (dialog and bsddialog scroll it
# themselves); prints the option, when it is needed
scroll_if_tall() {
    [ "$menu_prog" = whiptail ] || return 0
    [ "$(box_need "$1" "$2")" -gt "$(box_rows)" ] && echo --scrolltext
    return 0
}
# wt ARGS: one box, drawn by $menu_prog on the terminal; the answer is
# printed. The three programs take the same boxes and arguments; the options
# that differ are in no_names, default_no and text_as_is.
# shellcheck disable=SC2086
wt() { "$menu_prog" $text_as_is --backtitle "$backtitle" "$@" 3>&1 1>/dev/tty 2>&3 </dev/tty; }

# show_text TEXT: for plain text questions, wrapped and set in a little
show_text() { printf '%s\n' "$1" | fold -s -w 74 | sed -e 's/[[:space:]]*$//' -e 's/^/  /' >&2; }

# ui_note TITLE TEXT
# shellcheck disable=SC2046
ui_note() {
    case "$mode" in
    menus) wt --title "$1" $(scroll_if_tall "$2" 7) --msgbox "$2" "$(box_height "$2" 7)" 74 || true ;;
    *) say ""; say "$1"; show_text "$2" ;;
    esac
}

# ui_input TITLE TEXT DEFAULT [secret]: prints the answer. As plain text,
# Enter keeps what is offered.
ui_input() {
    case "$mode" in
    menus)
        _box=--inputbox
        [ "${4:-}" = secret ] && _box=--passwordbox
        wt --title "$1" "$_box" "$2" "$(box_height "$2" 8)" 74 "$3" || return 1
        ;;
    *)
        say ""
        say "$1"
        show_text "$2"
        if [ "${4:-}" = secret ]; then
            printf '  : ' >&2
            if [ -t 0 ]; then stty -echo 2>/dev/null; fi
            IFS= read -r _answer || { [ -t 0 ] && stty echo 2>/dev/null; return 1; }
            if [ -t 0 ]; then stty echo 2>/dev/null; say ""; fi
        else
            if [ -z "$3" ]; then printf '  : ' >&2; else printf '  [%s]: ' "$3" >&2; fi
            IFS= read -r _answer || return 1
        fi
        [ -n "$_answer" ] || _answer=$3
        printf '%s' "$_answer"
        ;;
    esac
}

# ui_menu TITLE TEXT DEFAULT TAG LABEL [TAG LABEL ...]: prints the chosen tag
ui_menu() {
    _title=$1 _text=$2 _default=$3
    shift 3
    case "$mode" in
    menus)
        _count=$(($# / 2))
        [ "$_count" -gt 12 ] && _count=12
        wt --title "$_title" --default-item "$_default" $no_names \
            --menu "$_text" "$(box_height "$_text" $((7 + _count)))" 74 "$_count" "$@" || return 1
        ;;
    *)
        say ""
        say "$_title"
        show_text "$_text"
        _i=0 _default_number=1 _tags=""
        while [ "$#" -ge 2 ]; do
            _i=$((_i + 1))
            say "   $_i) $2"
            [ "$1" = "$_default" ] && _default_number=$_i
            _tags="$_tags $1"
            shift 2
        done
        while :; do
            printf '  Number [%s]: ' "$_default_number" >&2
            IFS= read -r _answer || return 1
            [ -n "$_answer" ] || _answer=$_default_number
            _i=0
            for _tag in $_tags; do
                _i=$((_i + 1))
                if [ "$_answer" = "$_i" ] || [ "$_answer" = "$_tag" ]; then
                    printf '%s' "$_tag"
                    return 0
                fi
            done
            say "  Please give one of the numbers."
        done
        ;;
    esac
}

# ui_yesno TITLE TEXT DEFAULT(yes|no|none): as plain text, "none" takes no
# Enter for an answer: yes or no has to be typed. Status 0 for yes, 1 for
# no, 2 when the answers ran out.
# shellcheck disable=SC2086
ui_yesno() {
    case "$mode" in
    menus)
        _opts=$(scroll_if_tall "$2" 7)
        [ "$3" = yes ] || _opts="$_opts $default_no"
        wt --title "$1" $_opts --yesno "$2" "$(box_height "$2" 7)" 74
        ;;
    *)
        say ""
        say "$1"
        show_text "$2"
        while :; do
            case "$3" in
            yes) printf '  [Y/n]: ' >&2 ;;
            no) printf '  [y/N]: ' >&2 ;;
            *) printf '  yes or no: ' >&2 ;;
            esac
            IFS= read -r _answer || return 2
            [ -n "$_answer" ] || { [ "$3" = none ] && continue; _answer=$3; }
            case "$_answer" in
            y | Y | yes | Yes | YES) return 0 ;;
            n | N | no | No | NO) return 1 ;;
            esac
        done
        ;;
    esac
}

# ask_checked CHECK TITLE TEXT DEFAULT [secret]: ui_input, asked again until
# CHECK takes the answer ($problem says what is wrong with one); prints it
problem=
ask_checked() {
    _check=$1
    shift
    while :; do
        _v=$(ui_input "$@") || return 1
        if "$_check" "$_v"; then
            printf '%s' "$_v"
            return 0
        fi
        ui_note "That answer cannot be used" "$problem"
    done
}
ok_word() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9_.-]*) problem="Use letters, digits, '_', '-' and '.' only."; return 1 ;;
    esac
}
ok_host() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9.:_-]* | .* | *.) problem="'$1' is not a host's name or address."; return 1 ;;
    esac
}
ok_fqdn() {
    ok_host "$1" || return 1
    case "$1" in
    *.*) ;;
    *) problem="'$1' has no domain: give the host's full name, like mx.example.com."; return 1 ;;
    esac
}
ok_port() {
    case "$1" in
    "" | *[!0-9]*) problem="'$1' is not a port number."; return 1 ;;
    esac
    if [ "$1" -lt 1 ] || [ "$1" -gt 65535 ]; then
        problem="'$1' is not a port number (1 to 65535)."
        return 1
    fi
}
ok_nexthop() {
    case "$1" in
    "") problem="It cannot be empty."; return 1 ;;
    *[!A-Za-z0-9.:-]* | :* | *: | *:*:*) problem="'$1' is not a name or address with an optional :PORT."; return 1 ;;
    esac
}
ok_password() {
    case "$1" in
    "") problem="The password cannot be empty."; return 1 ;;
    *[[:space:]]*) problem="The password cannot have a space in it."; return 1 ;;
    esac
}
