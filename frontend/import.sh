# frontend/import.sh: the settings of an earlier Maia Mailguard, as maia-export
# packed them on its hosts, for a new install (./install --import, docs/
# import.txt). Read by frontend/questions.sh, by get-info.sh for an unattended
# install, and by what puts them in place later, from the top of the source
# tree. It needs installer-lib.sh's functions.
#
# What was exported is read as text: nothing in it is run. An export is a file
# that somebody brought here, so it is unpacked with care.
#
# It is kept, for root alone, in import_home until the install is done with it
# and somebody deletes it:
#
#   HOST/            what was exported there: manifest, maiad.conf or
#                    amavisd.conf, maia.conf, config.php, postfix/,
#                    spamassassin/, templates/, cron, database
#   HOST/archive     the export file's path, where it has a dump of the database
#   used             which host's each part is: "filter HOST", a tab between;
#                    filter, maia, web, postfix, spamassassin, templates, cron,
#                    database
#   domains          DOMAIN, ROUTE, NOTE: of all its mail servers together
#   text             what their Postfix had that is not taken over
import_home=${MAIA_IMPORT_HOME:-/var/backups/maia-import}
import_tab=$(printf '\t')
import_in=

# import_wanted: this install takes over an earlier Maia (installer.tmpl)
import_wanted() { [ -n "$(tmpl IMPORT)" ] && [ -f "$import_home/used" ]; }

# import_fact HOST NAME: from its manifest
import_fact() { sed -n "s/^$2$import_tab//p" "$import_in/$1/manifest" 2>/dev/null | head -n 1; }
# import_db HOST NAME: how its database was reached
import_db() { sed -n "s/^$2$import_tab//p" "$import_in/$1/database" 2>/dev/null | head -n 1; }
# import_of ROLE: the host whose files count for it, or nothing
import_of() { sed -n "s/^$1$import_tab//p" "$import_in/used" 2>/dev/null | head -n 1; }
# import_setting FILE NAME: a plain value that a line of Perl or PHP gives it
import_setting() {
    sed -n "s/^[ $import_tab]*\\\$$2[ $import_tab]*=[ $import_tab]*[\"']\\{0,1\\}\\([^\"';]*\\)[\"']\\{0,1\\}[ $import_tab]*;.*/\\1/p" "$1" 2>/dev/null | tail -n 1
}
# import_filter HOST: its scanner's configuration, under either name
import_filter() {
    for _if in maiad.conf amavisd.conf; do
        if [ -f "$import_in/$1/$_if" ]; then echo "$import_in/$1/$_if"; return 0; fi
    done
    return 1
}
# import_file ROLE HOST: its file or folder for that, if it has one
import_file() {
    case "$1" in
    filter) import_filter "$2"; return ;;
    maia) _if=maia.conf ;;
    web) _if=config.php ;;
    postfix) _if=postfix/postconf-n ;;
    *) _if=$1 ;;
    esac
    [ -e "$import_in/$2/$_if" ] && echo "$import_in/$2/$_if"
}
# import_parts_words PARTS: scan,mx in words
import_parts_words() {
    _iw=
    for _ip in $(echo "$1" | tr ',' ' '); do
        case "$_ip" in
        scan) _ip="scanner" ;;
        mx) _ip="mail server" ;;
        web) _ip="web interface" ;;
        cron) _ip="maintenance jobs" ;;
        esac
        _iw="$_iw${_iw:+, }$_ip"
    done
    printf '%s' "$_iw"
}

# import_done: the temporary folder goes
import_done() {
    if [ -n "$import_in" ] && [ "$import_in" != "$import_home" ] && [ -d "$import_in" ]; then rm -rf "${import_in:?}"; fi
}

