# frontend/options.sh: the options of ./install and of each installer in
# installers/, read in one place. ./install reads this file itself; an
# installer reads it through installer_options (installer-lib.sh), from the
# top of the source tree:
#
#   . ./frontend/options.sh
#   options_read "$@" || exit 2
#
# An option that is a setting does what its environment variable does, and
# is exported, so that every script the installer runs has it:
#
#   --text          MAIA_INSTALL_PLAIN=1
#   --menus=NAME    MAIA_INSTALL_MENUS=NAME
#   --no-color      NO_COLOR=1
#   --unattended    MAIA_INSTALL_UNATTENDED=1
#   --verbose       MAIA_INSTALL_VERBOSE=1
#   --rescue        MAIA_INSTALL_RESCUE=1
#   --parts=LIST    MAIA_CHECK_PARTS=LIST (for --check)
#   --url=ADDRESS   MAIA_CHECK_URL=ADDRESS (for --check)
#   --mail=ADDRESS  MAIA_CHECK_MAIL=ADDRESS (for --check)
#   --sa-add-channel=NAME   MAIA_SA_CHANNELS=NAME (more than one: with a
#                   space between), on a host that has no Maia yet
#   --import FROM...  MAIA_INSTALL_IMPORT=FROM, a line each: whole paths, and
#                   ssh://USER@HOST for an old host (/JAIL behind it for a
#                   jail). A path that is not a whole one is looked for from
#                   MAIA_INSTALL_FROM, the folder ./install was called from
#
# An option that is something to do instead of installing is in opt_do:
# help, which (-n), show-roles, check, cron, import-save, import-db or
# sa-channels; else opt_do is install. --import-save FOLDER FROM... has the
# folder in opt_save, and the old hosts in opt_save_from, a line each.
# (sa-channels, on a host that has no Maia: options_do makes it install, with
# the channels as a setting.)

# options_usage: the one line for an option that cannot be used
options_usage() {
    echo "usage: ./install [options]     ./install --help lists them" >&2
}

