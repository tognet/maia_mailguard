#!/bin/sh
# tests/import/settings.sh
#
# What ./install --import does with an old site's settings, without installing
# anything: old configuration files (tests/import/old-config.sh) into the ones
# that process-changes.sh writes for this host; the mail templates, the crontab
# and SpamAssassin's files. And whether frontend/import-defaults.txt has the
# values of this version's own files.
#
# Run as root, from anywhere. SpamAssassin's part needs SpamAssassin.
top=$(cd "$(dirname "$0")/../.." && pwd)
cd "$top" || exit 2
failed=0
note() { printf '\n=== %s\n' "$*"; }
good() { echo "ok   - $*"; }
bad() { echo "FAIL - $*"; failed=1; }
case "$(uname -s)" in
FreeBSD) os=freebsd ;;
OpenBSD) os=openbsd ;;
NetBSD) os=netbsd ;;
*) os=linux ;;
esac
# (on Linux they are scripts of bash)
if [ "$os" = linux ]; then shell=bash; else shell=sh; fi
work=$(mktemp -d "${TMPDIR:-/tmp}/maia-settings-test.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
tab=$(printf '\t')

note "the values that Maia's own files have"
for f in linux/cfg_tpl freebsd/cfg_template openbsd/cfg_tpl netbsd/cfg_tpl; do
    for k in maiad.conf maia.conf config.php; do
        case "$k" in maiad.conf) role=maiad ;; maia.conf) role=maia ;; *) role=web ;; esac
        awk -f frontend/import-conf.awk -v mode=defaults role=$role "$f/$k.tmpl" | sort -u >"$work/has"
        grep -v -x -F -f frontend/import-defaults.txt "$work/has" >"$work/missing"
        if [ -s "$work/has" ] && [ ! -s "$work/missing" ]; then good "$f/$k.tmpl: frontend/import-defaults.txt has them all"
        else bad "$f/$k.tmpl: add these lines to frontend/import-defaults.txt:"; cat "$work/missing"; fi
    done
done

# --- a folder like the one an installer runs in, and the exports
for d in frontend linux freebsd openbsd netbsd upgrade files php maia_templates; do ln -s "$top/$d" "$work/$d"; done
cd "$work" || exit 2
MAIA_IMPORT_HOME=$work/home/maia-import
export MAIA_IMPORT_HOME
. "./$os/scripts/installer-lib.sh"
. ./frontend/import.sh
# settings_of KIND HOST [LINES]: an old host's files, as an import has them, and
# this host's made with them. LINES go into installer.tmpl.
settings_of() {
    rm -rf home; mkdir -p "home/maia-import/$2"
    [ -d "old-$1" ] || sh "$top/tests/import/old-config.sh" "$work/old-$1" "$1"
    cp -R "old-$1/." "home/maia-import/$2/"
    [ -z "${more_of:-}" ] || printf '%s\n' "$more_of" >>"home/maia-import/$2/${more_in:-maiad.conf}"
    printf 'format\t1\nhost\t%s\nparts\tscan,mx,web,cron\n' "$2" >"home/maia-import/$2/manifest"
    for r in filter maia web database; do printf '%s\t%s\n' "$r" "$2"; done >home/maia-import/used
    printf 'HOST=mx\nFQDN=mx.example.org\nDOMAIN=example.org\nDBSERVER=newdb\nDBUSER=newuser\nDBNAME=newmaia\nMAIAPASS=newpw\nWEBSRV=web.example.org\nPARTS=mx scan web cron\nDBTYPE=mysql\nIMPORT=%s\n%b' \
        "$MAIA_IMPORT_HOME" "${3:-}" >installer.tmpl
    "$shell" "./$os/scripts/process-changes.sh" >said 2>&1
    status=$?
}
has() { grep -F -e "$2" "$1" >/dev/null; }
# (the setting NAME of FILE, all that is said of it, without comments)
now() { grep -E "^[[:space:]]*\\$2[[:space:]]*=" "$1" | sed 's/^[[:space:]]*//'; }
left() { grep -E "^    $(echo "$1" | sed 's/^\$/[$]/') .*$2" "$MAIA_IMPORT_HOME/report.txt" >/dev/null; }