# import_extract FILE DIR LIST: the names in LIST, from FILE, into DIR, for root
# alone. LIST has all but the dump of the database.
import_extract() (
    umask 077
    _file=$1 _dir=$2 _list=$3
    set --
    if [ "$(uname -s)" = OpenBSD ]; then
        # (its tar takes no names from an archive that begins with their
        # folder, and leaves out what a substitution takes the name of)
        set -- -s '#^.*/database\.sql\.gz$##'
    else
        while IFS= read -r _n; do set -- "$@" "$_n"; done <"$_list"
    fi
    cd "$_dir" || exit 1
    gzip -dc <"$_file" | tar -x -f - "$@" || exit 1
    chown -R 0:0 . 2>/dev/null
    chmod -R go-rwx .
)
# import_unpack FILE: into import_in/HOST. Only a file of maia-export's own
# making: one folder at its top, plain files and folders in it, and no way out
# of it. Status 1 with $problem.
import_unpack() {
    _names=$import_in/.names
    if ! gzip -dc <"$1" 2>/dev/null | tar tf - >"$_names" 2>/dev/null || [ ! -s "$_names" ]; then
        problem="$1 is not a file that maia-export wrote: it cannot be unpacked."
        return 1
    fi
    _top=$(sed -n '1s,/.*,,p' "$_names")
    [ -n "$_top" ] || _top=$(sed -n 1p "$_names")
    _host=${_top#maia-export-}
    # (every name in that folder, none with ".." in it, and nothing but plain
    # files and folders)
    if [ "$_host" = "$_top" ] || ! import_host_ok "$_host" || awk -v top="$_top" '
            { sub(/\/$/, "") }
            $0 != top && index($0, top "/") != 1 { bad = 1 }
            ("/" $0 "/") ~ /\/\.\.\// { bad = 1 }
            END { exit !bad }' "$_names" \
        || gzip -dc <"$1" | tar tvf - 2>/dev/null | grep -v '^[-d]' >/dev/null; then
        problem="$1 is not a file that maia-export wrote: it holds something else."
        return 1
    fi
    _to=$import_in/.unpack
    rm -rf "${_to:?}"
    mkdir "$_to" || { problem="$import_in cannot be written to."; return 1; }
    # (without the dump, which can be large: it is taken out when it is needed)
    grep -v -e '/$' -e '/database\.sql\.gz$' "$_names" >"$_names.take"
    if ! import_extract "$1" "$_to" "$_names.take" 2>"$_names.said" || [ ! -f "$_to/$_top/manifest" ]; then
        problem="$1 could not be unpacked in ${TMPDIR:-/tmp}: $(tail -n 1 "$_names.said")"
        return 1
    fi
    if grep '/database\.sql\.gz$' "$_names" >/dev/null; then printf '%s\n' "$1" >"$_to/$_top/archive"; fi
    import_take "$_to/$_top" "$_host" "$1"
}
# import_host_ok NAME: a name that maia-export gives a host
import_host_ok() {
    case "$1" in
    "" | *[!A-Za-z0-9.-]* | .* | -*) return 1 ;;
    esac
}
# import_take FOLDER HOST FROM: that host's, beside the others. Of two exports
# of one host, the later one counts.
import_take() {
    if [ -n "$(find "$1" ! -type f ! -type d)" ]; then
        problem="$3 is not what maia-export wrote: it holds something else."
        return 1
    fi
    _format=$(sed -n "s/^format$import_tab//p" "$1/manifest" | head -n 1)
    if [ "$_format" != 1 ]; then
        problem="$3 was written by a newer maia-export than this Maia Mailguard knows (format ${_format:-unknown}). A newer Maia Mailguard reads it."
        return 1
    fi
    if [ -d "$import_in/$2" ]; then
        _was=$(import_fact "$2" date)
        _is=$(sed -n "s/^date$import_tab//p" "$1/manifest" | head -n 1)
        if [ "$(printf '%s\n%s\n' "$_was" "$_is" | sort | tail -n 1)" = "$_was" ]; then
            import_twice="$import_twice $2"
            return 0
        fi
        rm -rf "${import_in:?}/$2"
        import_twice="$import_twice $2"
    fi
    mv "$1" "$import_in/$2" || { problem="$import_in cannot be written to."; return 1; }
}