# options_help: what ./install --help shows
options_help() {
    cat <<'HELP'
usage: ./install [options]

Installs Maia Mailguard on this host, or upgrades the one that is here.
It asks its questions first, and changes nothing before its summary is
answered with yes.

  -h, --help      this help
  -n              only say which installer in installers/ this system
                  gets
  --text          ask as plain text, without menus
  --menus=NAME    draw the menus with NAME: whiptail, dialog, bsddialog,
                  or cui (the Perl module Curses::UI)
  --no-color      no colour in what the installer shows
  --verbose       show all that the long steps say, as it comes, in place
                  of their line of progress (it is in install.log either
                  way)
  --unattended    ask nothing: the answers are in installer.tmpl
                  (docs/linux-unattended-install.txt, and
                  docs/freebsd-unattended-install.txt)
  --show-roles    show the roles found on this host, and change nothing:
                  mail server, scanner, web interface, database,
                  maintenance jobs
  --check         look over the Maia Mailguard on this host, say what
                  is wrong and what helps, and change nothing (below)
  --cron          set Maia's maintenance jobs up on this host, and do
                  no more (below)
  --import FROM...  a new host that takes over an earlier Maia Mailguard:
                  FROM is a login on an old host, you@old-host, or a folder
                  with the files that maia-export wrote on the old hosts, or
                  such a file (below)
  --import-save FOLDER FROM...  only fetch from the old hosts what they are set
                  up with, into FOLDER, for --import later (below)
  --import-db     copy the old Maia Mailguard's database into this one's,
                  now or once more (below)
  --rescue        rescue mode, for a host whose Maia Mailguard is past
                  upgrading: files and config are moved aside, and Maia
                  is installed as if new (below)
  --sa-add-channel=NAME     more rules for SpamAssassin, KAM's for one:
  --sa-remove-channel=NAME  kam (below)

--check looks at Maia's files, configuration, database, jobs and daemons on
this host, at SpamAssassin, the virus scanner, the web interface and what
they need. The report has a line for each: ok, a warning, or a problem,
with what helps. Its exit status is 0 when all is well, 1 with a warning, 2
with a problem, and 3 when nothing could be checked.

  --parts=scan,web,cron,mx  what this host is to do, where that is not what
                  was found: a maiad that is off counts as not in use
  --url=ADDRESS   the web interface's address, where that is not
                  http://localhost/maia/

  --mail=ADDRESS  send three messages to an address that this host filters
                  mail for, and say what became of each: a clean one, and the
                  samples that spam filters and virus scanners are tried
                  with, GTUBE and EICAR. Both are harmless, and stay in the
                  address's quarantine

See docs/check.txt.

--cron puts Maia's maintenance jobs in the crontab of Maia's account, and
sa-update in root's. It shows the jobs first, and asks. ONE host of a
Maia Mailguard runs them, as a rule the one with the web interface: on
two hosts, every user gets each quarantine digest and reminder twice.
See docs/cronjob.txt.

--sa-add-channel=NAME adds more rules to SpamAssassin, from a channel that
others publish, and updates them each night:

  kam             the KAM rules (kam.sa-channels.mcgrail.com)
  /path/FILE      any other publisher's channel file, by its full path

On a host that has Maia it does that and stops. On a new one, Maia is
installed with the rules. --sa-remove-channel=NAME takes them out again.
See docs/sa-channels.txt.

--import FROM... is for a new host that replaces an old one, or several. Name
each old host, with an account that you log in with over ssh:

    ./install --import you@web1 you@mx1

On each of them, maia-export says what the host's part of Maia is, asks
whether that is right, and packs what it is set up with. It changes nothing
there, and leaves nothing. It has to be root for that: where you do not log
in as root, it uses sudo, doas or su. Where the new host cannot log in there,
run maia-export, which is beside ./install, on each old host yourself, put
the files that it writes into one folder on the new host, and name that:

    ./install --import /root/exports

A FreeBSD jail that has no ssh server is named behind its host, with the name
or number that jls has for it: you@host/JAIL.

The installer asks its questions as on any new host, with the old hosts'
answers filled in. Every new host of a site takes what is for its parts. See
docs/import.txt.

--import-save FOLDER FROM... fetches the same files, and does nothing with
them: to look at them first, to fetch from several hosts or jails one after
another, or for several new hosts. More can be added to it at any time.

    ./install --import-save /root/exports you@host/mail you@host/web
    ./install --import /root/exports

--import-db copies what the old Maia Mailguard's database holds into the one
that this host uses. An install with --import does it too; what comes in on
the old hosts after that is only in the old one. So when you switch, stop
them, and run this once more. It shows what both hold, and asks. The old
database is only read from; what the new one has is replaced.

--rescue, rescue mode, is for a host whose Maia Mailguard, or the mail
setup around it, is past upgrading:

  - it shows what it found, then a list to tick: Maia's folders, the
    database server, Maia's database, Postfix, Dovecot, ClamAV,
    SpamAssassin, the installer's cron jobs, and the web server. What is
    here comes ticked, but for the web server, and for the databases as
    long as they work
  - nothing changes until the word "rescue" is typed
  - the folders and settings that are ticked move to
    /var/backups/maia-rescue-DATE, and are not deleted; their packages
    are removed, and installed as on a new host, with their own settings
    (downloaded first: if they cannot be, nothing changes)
  - Maia's database, with its users, their settings and the quarantine,
    is kept, and the new install uses it, unless its line is ticked (a
    dump first, if asked for). It logs in as Maia does; an administrator's
    login is asked for only where that and root's do not work
  - the whole database server, if ticked, is started over empty, its data
    moved aside: with other databases in it, only after a second word
  - never touched: mailboxes, the mail in Postfix's queue, a database on
    another host; ClamAV's signatures and SpamAssassin's rules are kept
  - then the installer asks its questions, as on a new host

See "Rescue mode" in docs/upgrade.txt.

The installers in installers/ take the same options, but for -n.
HELP
}