note "FreeBSD's port of 1.0.4: PostgreSQL, IMAP logins, mail stored encrypted"
settings_of freebsd-1.0.4 mx2.example.net
if [ "$status" = 0 ] && [ "$(now maiad.conf '$MAXFILES')" = '$MAXFILES = 3000;' ] && [ "$(now maiad.conf '$sa_spam_subject_tag')" = "\$sa_spam_subject_tag = '[SPAM] ';" ] \
    && has maiad.conf '# (from mx2.example.net)' && has maiad.conf "this site's own list" && [ "$(now maiad.conf '@local_domains_acl')" = '@local_domains_acl = qw( .example.net .example.org );' ]; then
    good "maiad.conf has what the site had set, each once, in its place"
else bad "maiad.conf (status $status):"; cat said; diff "$os"/cfg_t*/maiad.conf.tmpl maiad.conf; fi
if has maiad.conf newmaia && ! has maiad.conf sql1.example.net && [ "$(now maiad.conf '$mydomain')" = "\$mydomain = 'example.org';" ] && ! grep '^[^#]*this_site_only' maiad.conf >/dev/null \
    && ! grep "^[^#]*'vscan'" "$([ "$os" = freebsd ] && echo said || echo maiad.conf)" >/dev/null; then
    good "and this host's own database, names, account and places; nothing that maiad does not know"
else bad "what must stay this host's own in maiad.conf:"; diff "$os"/cfg_t*/maiad.conf.tmpl maiad.conf; fi
if left '$max_servers' 'memory of this host. It was: 6' && left '$this_site_only' 'no such setting' && left 'read_hash\(\)' 'reads a file of the old host' && left '@inet_acl' '192.0.2.25'; then
    good "what is left out is in the report, with the reason and what it was"
else bad "the report:"; cat "$MAIA_IMPORT_HOME/report.txt"; fi
if [ "$(now maia.conf '$auth_method')" = "\$auth_method = 'imap';" ] && [ "$(now maia.conf '$autolearn_ham_threshold')" = '$autolearn_ham_threshold = -5;' ] \
    && [ "$(now maia.conf '$workers')" = '$workers = 4;' ] && has maia.conf newmaia && [ "$(now maia.conf '$base_url')" = "\$base_url = 'http://web.example.org/maia/';" ] && perl -c ./maia.conf >/dev/null 2>&1; then
    good "maia.conf too"
else bad "maia.conf:"; diff "$os"/cfg_t*/maia.conf.tmpl maia.conf; fi
if now config.php '$auth_imap_host' | grep mail.example.net >/dev/null && now config.php '$default_display_language' | grep '"de"' >/dev/null && has config.php "date_default_timezone_set('America/New_York');" \
    && ! grep '^[^/]*Los_Angeles' config.php >/dev/null && has config.php newmaia && ! has config.php sql1; then
    good "config.php: the logins, the language, the time zone"
else bad "config.php:"; diff "$os"/cfg_t*/config.php.tmpl config.php; fi
if left '$chart_font' 'not on this host' && ! grep '^[^/]*site.ttf' config.php >/dev/null; then good "a file that is not here is not named"; else bad "a font of the old host's:"; grep chart_font config.php; fi
_kp=$(maia_conf_dir)/blowfish.key
if [ "$(now maiad.conf '$key_file')" = "\$key_file = '$_kp';" ] && [ "$(now maia.conf '$key_file')" = "\$key_file = '$_kp';" ] && [ "$(cat "$MAIA_IMPORT_HOME/key")" = "$MAIA_IMPORT_HOME/mx2.example.net/blowfish.key" ]; then
    good "the key of the mail stored encrypted is named where it goes"
else bad "the key:"; grep key_file maiad.conf maia.conf; fi
if command -v php >/dev/null 2>&1; then if php -l config.php >/dev/null 2>&1; then good "PHP reads config.php"; else bad "config.php:"; php -l config.php; fi; fi