# import_open PATHS: the exports in these (a file of maia-export's, or a folder
# with such files, a line each), unpacked into a folder of their own.
# import_hosts are the hosts then. Status 1 with $problem.
import_open() {
    import_hosts= import_twice=
    import_in=$(mktemp -d "${TMPDIR:-/tmp}/maia-import.XXXXXX") || { problem="No temporary folder could be made."; return 1; }
    printf '%s\n' "$1" >"$import_in/.paths"
    while IFS= read -r _path <&3; do
        [ -n "$_path" ] || continue
        if [ -f "$_path" ]; then
            import_unpack "$_path" || return 1
            continue
        fi
        _some=0
        for _f in "$_path"/maia-export-*.tar.gz; do
            [ -f "$_f" ] || continue
            _some=1
            import_unpack "$_f" || return 1
        done
        # (unpacked already: by an install that did not finish)
        for _f in "$_path"/*/manifest "$_path"/manifest; do
            [ -f "$_f" ] || continue
            _f=${_f%/manifest}
            _h=$(sed -n "s/^host$import_tab//p" "$_f/manifest" | head -n 1)
            import_host_ok "$_h" || continue
            _some=1
            rm -rf "$import_in/.unpack"
            mkdir "$import_in/.unpack" && cp -R "$_f" "$import_in/.unpack/it" || { problem="$_f could not be read."; return 1; }
            import_take "$import_in/.unpack/it" "$_h" "$_f" || return 1
        done
        if [ "$_some" = 0 ]; then
            problem="There is no file of maia-export's in $_path (maia-export-HOST-DATE.tar.gz). Run maia-export on each of the old hosts, and put what it writes there."
            return 1
        fi
    done 3<"$import_in/.paths"
    rm -rf "$import_in/.unpack" "$import_in"/.names* "$import_in/.paths"
    for _f in "$import_in"/*/manifest; do
        [ -f "$_f" ] || continue
        _h=${_f%/manifest}
        import_hosts="$import_hosts${import_hosts:+ }${_h##*/}"
    done
    [ -n "$import_hosts" ] || { problem="There was nothing to import."; return 1; }
    chmod 700 "$import_in"
}