# options_read ARGS: 0 when every option could be used; 2, having said
# which could not, otherwise
options_read() {
    opt_do=install opt_channels_add= opt_channels_remove= opt_save= opt_save_from=
    _help=0 _which=0 _roles=0 _cron=0 _check=0 _for_check= _imports=0 _importdb=0
    # (./install has read them already, and the installer reads them again)
    case " $* " in *" --import "* | *" --import="*) MAIA_INSTALL_IMPORT= ;; esac
    for _o in "$@"; do
        # (what follows --import, up to the next option)
        # (1: --import, 3: --import-save, which has its folder first; and 2 and
        # 5 once they have one old host)
        case "$_imports:$_o" in
        [1-5]:-*) ;;
        [12]:*) options_import "$_o" || return 2; _imports=2; continue ;;
        3:*) options_save_to "$_o" || return 2; _imports=4; continue ;;
        [45]:*) options_save "$_o" || return 2; _imports=5; continue ;;
        esac
        case "$_imports" in [134]) break ;; esac
        _imports=0
        case "$_o" in
        --import) _imports=1 ;;
        --import-save) _imports=3 ;;
        --import-save=*) options_save_to "${_o#--import-save=}" || return 2; _imports=4 ;;
        --import-db) _importdb=1 ;;
        --import=*) options_import "${_o#--import=}" || return 2 ;;
        -h | --help) _help=1 ;;
        -n) _which=1 ;;
        --text) MAIA_INSTALL_PLAIN=1; export MAIA_INSTALL_PLAIN ;;
        --menus=*)
            case "${_o#--menus=}" in
            whiptail | dialog | bsddialog | cui) ;;
            *)
                echo "--menus takes whiptail, dialog, bsddialog or cui: not '${_o#--menus=}'" >&2
                options_usage
                return 2
                ;;
            esac
            MAIA_INSTALL_MENUS=${_o#--menus=}; export MAIA_INSTALL_MENUS
            ;;
        --no-color | --no-colour)
            NO_COLOR=1; export NO_COLOR
            unset MAIA_COLOR
            ;;
        --unattended) MAIA_INSTALL_UNATTENDED=1; export MAIA_INSTALL_UNATTENDED ;;
        --verbose) MAIA_INSTALL_VERBOSE=1; export MAIA_INSTALL_VERBOSE ;;
        --show-roles | --showroles) _roles=1 ;;
        --cron) _cron=1 ;;
        --check) _check=1 ;;
        --parts=*)
            for _p in $(echo "${_o#--parts=}" | tr ',' ' '); do
                case "$_p" in
                scan | web | cron | mx | none) ;;
                *)
                    echo "--parts takes scan, web, cron and mx, with a comma between, or none: not '$_p'" >&2
                    options_usage
                    return 2
                    ;;
                esac
            done
            MAIA_CHECK_PARTS=${_o#--parts=}; export MAIA_CHECK_PARTS
            _for_check=--parts
            ;;
        --url=*)
            case "${_o#--url=}" in
            http://?* | https://?*) ;;
            *)
                echo "--url takes the web interface's address, http://... or https://...: not '${_o#--url=}'" >&2
                options_usage
                return 2
                ;;
            esac
            MAIA_CHECK_URL=${_o#--url=}; export MAIA_CHECK_URL
            _for_check=--url
            ;;
        --mail=*)
            case "${_o#--mail=}" in
            *[!A-Za-z0-9.@_+=-]* | *@*@* | @* | *@ | .* | -* | *@.* | *@-*) _ml=0 ;;
            *@*.*) _ml=1 ;;
            *) _ml=0 ;;
            esac
            if [ "$_ml" = 0 ]; then
                echo "--mail takes one address, NAME@DOMAIN: not '${_o#--mail=}'" >&2
                options_usage
                return 2
            fi
            MAIA_CHECK_MAIL=${_o#--mail=}; export MAIA_CHECK_MAIL
            _for_check=--mail
            ;;
        --rescue) MAIA_INSTALL_RESCUE=1; export MAIA_INSTALL_RESCUE ;;
        --sa-add-channel=*)
            _ch=${_o#--sa-add-channel=}
            case "$_ch" in
            *[[:space:]]* | '') _chf= ;;
            */*) _chf=$_ch ;;
            *) _chf=files/sa-channels/$_ch.conf ;;
            esac
            if [ -z "$_chf" ] || [ ! -f "$_chf" ]; then
                echo "--sa-add-channel takes $(ls files/sa-channels | sed -n 's/\.conf$//p' | tr '\n' ' ' | sed 's/ $//; s/ /, /g'), or a publisher's channel file by its full path: not '$_ch'" >&2
                options_usage
                return 2
            fi
            opt_channels_add="$opt_channels_add $_ch"
            ;;
        --sa-remove-channel=?*) opt_channels_remove="$opt_channels_remove ${_o#--sa-remove-channel=}" ;;
        *)
            echo "unknown option: $_o" >&2
            options_usage
            return 2
            ;;
        esac
    done
    case "$_imports" in
    [34])
        options_save_usage
        return 2
        ;;
    esac
    if [ -n "$opt_save" ] && [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
        echo "--import-save only fetches: run ./install --import $opt_save after it" >&2
        options_usage
        return 2
    fi
    if [ "$_imports" = 1 ]; then
        echo "--import takes the old hosts, as you@old-host, or the files that maia-export" >&2
        echo "wrote there, or the folder with them" >&2
        options_usage
        return 2
    fi
    if [ -n "$_for_check" ] && [ "$_check$_help" = 00 ]; then
        echo "$_for_check goes with --check" >&2
        options_usage
        return 2
    fi
    # (one thing to do at a time: the one that changes least)
    if [ "$_help" = 1 ]; then opt_do=help
    elif [ "$_which" = 1 ]; then opt_do=which
    elif [ "$_roles" = 1 ]; then opt_do=show-roles
    elif [ "$_check" = 1 ]; then opt_do=check
    elif [ "$_cron" = 1 ]; then opt_do=cron
    elif [ -n "$opt_save" ]; then opt_do=import-save
    elif [ "$_importdb" = 1 ]; then opt_do=import-db
    elif [ -n "$opt_channels_add$opt_channels_remove" ]; then opt_do=sa-channels
    fi
    return 0
}

# options_import FROM: one more to import: a whole path, or ssh://USER@HOST
options_import() {
    case "$1" in
    /* | ssh://?*) _ip=$1 ;;
    *) _ip=${MAIA_INSTALL_FROM:-$PWD}/$1 ;;
    esac
    # (a login on an old host: frontend/import-ssh.sh)
    case "$1" in ssh://?*) ;; ?*@?*) [ -e "$_ip" ] || _ip=ssh://$1 ;; esac
    case "$_ip" in
    ssh://*) _is=1 ;;
    *) if [ -f "$_ip" ] || [ -d "$_ip" ]; then _is=1; else _is=0; fi ;;
    esac
    if [ "$_is" = 0 ]; then
        echo "--import takes the old hosts, as you@old-host, or the files that maia-export" >&2
        echo "wrote there, or the folder with them: there is no '$1' here" >&2
        options_usage
        return 2
    fi
    MAIA_INSTALL_IMPORT="${MAIA_INSTALL_IMPORT:-}${MAIA_INSTALL_IMPORT:+
}$_ip"
    export MAIA_INSTALL_IMPORT
}

# options_save_usage: what --import-save takes
options_save_usage() {
    echo "--import-save takes a folder first, and then the old hosts, as you@old-host, or" >&2
    echo "you@old-host/JAIL for a FreeBSD jail:" >&2
    echo "  ./install --import-save /root/exports you@web1 you@mx1" >&2
    options_usage
}
# options_save_to FOLDER: where --import-save puts what it fetches
options_save_to() {
    case "$1" in
    "" | ssh://* | -*) options_save_usage; return 2 ;;
    /*) opt_save=$1 ;;
    *) opt_save=${MAIA_INSTALL_FROM:-$PWD}/$1 ;;
    esac
    if [ -d "$opt_save" ]; then return 0; fi
    # (a login, and no folder before it)
    case "$1" in *@*) options_save_usage; return 2 ;; esac
    if [ -e "$opt_save" ]; then
        echo "--import-save takes a folder first: $opt_save is none" >&2
        options_usage
        return 2
    fi
}
# options_save LOGIN: one more old host to fetch from
options_save() {
    case "$1" in
    ssh://?*) _ip=$1 ;;
    /* | @*) _ip= ;;
    *@?*) _ip=ssh://$1 ;;
    *) _ip= ;;
    esac
    if [ -z "$_ip" ]; then
        echo "'$1' is no login on an old host" >&2
        options_save_usage
        return 2
    fi
    opt_save_from="$opt_save_from${opt_save_from:+
}$_ip"
}

# options_do: for show-roles, check, cron, import-save, import-db and
# sa-channels, which need no installer: done, and its status is theirs. (help and which are the caller's to do.)
# sa-channels on a host that has no Maia, or with --rescue, is an install
# with the channels: opt_do is install then, and the caller goes on.
options_do() {
    case "$opt_do" in
    show-roles)
        if sh ./upgrade/maia-upgrade.sh --installed; then
            echo "The roles found on this host:"
            echo
            sh ./upgrade/maia-upgrade.sh --show-roles
        else
            echo "No Maia Mailguard was found on this host: it has none of its roles."
        fi
        ;;
    check)
        if sh ./upgrade/maia-upgrade.sh --installed; then
            sh ./upgrade/maia-upgrade.sh --check
        else
            echo "No Maia Mailguard was found on this host: there is nothing to check." >&2
            return 3
        fi
        ;;
    cron) sh ./upgrade/maia-upgrade.sh --cron ;;
    import-save) sh ./frontend/import-save.sh "$opt_save" "$opt_save_from" ;;
    import-db) sh ./frontend/import-db-run.sh ;;
    sa-channels)
        if [ "${MAIA_INSTALL_RESCUE:-0}" != 1 ] && sh ./upgrade/maia-upgrade.sh --installed; then
            _chs=0
            # shellcheck disable=SC2086
            if [ -n "$opt_channels_remove" ]; then sh ./frontend/sa-channels.sh remove $opt_channels_remove || _chs=$?; fi
            # shellcheck disable=SC2086
            if [ -n "$opt_channels_add" ]; then sh ./frontend/sa-channels.sh add $opt_channels_add || _chs=$?; fi
            return "$_chs"
        fi
        if [ -z "$opt_channels_add" ]; then
            echo "No Maia Mailguard was found on this host: there is no channel to remove." >&2
            return 1
        fi
        MAIA_SA_CHANNELS=$opt_channels_add
        export MAIA_SA_CHANNELS
        opt_do=install
        ;;
    esac
}