note "1.0.2 of 2008, with a key that is not in the export; and mailboxes here"
rm -rf old-debian-1.0.2; sh "$top/tests/import/old-config.sh" "$work/old-debian-1.0.2" debian-1.0.2; rm -f old-debian-1.0.2/blowfish.key
settings_of debian-1.0.2 mail.example.org
if [ "$status" = 0 ] && [ "$(now maiad.conf '$sa_kill_level_deflt')" = '$sa_kill_level_deflt = 7.5;' ] && [ -s "$MAIA_IMPORT_HOME/key-missing" ] && ! grep '^[^#]*blowfish' maiad.conf >/dev/null \
    && has "$MAIA_IMPORT_HOME/report.txt" "cannot be read without it"; then
    good "amavisd.conf is read as maiad.conf, and a missing key is said and not named"
else bad "1.0.2 (status $status):"; cat said "$MAIA_IMPORT_HOME/report.txt"; fi
more_of='and one byte more'; more_in=blowfish.key settings_of debian-1.0.2 mail.example.org
# (they stay set after a function in some shells)
unset more_of more_in
if [ "$status" = 0 ] && ! grep '^[^#]*blowfish' maiad.conf >/dev/null && [ ! -e "$MAIA_IMPORT_HOME/key" ] && has "$MAIA_IMPORT_HOME/report.txt" "is not 56 bytes long"; then
    good "nor one that maiad would not start with"
else bad "a key that is too long (status $status):"; cat said "$MAIA_IMPORT_HOME/report.txt"; grep key_file maiad.conf; fi
settings_of freebsd-1.0.4 mx2.example.net 'DELIVERY=local\n'
if [ "$status" = 0 ] && now config.php '$auth_imap_host' | grep 127.0.0.1 >/dev/null && ! has config.php mail.example.net && left '$auth_imap_host' 'mailboxes of this host'; then
    good "with mailboxes on this host, people log in with these"
else bad "logins with mailboxes here (status $status):"; grep auth_ config.php; fi

note "what is not plain"
settings_of syntax old.example.com
if [ "$status" = 0 ] && has maiad.conf "a;b # not a comment" && has maiad.conf "qr'\\bEICAR\\b'i => 0" && has maiad.conf "Line one; still the text" && has maiad.conf '.a.example .b.example' && has config.php "'ldap.example'"; then
    good "lists over several lines, and texts with quotes, comments and semicolons in them"
else bad "the odd ones (status $status):"; cat said; cat maiad.conf | tail -n 40; fi
# (a setting that Perl cannot read, among others that it can)
more_of='$MAXLEVELS = 33;
$sa_tag2_level_deflt = undefined_function_of_the_site($nowhere);
$MAXFILES = 4444;' settings_of debian-1.0.2 mail.example.org
if [ "$status" = 0 ] && [ "$(now maiad.conf '$MAXLEVELS')" = '$MAXLEVELS = 33;' ] && [ "$(now maiad.conf '$MAXFILES')" = '$MAXFILES = 4444;' ] && ! has maiad.conf undefined_function && left '$sa_tag2_level_deflt' 'cannot read it'; then
    good "one that Perl cannot read is left out, and the others are not"
else bad "a setting that cannot be read (status $status):"; cat said; grep -n 'MAX\|tag2' maiad.conf; cat "$MAIA_IMPORT_HOME/report.txt"; fi
unset more_of

note "the crontab"
jobs() { printf '%b' "$1" | awk -f "$top/frontend/import-cron.awk" | tr '\n' ' '; }
[ "$(jobs 'on\t/etc/crontab\t30 8 * * 1,4 root /x/send-quarantine-reminders.pl\noff\t/etc/crontab\t5 11 * * * /x/send-quarantine-digests.pl\n')" = "digests=off reminders=30 8 * * 1,4 " ] \
    && [ "$(jobs 'on\t/c\t15 6 * * * /usr/local/bin/nightly\non\t/usr/local/bin/nightly, which it runs\t/x/send_quarantine_digests.pl\non\t/usr/local/bin/nightly, which it runs\t/x/send-quarantine-reminders.pl --all\n')" = "digests=on reminders=15 6 * * * " ] \
    && [ "$(jobs 'on\t/c\t5 * * * * /x/process-quarantine.pl\n')" = "digests=off reminders=off " ] \
    && good "whether digests and reminders went out, and when, by themselves or from a script" || bad "the old jobs: $(jobs 'on\t/etc/crontab\t30 8 * * 1,4 root /x/send-quarantine-reminders.pl\n')"
