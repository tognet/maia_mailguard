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
#
# An option that is something to do instead of installing is in opt_do:
# help, which (-n), show-roles or cron; else opt_do is install.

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
  --cron          set Maia's maintenance jobs up on this host, and do
                  no more (below)
  --rescue        start over, on a host whose Maia Mailguard is past
                  upgrading (below)

--cron puts Maia's maintenance jobs in the crontab of Maia's account, and
sa-update in root's. It shows the jobs first, and asks. ONE host of a
Maia Mailguard runs them, as a rule the one with the web interface: on
two hosts, every user gets each quarantine digest and reminder twice.
See docs/cronjob.txt.

--rescue is for a host whose Maia Mailguard, or the mail setup around
it, is past upgrading:

  - it shows what it found, then a list to tick: Maia's folders, the
    database server, Maia's database alone, Postfix, Dovecot, ClamAV,
    SpamAssassin, the installer's cron jobs, and the web server. All are
    ticked as it comes but the web server, and the database server where
    it holds other databases than Maia's
  - nothing changes until the word "rescue" is typed
  - the folders and settings that are ticked move to
    /var/backups/maia-rescue-DATE, and are not deleted; their packages
    are removed, and installed as on a new host, with their own settings
    (downloaded first: if they cannot be, nothing changes)
  - Maia's database and its account are dropped (a dump first, if asked
    for); or the whole database server is started over empty, its data
    moved aside: with other databases in it, only after a second word
  - never touched: mailboxes, the mail in Postfix's queue, a database on
    another host; ClamAV's signatures and SpamAssassin's rules are kept
  - then the installer asks its questions, as on a new host

See "Starting over" in docs/upgrade.txt.

The installers in installers/ take the same options, but for -n.
HELP
}

# options_read ARGS: 0 when every option could be used; 2, having said
# which could not, otherwise
options_read() {
    opt_do=install
    _help=0 _which=0 _roles=0 _cron=0
    for _o in "$@"; do
        case "$_o" in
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
        --rescue) MAIA_INSTALL_RESCUE=1; export MAIA_INSTALL_RESCUE ;;
        *)
            echo "unknown option: $_o" >&2
            options_usage
            return 2
            ;;
        esac
    done
    # (one thing to do at a time: the one that changes least)
    if [ "$_help" = 1 ]; then opt_do=help
    elif [ "$_which" = 1 ]; then opt_do=which
    elif [ "$_roles" = 1 ]; then opt_do=show-roles
    elif [ "$_cron" = 1 ]; then opt_do=cron
    fi
    return 0
}

# options_do: for show-roles and cron, which need no installer: done, and
# its status is theirs. (help and which are the caller's to do.)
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
    cron) sh ./upgrade/maia-upgrade.sh --cron ;;
    esac
}