# import_differ: the hosts that have the same part of Maia, set up differently
import_differ() {
    _differ=
    for _role in filter maia web postfix spamassassin templates; do
        _first= _firsth=
        for _h in $import_hosts; do
            _this=$(import_file "$_role" "$_h") || continue
            if [ -z "$_first" ]; then _first=$_this _firsth=$_h; continue; fi
            [ "$_role" = postfix ] && _this=${_this%/*} && _that=${_first%/*} || _that=$_first
            diff -r "$_that" "$_this" >/dev/null 2>&1 && continue
            for _d in "$_firsth" "$_h"; do
                case " $_differ " in *" $_d "*) ;; *) _differ="$_differ${_differ:+ }$_d" ;; esac
            done
        done
    done
    echo "$_differ"
}
# import_use FIRST: which host's each part is: FIRST's, where it has the part,
# and else the next one's. The database's details are one host's, whole: that
# of a part that is in use, the scripts' first.
import_use() {
    _order=$1
    for _h in $import_hosts; do [ "$_h" = "$1" ] || _order="$_order $_h"; done
    : >"$import_in/used"
    for _role in filter maia web postfix spamassassin templates cron; do
        for _h in $_order; do
            import_file "$_role" "$_h" >/dev/null || continue
            printf '%s\t%s\n' "$_role" "$_h" >>"$import_in/used"
            break
        done
    done
    for _h in $(import_of maia) $(import_of filter) $(import_of web) $_order; do
        [ -n "$(import_db "$_h" type)" ] || continue
        printf 'database\t%s\n' "$_h" >>"$import_in/used"
        break
    done
    import_postfix "$_order"
}
# import_postfix HOSTS: the domains of all mail servers, the first one's route
# for each, and what else they had
import_postfix() {
    : >"$import_in/domains.all"
    : >"$import_in/text"
    for _h in $1; do
        [ -f "$import_in/$_h/postfix/postconf-n" ] || continue
        _o=$import_in/.postfix
        rm -rf "${_o:?}"
        mkdir "$_o"
        LC_ALL=C awk -f ./frontend/import-postfix.awk -v base="$import_in/$_h/postfix" -v out="$_o" -v host="$_h" </dev/null
        [ ! -f "$_o/domains" ] || cat "$_o/domains" >>"$import_in/domains.all"
        if [ -s "$_o/text" ]; then { echo "$_h:"; cat "$_o/text"; } >>"$import_in/text"; fi
        rm -rf "${_o:?}"
    done
    awk -F '\t' '!seen[$1]++' "$import_in/domains.all" >"$import_in/domains"
    rm -f "$import_in/domains.all"
    [ -s "$import_in/domains" ] || rm -f "$import_in/domains"
    [ -s "$import_in/text" ] || rm -f "$import_in/text"
}

# import_db_is HOST: the database it used, in short: NAME on SERVER
import_db_is() {
    [ -n "$1" ] && [ -n "$(import_db "$1" type)" ] || return 0
    _ds=$(import_db "$1" host)
    case "$_ds" in "" | localhost | 127.* | ::1 | /*) _ds=$1 ;; esac
    echo "$(import_db "$1" name) on $_ds"
}
# import_answers: what the old hosts say to the installer's questions, as
# proposals; empty where they say nothing
import_answers() {
    imp_layout= imp_websrv= imp_weburl= imp_maildomain= imp_delivery= imp_nexthop= imp_domains=0
    imp_dbtype= imp_dbserver= imp_dbport= imp_dbname= imp_dbuser= imp_dbpass= imp_dbhere=0 imp_dump= imp_pool= imp_mxname=
    # the parts: those of the old host by this one's name, or of all together
    _all=
    for _h in $import_hosts; do
        _p=$(import_fact "$_h" parts)
        case "$(hostname 2>/dev/null)" in "$_h" | "${_h%%.*}") _all=$_p; break ;; esac
        _all="$_all${_all:+,}$_p"
    done
    case ",$_all," in
    *,web,*) case ",$_all," in *,mx,* | *,scan,*) imp_layout=all ;; *) imp_layout=web ;; esac ;;
    *,mx,* | *,scan,*) imp_layout=mxscan ;;
    esac
    # the mail server's name
    _h=$(import_of postfix)
    [ -z "$_h" ] || imp_mxname=$(sed -n 's/^myhostname = //p' "$import_in/$_h/postfix/postconf-n" | head -n 1)
    ok_fqdn "$imp_mxname" 2>/dev/null || imp_mxname=$_h
    # the web interface's address
    _h=$(import_of maia)
    [ -z "$_h" ] || imp_weburl=$(import_setting "$import_in/$_h/maia.conf" base_url)
    imp_websrv=$(printf '%s\n' "$imp_weburl" | sed -n 's,^https\{0,1\}://\([A-Za-z0-9.-]*\).*,\1,p')
    case "$imp_websrv" in *.*) ;; *) imp_websrv= ;; esac
    # (as Maia came, never filled in)
    [ "$imp_websrv" != example.com ] || imp_websrv= imp_weburl=
    # the mail domain: maiad's own, where Postfix took mail for it, or else the
    # first that went to another server
    _h=$(import_of filter)
    _my=
    [ -z "$_h" ] || _my=$(import_setting "$(import_filter "$_h")" mydomain | tr 'A-Z' 'a-z')
    if [ -f "$import_in/domains" ]; then
        imp_domains=$(wc -l <"$import_in/domains" | tr -d ' ')
        if [ -n "$_my" ] && awk -F '\t' -v d="$_my" '$1 == d { f = 1 } END { exit !f }' "$import_in/domains"; then imp_maildomain=$_my
        else imp_maildomain=$(awk -F '\t' '$2 ~ /^smtp:/ && !f { print $1; f = 1 }' "$import_in/domains"); fi
        [ -n "$imp_maildomain" ] || imp_maildomain=$(sed -n '1s/	.*//p' "$import_in/domains")
        _r=$(awk -F '\t' -v d="$imp_maildomain" '$1 == d { print $2; exit }' "$import_in/domains")
        case "$_r" in
        here) imp_delivery=local ;;
        smtp:*)
            imp_delivery=server
            imp_nexthop=$(printf '%s\n' "$_r" | sed -e 's/^smtp://' -e 's/[][]//g' -e 's/:25$//')
            # (an address of IPv6 is no answer here)
            case "$imp_nexthop" in *:*:*) imp_nexthop= ;; esac
            ;;
        esac
    fi
    [ -n "$imp_maildomain" ] || imp_maildomain=$_my
    # a scanner on another host, or several behind one name
    for _h in $import_hosts; do
        _p=$(sed -n "s/^filter_host$import_tab//p" "$import_in/$_h/manifest" | awk -F '\t' '$3 == "other" { printf "%s%s", (n++ ? ", " : ""), $2 }')
        [ -z "$_p" ] || imp_pool="$imp_pool${imp_pool:+; }$_h handed mail to $_p"
    done
    # the database, and hosts that name another one than it
    _h=$(import_of database)
    imp_dbother=
    _is=$(import_db_is "$_h")
    for _d in $import_hosts; do
        _p=$(import_db_is "$_d")
        [ -z "$_p" ] || [ "$_p" = "$_is" ] || imp_dbother="$imp_dbother${imp_dbother:+, }$_d ($_p)"
    done
    [ -z "$imp_dbother" ] || imp_dbother="$_h used the database $_is, and others another one: $imp_dbother"
    if [ -n "$_h" ]; then
        imp_dbtype=$(import_db "$_h" type)
        imp_dbserver=$(import_db "$_h" host)
        imp_dbport=$(import_db "$_h" port)
        imp_dbname=$(import_db "$_h" name)
        imp_dbuser=$(import_db "$_h" user)
        imp_dbpass=$(import_db "$_h" password)
        # ("localhost" is the old host)
        case "$imp_dbserver" in
        "" | localhost | 127.* | ::1 | /*) imp_dbserver=$_h imp_dbhere=1 ;;
        esac
        case "$imp_dbtype:$imp_dbport" in mysql:3306 | pgsql:5432) imp_dbport= ;; esac
        case "$imp_dbtype" in mysql | pgsql) ;; *) imp_dbtype= ;; esac
        # a dump of it, in whichever export
        for _d in $_h $import_hosts; do
            if [ -s "$import_in/$_d/archive" ]; then imp_dump=$_d; break; fi
        done
    fi
}

# import_unattended: an unattended install takes the exports that installer.tmpl
# names (IMPORT=, a file or a folder), or the option --import. Where two hosts
# have a part set up differently, IMPORT_FIRST= names the one that counts.
import_unattended() {
    _src=$(tmpl IMPORT)
    if [ -n "${MAIA_INSTALL_IMPORT:-}" ]; then
        _src=$MAIA_INSTALL_IMPORT
        tmpl_set IMPORT "$import_home"
    fi
    [ -n "$_src" ] || return 0
    # (an install that is started again: they are there)
    [ "$_src" = "$import_home" ] && [ -f "$import_home/used" ] && return 0
    trap import_done EXIT
    import_open "$_src" || { fail "installer.tmpl: IMPORT: $problem"; return 1; }
    _first=$(tmpl IMPORT_FIRST)
    _differ=$(import_differ)
    case " $import_hosts " in
    *" $_first "*) ;;
    *)
        if [ -n "$_first" ]; then
            fail "installer.tmpl: IMPORT_FIRST=$_first is none of the exported hosts: $import_hosts"
            return 1
        fi
        _first=${import_hosts%% *}
        for _h in $_differ; do
            if [ "$(hostname 2>/dev/null)" = "$_h" ]; then _first=$_h _differ=; fi
        done
        if [ -n "$_differ" ]; then
            fail "installer.tmpl: these old hosts have the same part of Maia, set up differently:"
            fail "$_differ. Add a line IMPORT_FIRST= with the one that counts."
            return 1
        fi
        ;;
    esac
    import_use "$_first"
    import_keep || { fail "$import_home cannot be written"; return 1; }
    trap - EXIT
    ok "read what was exported on $(echo "$import_hosts" | sed 's/ /, /g')"
}

# import_keep: from the temporary folder to the one that stays. An earlier
# import's is replaced: it was made from files as well.
import_keep() {
    (
        umask 077
        mkdir -p "${import_home%/*}" && rm -rf "${import_home:?}" && cp -R "$import_in" "$import_home" && chmod -R go-rwx "$import_home"
    ) || return 1
    import_done
    import_in=$import_home
}