(
    mkdir -p cronbin; printf '#!/bin/sh\nif [ "$3" = -l ]; then cat "%s/tab"; else cp "$3" "%s/tab"; fi\n' "$work" "$work" >cronbin/crontab; chmod 755 cronbin/crontab
    PATH=$work/cronbin:$PATH
    cron_values; cron_state=added; cron_block >tab
    mkdir -p home/maia-import/web1; printf 'on\t/c\t45 8 * * 1 /x/send-quarantine-reminders.pl\n' >home/maia-import/web1/cron
    printf 'cron\tweb1\n' >>home/maia-import/used
    import_in=$import_home; import_report=$import_home/report.txt
    # (on the old one's own database: nothing has to wait)
    cp installer.tmpl tmpl.cron; echo IMPORT_DB=keep >>installer.tmpl
    import_cron >said
    if grep "^45 8 \* \* 1$tab.*send-quarantine-reminders" tab >/dev/null && grep "^#5 11,17.*send-quarantine-digests" tab >/dev/null && grep "^3 \* \* \* \*$tab.*process-quarantine" tab >/dev/null \
        && [ "$(grep -c '^[0-9*]' tab)" = 5 ]; then good "the new crontab: reminders when they went out, no digests as there were none, and the upkeep as it is"
    else bad "the new crontab:"; cat tab said; fi
    # with a database of its own, what mails people waits until the switch
    tab_of() { cp tmpl.cron installer.tmpl; [ -z "$1" ] || echo "$1" >>installer.tmpl; cron_block >tab; import_cron >said; }
    tab_of IMPORT_DB=copy
    if grep "^#held: 45 8 \* \* 1$tab.*send-quarantine-reminders" tab >/dev/null && grep "^#5 11,17.*send-quarantine-digests" tab >/dev/null && [ "$(grep -c '^[0-9*]' tab)" = 4 ] \
        && [ "$(grep -c '^# Held back until the new hosts take over' tab)" = 1 ] && import_mail_held && ! import_mail_held unknown && grep "they wait until the new hosts take over" said >/dev/null; then good "with a copy of the database, the reminders wait"
    else bad "the crontab with a copy:"; cat tab said; fi
    import_mail_on yes yes
    if grep "^45 8 \* \* 1$tab.*send-quarantine-reminders" tab >/dev/null && grep "^#5 11,17.*send-quarantine-digests" tab >/dev/null && ! grep -i held tab >/dev/null && ! import_mail_held; then good "and are sent once the new hosts have taken over"
    else bad "the crontab after the switch:"; cat tab; fi
    printf 'on\t/c\t5 11 * * * /x/send-quarantine-digests.pl\n' >home/maia-import/web1/cron
    tab_of ""
    if grep "^#held: 5 11,17.*send-quarantine-digests" tab >/dev/null && grep "^#9 21 .*send-quarantine-reminders" tab >/dev/null; then good "digests too, on a host that joins with a new database"
    else bad "the crontab of a host that joins:"; cat tab said; fi
    printf 'cron\tweb1\n' >used.cron; grep -v '^cron' home/maia-import/used >used.none; cp used.none home/maia-import/used
    tab_of IMPORT_DB=copy
    if grep "^#held: 5 11,17.*digests" tab >/dev/null && grep "^#held: 9 21 .*reminders" tab >/dev/null && import_mail_held unknown && grep "no export says" said >/dev/null; then good "where no export tells of either, both wait"
    else bad "the crontab without an export of it:"; cat tab said; fi
    cp tab tab.held
    import_mail_on yes no
    cron_block >tab.plain
    if cmp -s tab tab.plain; then good "with digests alone turned on, it is as on any new host"
    else bad "digests alone:"; diff tab.plain tab; fi
    cp tab.held tab; import_mail_on no no
    if grep "^#5 11,17.*digests" tab >/dev/null && grep "^#9 21 .*reminders" tab >/dev/null && ! import_mail_held; then good "or neither"
    else bad "neither:"; cat tab; fi
    tab_of IMPORT_DB=keep
    if cmp -s tab tab.plain; then good "on the old one's own database, it is as on any new host then"
    else bad "the old one's own database, without an export of its jobs:"; cat tab; fi
    cp tmpl.cron installer.tmpl
    [ "$failed" = 0 ]
) || failed=1

note "the mail templates"
(
    mkdir -p conf tpl; cp maia_templates/*.tpl tpl/
    maia_conf_dir() { echo "$work/conf"; }
    printf '$template_dir = "%s/tpl/";\n' "$work" >conf/maia.conf
    t=home/maia-import/web1/templates; mkdir -p "$t"
    printf 'templates\tweb1\n' >>home/maia-import/used
    printf 'mine\n' >"$t/reminder.tpl"; printf 'other\n' >"$t/welcome.tpl"; printf 'old digest\n' >"$t/digest.tpl"
    (cd "$top" && git show 58527e3:maia_templates/newuser.tpl) >"$t/newuser.tpl" 2>/dev/null || cp maia_templates/newuser.tpl "$t/newuser.tpl"
    import_in=$import_home; import_report=$import_home/report.txt
    import_templates >said
    if [ "$(cat tpl/reminder.tpl)" = mine ] && cmp -s tpl/reminder.tpl.pkgnew maia_templates/reminder.tpl && cmp -s tpl/newuser.tpl maia_templates/newuser.tpl && [ ! -f tpl/newuser.tpl.pkgnew ] \
        && cmp -s tpl/digest.tpl maia_templates/digest.tpl && [ "$(cat tpl/digest.tpl.web1)" = "old digest" ] && [ ! -f tpl/welcome.tpl ]; then
        good "one that the site changed is used; an old one of Maia's own, one of no use, and a digest of before 1.05 are not"
    else bad "the templates:"; ls tpl; cat said; fi
    [ "$failed" = 0 ]
) || failed=1

if command -v spamassassin >/dev/null 2>&1; then
    note "SpamAssassin's files"
    mkdir sa-etc sa-old sa-rules
    printf 'body BASE_RULE /base/\nscore BASE_RULE 1\n' >sa-rules/10_base.cf
    cp /etc/spamassassin/*.pre sa-etc/ 2>/dev/null || cp /etc/mail/spamassassin/*.pre sa-etc/ 2>/dev/null || cp /usr/local/etc/mail/spamassassin/*.pre sa-etc/
    printf '# as it came\n' >sa-etc/local.cf; printf 'bayes_auto_learn 0\n' >sa-etc/clamav.cf
    printf 'required_score 6.5\nbayes_sql_dsn DBI:mysql:maia:localhost\nbayes_sql_password secret\ndns_server 192.0.2.53\nno_such_setting 1\nscore NO_SUCH_RULE_HERE 3\nheader SITE_RULE Subject =~ /site/\ndescribe SITE_RULE the site has its own\nscore SITE_RULE 2.5\n' >sa-old/local.cf
    printf 'loadplugin Mail::SpamAssassin::Plugin::NoSuchOne\n' >sa-old/init.pre
    printf 'score X 1\n' >sa-old/clamav.cf; printf 'header SITE_TWO Subject =~ /two/\nscore SITE_TWO 1\n' >sa-old/site.cf; printf 'old\n' >sa-old/local.cf.bak
    perl frontend/import-sa.pl --etc sa-etc --out sa-new --report sa-report --rules sa-rules sa-old >sa-files 2>said
    status=$?
    if [ "$status" = 0 ] && [ "$(sort sa-files | tr '\n' ' ')" = "local.cf site.cf " ] && has sa-new/local.cf 'required_score 6.5' && has sa-new/local.cf 'score SITE_RULE 2.5' && ! grep -r -e secret -e no_such_setting -e NO_SUCH_RULE -e 192.0.2.53 sa-new >/dev/null; then
        good "what the site had set comes along; the old database, resolver, and what SpamAssassin cannot read do not"
    else bad "SpamAssassin's files (status $status):"; cat sa-files said sa-report; cat sa-new/local.cf; fi
    if has sa-report "NoSuchOne" && has sa-report "there is no rule NO_SUCH_RULE_HERE" && has sa-report "clamav.cf" && ! has sa-report secret; then good "and the report says what and why"; else bad "the report on SpamAssassin's files:"; cat sa-report; fi
fi

echo
if [ "$failed" = 0 ]; then echo "All of it passed."; else echo "Something failed."; exit 1; fi
