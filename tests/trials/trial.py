#!/usr/bin/env python3
"""trial.py CHAIN: a person's way through the installer on this host, a fresh
system that is thrown away afterwards, and what came of it. Run as root, from
the top of the source tree. What was asked and answered is in
/tmp/trials/N-NAME.txt, screen by screen; the summary comes last."""
import glob, os, re, shutil, subprocess, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from drive import Person, Q

OS = os.uname().sysname
if OS == "NetBSD":
    os.environ["PATH"] = "/usr/pkg/sbin:/usr/pkg/bin:" + os.environ["PATH"]
if "/usr/local/bin" not in os.environ["PATH"]:
    os.environ["PATH"] += ":/usr/local/sbin:/usr/local/bin"
W = "/tmp/trials"
os.makedirs(W, exist_ok=True)
results, step_no, chain = [], 0, sys.argv[1]
DOMAIN, FQDN = "maia.test", "mx.maia.test"
PW = "a'b\"c\\d$e#f&g!1"
CONF = "/usr/local/etc/maia-mailguard" if OS == "FreeBSD" else "/etc/maia"
SCRIPTS = "/usr/local/share/maia-mailguard/scripts" if OS == "FreeBSD" else "/var/lib/maia/scripts"
ACCT = {"FreeBSD": "vscan", "Linux": "maia"}.get(OS, "_maia")

def out(*a):
    print(*a, flush=True)
def res(good, text):
    results.append((good, "%d. %s" % (step_no, text)))
    out(("ok   - " if good else "FAIL - ") + text)
    return good
def sh(cmd, **kw):
    import signal
    r = subprocess.Popen(["sh", "-c", cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, start_new_session=True, **kw)
    try:
        o = r.communicate(timeout=1200)[0]
    except subprocess.TimeoutExpired:
        res(False, "it did not end in 20 minutes: " + cmd[:160])
        ps = subprocess.run("ps auxwwd 2>/dev/null || ps auxww; for u in postgres _postgresql pgsql; do su -m $u -c \"psql -U postgres -d postgres -x -c 'select pid, state, wait_event_type, wait_event, xact_start, query from pg_stat_activity where datname is not null'\" 2>/dev/null; done; for f in /var/log/maillog; do tail -n 40 $f; done",
                            shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL).stdout.decode("utf-8", "replace")
        show("what runs meanwhile", ps, 260)
        try:
            os.killpg(r.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            o = r.communicate(timeout=30)[0]
        except subprocess.TimeoutExpired as e:
            o = e.stdout or b""
        return 99, o.decode("utf-8", "replace")
    return r.returncode, o.decode("utf-8", "replace")
def show(title, text, most=400):
    out("::group::" + title)
    lines = text.rstrip("\n").split("\n")
    out("\n".join(l[:230] for l in lines[-most:]))
    out("::endgroup::")

# ------------------------------------------------------------------ driving
def person(name, command, questions, menus, expect=0, env=None, limit=5400, when=None, size=(24, 80)):
    """runs COMMAND on a terminal, and says how it went"""
    global step_no
    step_no += 1
    f = "%s/%d-%s.txt" % (W, step_no, re.sub(r"\W+", "-", name))
    out("\n========== %d. %s" % (step_no, name))
    e = dict(env or {})
    questions = list(questions)
    if not any(q.title == "Menus for the questions" for q in questions):
        questions.insert(0, Q("Menus for the questions", "enter", maybe=True))
    if not menus:
        command = command.replace("./install", "./install --text", 1)
    out("::group::%s: asked and answered" % name)
    with open(f, "w") as t:
        p = Person(command, questions, t, env=e, limit=limit, when=when, size=size)
        st = p.run()
    out("::endgroup::")
    if expect is not None:
        res(st == expect, "%s: status %s%s" % (name, st, "" if st == expect else ", not %s" % expect))
    for u in p.unforeseen:
        title = [l.strip(" │|┌┐─┤├qxlk") for l in u.split("\n") if l.strip(" │|┌┐─┤├qxlk")]
        res(False, "%s: asked what was not foreseen: %s" % (name, " / ".join(title[-3:])[:300]))
    for q in p.never:
        res(False, "%s: never asked: %s" % (name, q.title))
    if os.path.exists("install.log"):
        shutil.copy("install.log", "%s/%d-install.log" % (W, step_no))
    p.log = open("install.log").read() if os.path.exists("install.log") else ""
    p.said = open(f).read()
    if st != expect and expect is not None:
        show("the end of install.log", p.log, 120)
    return p

def new_install(layout="all", begin="new", dbname="maia", dbuser="maia", pw=PW, host=None, kind="mysql", port=None,
                delivery="local", nexthop="127.0.0.1:2525", websrv=None, cron=None, sa="yes", setup=None, slips=False,
                again=False, kept=None, final="yes", web_maia=None):
    """the questions of a new install, with these answers"""
    q = [Q("Menus for the questions", "enter", maybe=True), Q("a few questions first", maybe=True)]
    if slips:
        q += [Q("How this host begins", "enter")]
    else:
        q += [Q("How this host begins", "enter" if begin == "new" else "pick:Join a Maia")]
    if begin == "new":
        q += [Q("What runs on this host", {"all": "enter", "own": "pick:Everything but the", "mxscan": "pick:Mail server and scanner", "web": "pick:Web interface"}[layout])]
    else:
        q += [Q("What runs on this host", {"mxscan": "enter", "web": "pick:Web interface\\s*(│|$|x|\\|)", "mxscanweb": "pick:Mail server, scanner and"}[layout])]
    if not (begin == "new" and layout in ("all", "own")):
        q += [Q("Does this host run the maintenance jobs", "enter" if cron is None else ("yes" if cron else "no"))]
    if kept:
        q += [Q("as rescue mode|Rescue mode left an empty", maybe=True)]
    elif layout == "all":
        q += [Q("installs a database server on this host", maybe=True)]
        if slips:
            q += [Q("name of Maia's database", "type:mysql"), Q("cannot be used", maybe=True)]
        q += [Q("name of Maia's database", "type:" + dbname if dbname != "maia" else "enter")]
        if slips:
            q += [Q("account Maia uses in", "type:root"), Q("cannot be used", maybe=True)]
        q += [Q("account Maia uses in", "type:" + dbuser if dbuser != "maia" else "enter")]
        if slips:
            q += [Q("password for the account", "type:" + pw), Q("same password once more", "type:x" + pw), Q("two passwords differ", maybe=True)]
        q += [Q("password for the account", "type:" + pw), Q("same password once more", "type:" + pw)]
    else:
        if slips:
            q += [Q("The database server.*\\n(.*\\n)*.*(is to be, on|other hosts use)", "type:db maia"), Q("cannot be used", maybe=True)]
        q += [Q("(database server Maia's database is|database server the other hosts)", "type:" + (host or "db.maia.test")),
              Q("What kind of server", "enter" if kind == "mysql" else "pick:PostgreSQL"),
              Q("The port ", "enter" if not port else "type:" + str(port)),
              Q("name of Maia's database", "type:" + dbname), Q("account Maia uses in", "type:" + dbuser),
              Q("password of the account", "type:" + pw)]
    if slips:
        q += [Q("name other mail servers", "type:localhost"), Q("cannot be used", maybe=True)]
    q += [Q("name other mail servers", "type:" + FQDN)]
    has_web = layout in ("all", "own", "web", "mxscanweb")
    if has_web:
        q += [Q("name Maia's web interface is reached", "type:" + websrv if websrv else "enter")]
    else:
        q += [Q("The web interface is on another host", "type:" + (websrv or "web.maia.test"))]
    if web_maia:
        q += [Q("Something named maia", "enter" if web_maia == "keep" else "pick:Move it aside")]
    if layout != "web":
        q += [Q("domain this server takes mail for", "enter")]
        want = {"local": "To mailboxes", "server": "On to another", "none": "Leave that to me"}[delivery]
        q += [Q("Where does mail for", "pick:" + want)]
        if delivery == "local" and layout != "all" and not kept:
            q += [Q("Mailboxes on this host all the same", "yes")]
        if delivery == "server":
            if slips:
                q += [Q("mail server's name or address", "type:mail server"), Q("cannot be used", maybe=True)]
            q += [Q("mail server's name or address", "type:" + nexthop)]
        if setup:
            q += [Q("own mail setup", "enter" if setup == "keep" else "pick:Move it aside")]
    if sa and not (layout == "web" and not cron):
        q += [Q("Maia recommends it", sa, maybe=bool(kept) or begin == "join")]
    elif sa is None:
        q += [Q("Maia recommends it", maybe=True)]
    if slips and final == "yes":
        # Enter alone, and then yes
        q += [Q("Install Maia Mailguard\\?|Install Maia Mailguard on this host now", "yes")]
    else:
        q += [Q("Install Maia Mailguard\\?|Install Maia Mailguard on this host now", final)]
    # what the installers ask as they go
    q += [Q("Load Maia's tables into it now", "yes", maybe=True)]
    return q

RESCUE_END = [Q("Rescue mode is done", "enter", maybe=True)]

# ---------------------------------------------------------- what came of it
def listens(port):
    return sh("%s -c 'import socket; socket.create_connection((\"127.0.0.1\", %d), 5).close()'" % (sys.executable, port))[0] == 0
def tmpl():
    d = {}
    for l in open("installer.tmpl"):
        k, _, v = l.rstrip("\n").partition("=")
        d[k] = v
    return d
def verify(name, log, parts, delivery=None, nexthop=False, websrv=None, https=True, mailboxes=True, expect_tmpl=None, mail=True, sa=None):
    """looks over what was installed"""
    out("--- %s: what came of it" % name)
    want = set(parts.split())
    t = tmpl()
    show("installer.tmpl", "\n".join("%s=%s" % (k, "***" if "PASS" in k else v) for k, v in t.items()))
    for k, v in (expect_tmpl or {}).items():
        res(t.get(k) == v, "%s: installer.tmpl has %s=%s%s" % (name, k, v, "" if t.get(k) == v else " (it has %r)" % t.get(k)))
    res("The install is done" in log and "IS NOT COMPLETE" not in log.upper(), "%s: the installer says it is done" % name)
    w = [l for l in log.split("\n") if re.search(r"^\s*(warning|error)[: ]", l)]
    show("%s: warnings and errors the installer shows" % name, "\n".join(w) or "none")
    platform = sh("./install -n | sed -n 's|^  sh installers/||p'")[1].strip().replace(".sh", "")
    if OS in ("OpenBSD", "NetBSD"):
        platform = "%s-%s" % (OS.lower(), os.uname().release)
    open(W + "/log", "w").write(log)
    st, o = sh("sh tests/warnings.sh %s install:%s/log | grep -v '^ok '" % (platform, W))
    show("%s: tests/warnings.sh" % name, o, 80)
    out("%s: %d warnings that the tests do not expect (see above)" % (name, o.count("FAIL - warning")))
    show("%s: the installer's last words" % name, log[log.rfind("The install is done"):], 220)
    # the daemons and ports
    ports = {25: "mx" in want, 10024: "scan" in want, 80: "web" in want, 443: "web" in want and https}
    local = delivery == "local" and bool(mailboxes)
    for p in (587, 465, 143, 993, 110, 995):
        ports[p] = local
    if mailboxes == "kept":
        ports[465] = False
    if "web" not in want and listens(80):
        out("(the web server that was here goes on: rescue mode left it)")
        ports[80] = ports[443] = None
    bad = ["%d %s" % (p, "closed" if y else "open") for p, y in ports.items() if y is not None and y != listens(p) and not (p == 25 and "mx" not in want)]
    res(not bad, "%s: the ports are as they should be%s" % (name, ": " + ", ".join(bad) if bad else ""))
    # the jobs
    ct = sh("crontab -u %s -l 2>/dev/null; true" % ACCT)[1]
    res(("begin_maia_cron" in ct) == ("cron" in want), "%s: the maintenance jobs are %s" % (name, "here" if "cron" in want else "not here"))
    if "web" in want:
        for url in (["http"] + (["https"] if https else [])):
            st, o = sh("%s tests/trials/get.py %s://127.0.0.1/maia/login.php" % (sys.executable, url))
            res('id="loginform"' in o, "%s: the login page, with %s%s" % (name, url, "" if 'id="loginform"' in o else ": " + o[:200]))
    if sa:
        v = sh("grep -h '^FROM=\\|^PATCH=' /usr/local/share/maia-mailguard/spamassassin* /usr/local/share/maia/spamassassin* 2>/dev/null; . ./frontend/sa-pin.sh 2>/dev/null; true")[1]
    # ./install --check
    st, o = sh("./install --check --unattended")
    show("%s: ./install --check" % name, o, 400)
    m = re.search(r"What wants a look: (\d+) problem", o)
    res(m and m.group(1) == "0" or (m is None and st in (0, 1)), "%s: --check finds no problem (status %s)" % (name, st))
    if mail and "scan" in want and "mx" in want:
        sh("id tester >/dev/null 2>&1 || { useradd -m tester || pw useradd tester -m; }")
        if delivery == "local":
            to = "tester@" + DOMAIN
        elif delivery == "server":
            to = "somebody@" + DOMAIN
        else:
            to = "tester@" + FQDN
            sh("%s/maiadbtool.pl --add-domain %s" % (SCRIPTS, FQDN))
        filters_on()
        st, o = sh("./install --check --unattended --mail=%s" % to)
        i = o.find("==> Three messages")
        show("%s: three messages to %s" % (name, to), o[i:] if i >= 0 else o, 60)
        o = re.sub(r"\s+", " ", o)
        good = re.search(r"ok the clean message was scanned.{0,60}(delivered|passed on)", o) and "the sample of spam (GTUBE) was found" in o and "the sample of a virus (EICAR) was found" in o
        res(bool(good), "%s: mail to %s goes through: clean, spam and virus" % (name, to))
        if delivery == "server" and nexthop:
            n = len(glob.glob("/tmp/sink/*.eml"))
            res(n > 0, "%s: the other mail server got the clean message (%d)" % (name, n))
        if delivery == "local" and mailboxes is True:
            url = "http://127.0.0.1/maia" if "web" in want else "-"
            st, o = sh("sh tests/mailboxes-test.sh %s %s %s" % (DOMAIN, url, sys.executable))
            show("%s: mail programs" % name, o, 120)
            for l in o.split("\n"):
                if l.startswith("FAIL"):
                    res(False, "%s: %s" % (name, l[7:]))
            if st == 0:
                res(True, "%s: mail programs log in, read and send" % name)
            else:
                show("what the log has of the logins", sh("journalctl --no-pager -q -n 400 2>/dev/null | grep -i -e dovecot -e pam -e auth | tail -n 40; grep '^tester' /etc/passwd /etc/shadow; ls -l /run/nologin /etc/nologin /etc/shadow; cat /etc/pam.d/dovecot /etc/pam.d/password-auth")[1])

def snapshot():
    """what is on the host, to see that nothing changed"""
    pk = {"FreeBSD": "pkg info -q", "OpenBSD": "pkg_info -q", "NetBSD": "pkg_info -a | cut -d' ' -f1"}.get(OS, "rpm -qa 2>/dev/null | sort; dpkg -l 2>/dev/null | grep '^ii'; pacman -Q 2>/dev/null")
    return sh("%s; ls -laR /etc/maia /etc/postfix /usr/local/etc/maia-mailguard /usr/local/etc/postfix /usr/pkg/etc/postfix /var/www/maia /var/www/html /var/lib/maia /var/backups 2>/dev/null | grep -v -e '^total' -e spamassassin -e ' [.]$' ; crontab -l 2>/dev/null; crontab -u %s -l 2>/dev/null; cat /etc/passwd" % (pk, ACCT))[1]
def unchanged(name, before):
    after = snapshot()
    if after != before:
        import difflib
        show("%s: what changed" % name, "\n".join(difflib.unified_diff(before.split("\n"), after.split("\n"), lineterm="", n=0)), 80)
    res(after == before, "%s: nothing changed on the host" % name)

def sink():
    shutil.rmtree("/tmp/sink", ignore_errors=True)
    subprocess.Popen([sys.executable, "tests/smtp-sink.py", "2525", "/tmp/sink"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def db_server(kind, name, user):
    st, o = sh("sh tests/trials/db-server.sh %s %s %s" % (kind, name, user), env=dict(os.environ, DBPW=PW))
    show("a database server: " + kind, o, 40)
    if not res(st == 0, "a database server of the trial's own: %s" % kind):
        raise SystemError("what the trial starts from is not there")

UPGRADE = [Q("What the upgrade does", "yes", maybe=True), Q("is on this host already", "enter"),
           Q("What this host does for Maia", "enter"),
           Q("Upgrade now\\?|Go ahead", "yes", maybe=True),
           Q("Set TxRep right", "yes", maybe=True), Q("rules each night", "yes", maybe=True), Q("Restart maiad when", "yes", maybe=True), Q("Maia's configuration files|Bring them up to date", "yes", maybe=True),
           Q("a dump of the database", "yes", maybe=True), Q("database's layout", "yes", maybe=True)]

def found_choice(name, pick, menus, more=(), expect=0, **kw):
    return person(name, "./install", [Q("is on this host already", pick)] + list(more), menus, expect, **kw)
def rescue(name, menus, tick=(), more=(), dump="no", **kw):
    q = [Q("is on this host already|An install did not finish", "pick:Rescue mode")]
    if menus:
        q += [Q("what to clear", "enter")]
    else:
        # (as plain text a yes or no for each line, Enter for how it comes)
        q += [Q("Maia's folders:|Database server:|Wipe Maia's|Postfix:|Dovecot:|ClamAV:|SpamAssassin:|Cron jobs:|eb server", "enter", times=0)]
    q = q[:1] + [Q('Type "rescue" to go on', "type:rescue"), Q("Dump the database", dump, maybe=True)] + RESCUE_END + list(more) + q[1:]
    return person(name, "./install", q, menus, **kw)

# --------------------------------------------------------------- the chains
def c_menus():
    """everything on one host, with menus and a person's slips; left, checked,
    upgraded; rescue mode, which keeps the database"""
    b = snapshot()
    esc = OS != "Linux" or re.search(r"^(ID|ID_LIKE)=.*(debian|ubuntu)", open("/etc/os-release").read(), re.M)
    p = person("left at the first box, or the one after it where Esc does nothing", "./install", [Q("Menus for the questions", "enter", maybe=True)]
               + ([Q("a few questions first", "leave")] if esc else [Q("a few questions first", "enter"), Q("How this host begins", "leave")]), True, 1)
    res(bool(re.search(r"Cancel or[^A-Za-z]+Esc", open(p.t.name, errors="replace").read())) == bool(esc), "the first box promises Esc where it leaves, and only there")
    b = snapshot()
    person("no at the summary", "./install", new_install(final="no"), True, 1)
    unchanged("no at the summary", b)
    p = person("a new install, with slips", "./install", new_install(slips=True), True)
    verify("a new install", p.log, "database mx scan web cron", "local", expect_tmpl={"DBNAME": "maia", "DELIVERY": "local", "FQDN": FQDN, "WEBSRV": FQDN, "SPAMASSASSIN": "source", "MAIAPASS": PW})
    b = snapshot()
    found_choice("found: left", "pick:Leave", True, expect=1)
    unchanged("found: left", b)
    found_choice("found: check", "pick:Check", True, more=[Q("What this host does for Maia", "enter")], expect=None)
    unchanged("found: check", b)
    person("found: upgrade, then no", "./install", [Q("is on this host already", "enter"), Q("What this host does for Maia", "enter"), Q("What the upgrade does|Upgrade now", "no", maybe=True)], True, None)
    p = person("found: upgrade", "./install", UPGRADE, True)
    res("nothing needed changing" in p.log, "an upgrade to the same version changes nothing")
    p = rescue("rescue mode, and a new install with the database it kept", True, more=new_install(kept="kept", delivery="server", sa=None, websrv="webmail.maia.test"))
    sink()
    verify("after rescue mode", p.log, "mx scan web cron", "server", nexthop=True, expect_tmpl={"DB_KEPT": "yes", "WEBSRV": "webmail.maia.test", "NEXTHOP": "127.0.0.1:2525"})

def c_text():
    """a database server elsewhere, typed wrong at first; the system's
    SpamAssassin; as plain text; then SpamAssassin's change in an upgrade"""
    db_server("mysql", "maia_own", "maia_own")
    wrong = new_install("own", dbname="maia_own", dbuser="maia_own", pw="wrong", sa="no")
    wrong += [Q("Enter the database details again", "type:e"), Q("Enter the database server"), Q("Enter its kind"), Q("Enter its port"),
              Q("Enter the database's name"), Q("Enter the database user \\["), Q("Enter the database user's password", "type:" + PW)]
    p = person("the wrong password, then the right one", "./install", wrong, False)
    verify("the database elsewhere", p.log, "mx scan web cron", "local", expect_tmpl={"DBSERVER": "db.maia.test", "SPAMASSASSIN": "package", "MAIAPASS": PW})
    p = person("found: upgrade, with Maia's SpamAssassin now", "./install", [Q("SpamAssassin.*\\n(.*\\n)*.*\\(Y/n\\)", "yes", maybe=True)] + UPGRADE, False)
    verify2("after that upgrade", "mx scan web cron", "local")
    p = rescue("rescue mode with the database elsewhere, and stopped at the database", False,
               more=new_install("own", dbname="maia_own", dbuser="maia_own", pw="wrong", sa=None, delivery="none") + [Q("Enter the database details again", "type:s")], expect=1)
    p = person("then: the install did not finish", "./install",
               [Q("The answers that were given|Install with these", "no")] + new_install("own", dbname="maia_own", dbuser="maia_own", sa=None, delivery="none"), False)
    verify("started again", p.log, "mx scan web cron", "none")

def filters_on():
    """turns filtering on, as an administrator does in the web interface: a new
    Maia has it off for every address"""
    st, o = sh("perl -MDBI -e 'do \"%s/maia.conf\" or die; DBI->connect($dsn, $username, $password, {RaiseError=>1})->do($ARGV[0])' \"UPDATE policy SET virus_lover = 'N', spam_lover = 'N', bypass_virus_checks = 'N', bypass_spam_checks = 'N', spam_tag_level = 1, spam_tag2_level = 5, spam_kill_level = 5\"" % CONF)
    if st:
        show("the policies could not be set", o)

def verify2(name, parts, delivery):
    filters_on()
    sh("id tester >/dev/null 2>&1 || { useradd -m tester || pw useradd tester -m; }")
    st, o = sh("./install --check --unattended --mail=tester@%s" % DOMAIN)
    show("%s: ./install --check --mail" % name, o, 420)
    m = re.search(r"What wants a look: (\d+) problem", o)
    res(m is None and st in (0, 1) or m and m.group(1) == "0", "%s: --check finds no problem, and mail goes through (status %s)" % (name, st))

def c_hosts():
    """several hosts, with a PostgreSQL server elsewhere: the mail server and
    scanner; then this host is a web interface that joins; then all three"""
    db_server("pgsql", "maiapg", "maiapg")
    sink()
    a = dict(kind="pgsql", dbname="maiapg", dbuser="maiapg")
    if OS == "OpenBSD":
        # (its Postfix cannot use PostgreSQL)
        q = new_install("mxscan", delivery="server", cron=False, **a)
        i = next(n for n, x in enumerate(q) if "domain this server takes" in x.title)
        # (the package that draws the menus, which the first run installs)
        person("left at the first box", "./install", [Q("Menus for the questions", "enter", maybe=True), Q("a few questions first", "leave")], True, 1)
        b = snapshot()
        person("the mail server and scanner with PostgreSQL: left", "./install", q[:i] + [Q("PostgreSQL does not work for a mail server", "enter")], True, 1)
        unchanged("the mail server and scanner with PostgreSQL: left", b)
        q = new_install("mxscan", delivery="server", cron=False, **a)
        p = person("the same, and on all the same", "./install", q[:i] + [Q("PostgreSQL does not work for a mail server", "pick:Go on")] + q[i:], True, None)
        said = open(p.t.name, errors="replace").read()
        res("Postfix cannot look up Maia's domains in its database: its lookup crashes" in said, "the installer says that Postfix's lookup crashes")
        res("THE INSTALL IS NOT COMPLETE" in said, "and its last words say that something does not work")
        t = time.time()
        st, o = sh("./install --check --unattended --mail=somebody@" + DOMAIN)
        show("./install --check", o, 200)
        res(st == 2 and "Postfix cannot look up" in re.sub(r"\s+", " ", o), "--check says so (status %d, %d seconds)" % (st, time.time() - t))
        p = rescue("rescue mode, then joins as the web interface", True, more=new_install("web", begin="join", cron=False, sa=None, **a))
        verify("a web interface that joins", p.log, "web", expect_tmpl={"PARTS": "web"})
        return
    p = person("new: the mail server and scanner", "./install", new_install("mxscan", delivery="server", cron=False, slips=True, **a), True)
    verify("the mail server and scanner", p.log, "mx scan", "server", nexthop=True, expect_tmpl={"DBTYPE": "pgsql", "DB_LOAD_TABLES": "yes", "PARTS": "mx scan"})
    p = rescue("rescue mode, then joins as the web interface", True, more=new_install("web", begin="join", cron=False, sa=None, **a))
    verify("a web interface that joins", p.log, "web", expect_tmpl={"PARTS": "web"})
    p = rescue("rescue mode, then joins with everything but the database", True, more=new_install("mxscanweb", begin="join", cron=True, delivery="none", sa=None, **a))
    verify("everything but the database, joined", p.log, "mx scan web cron", "none", expect_tmpl={"PARTS": "mx scan web cron"})
    p = person("found: upgrade", "./install", UPGRADE, True)
    res("nothing needed changing" in p.log, "an upgrade to the same version changes nothing")

def c_web():
    """the web interface first of several hosts, with the maintenance jobs, on
    MariaDB; then without them; then the mail server that joins"""
    db_server("mysql", "maia_web", "maia_web")
    a = dict(dbname="maia_web", dbuser="maia_web")
    if OS == "FreeBSD":
        os.makedirs("/usr/local/www/apache24/data/maia", exist_ok=True)
        open("/usr/local/www/apache24/data/maia/old.html", "w").write("old\n")
        a["web_maia"] = "move"
    p = person("new: the web interface with the jobs", "./install", new_install("web", cron=True, websrv="webmail.maia.test", **a), False)
    verify("the web interface with the jobs", p.log, "web cron", expect_tmpl={"PARTS": "web cron", "DB_LOAD_TABLES": "yes"})
    if a.pop("web_maia", None):
        res(os.path.exists("/usr/local/www/apache24/maia.moved/old.html"), "what was named maia there is moved aside")
    p = rescue("rescue mode, then the mail server and scanner that join", False, more=new_install("mxscan", begin="join", cron=False, delivery="local", **a))
    verify("a mail server that joins", p.log, "mx scan", "local", expect_tmpl={"PARTS": "mx scan"})
    p = rescue("rescue mode, then the web interface alone, which joins", False, more=new_install("web", begin="join", cron=False, **dict(a, sa=None)))
    verify("the web interface alone", p.log, "web", expect_tmpl={"PARTS": "web"})

def own_mail_setup():
    st, o = sh("sh tests/trials/own-mail.sh")
    show("a mail setup of the host's own", o, 60)
    if not res(st == 0, "the host has a mail setup of its own"):
        raise SystemError("what the trial starts from is not there")
def c_ownmail():
    """a host with Dovecot, a certificate and a submission service of its own:
    kept; and after rescue mode, moved aside"""
    own_mail_setup()
    p = person("a host's own mail setup, kept", "./install", new_install(setup="keep"), True)
    verify("the own mail setup kept", p.log, "database mx scan web cron", "local", mailboxes="kept", expect_tmpl={"MAIL_SETUP": "keep"})
    st, o = sh("doveconf -n 2>&1 | head -40; postconf -n | grep -e tls -e home_mailbox -e mailbox; grep -v '^#' $(postconf -h config_directory)/master.cf | grep -A9 -e '^submission' -e '^465'")
    show("Dovecot and Postfix, kept", o)
    p = rescue("rescue mode, all but Dovecot and Postfix", False, more=new_install(kept="kept", setup="replace", sa="no"), keep=("Postfix", "Dovecot"))
    verify("the own mail setup moved aside", p.log, "mx scan web cron", "local", expect_tmpl={"MAIL_SETUP": "replace"})

def c_unfinished():
    """an install that is stopped on its way, three times, and started again;
    then one that ends with something missing"""
    p = person("stopped with Ctrl-C while packages come", "./install", new_install(sa="no"), True, None, when=(r"==> Installing", "ctrl-c"))
    show("the record", sh("cat /var/backups/maia-install-unfinished")[1])
    p = person("started again, and the connection is lost", "./install",
               [Q("An install did not finish|The install that began here", "enter", maybe=True), Q("The answers that were given|Install with these", "yes")], True, None, when=(r"==> .*(ClamAV|Postfix|SpamAssassin)", "kill"))
    show("the record", sh("cat /var/backups/maia-install-unfinished")[1])
    p = person("started again, to its end", "./install", [Q("An install did not finish|The install that began here", "enter", maybe=True), Q("The answers that were given|Install with these", "yes")], True)
    verify("started again", p.log, "database mx scan web cron", "local", expect_tmpl={"SPAMASSASSIN": "package"})
    res(not os.path.exists("/var/backups/maia-install-unfinished"), "the record of the unfinished install is gone")

def c_unattended():
    """unattended: a certificate of the site's own, no HTTPS, KAM's rules, and
    a database that comes later"""
    sh("mkdir -p /etc/site-tls && printf '[req]\\nprompt = no\\ndistinguished_name = dn\\nx509_extensions = e\\n[dn]\\nCN = %s\\n[e]\\nsubjectAltName = DNS:%s\\n' >/tmp/cnf && openssl req -x509 -newkey rsa:2048 -nodes -days 90 -config /tmp/cnf -keyout /etc/site-tls/k.pem -out /etc/site-tls/c.pem" % (FQDN, FQDN))
    base = "HOST=mx\nFQDN=%s\nDOMAIN=%s\nDBSERVER=localhost\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=%s\nWEBSRV=%s\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=database mx scan web cron\nDB_INSTALL\n" % (FQDN, DOMAIN, PW, FQDN, DOMAIN)
    open("installer.tmpl", "w").write(base + "TLS_CERT=/etc/site-tls/c.pem\nTLS_KEY=/etc/site-tls/k.pem\nSA_CHANNELS=kam\n")
    p = person("unattended, with a certificate and KAM's rules", "./install --unattended", [], True)
    verify("unattended", p.log, "database mx scan web cron", "local", mailboxes="own")
    st, o = sh("for p in 443 465 993; do echo $p; openssl s_client -connect 127.0.0.1:$p </dev/null 2>/dev/null | openssl x509 -noout -fingerprint; done; openssl x509 -noout -fingerprint -in /etc/site-tls/c.pem")
    show("the certificates", o)
    res(len(set(re.findall("Fingerprint=(.*)", o))) == 1 and o.count("Fingerprint") == 4, "443, 465 and 993 show the site's certificate")
    st, o = sh("MAIA_INSTALL_RESCUE_MAIADB=wipe MAIA_INSTALL_RESCUE_DUMP=1 ./install --rescue --unattended")
    show("--rescue, unattended, with installer.tmpl as it was", o, 150)
    res(st == 0, "--rescue, unattended, wipes the database and installs: status %d" % st)
    open("installer.tmpl", "a").write("WEB_HTTPS=no\n")
    verify("after --rescue", open("install.log").read(), "database mx scan web cron", "local", mailboxes="own")

def c_older():
    """a host as an earlier Maia left it: the system's SpamAssassin, locked, a
    TxRep that counts wrong, and nothing that fetches rules. Upgraded by a
    person: no to everything, then yes to everything"""
    old = os.path.isdir("upgrade-from")
    if old:
        inst = sh("./install -n | sed -n 's|^  sh installers/||p'")[1].strip()
        st, o = sh("cd upgrade-from && printf '\\ny\\n\\n\\n%s\\n\\n\\n\\n\\n\\n\\n\\n\\n' 'oldpass1' | bash installers/" + inst)
        show("an earlier version, with its own installer", o, 60)
        res(st == 0, "the earlier version's installer: status %d" % st)
    else:
        base = "HOST=mx\nFQDN=%s\nDOMAIN=%s\nDBSERVER=localhost\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=%s\nWEBSRV=%s\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=database mx scan web cron\nDB_INSTALL\nSPAMASSASSIN=package\n" % (FQDN, DOMAIN, PW, FQDN, DOMAIN)
        open("installer.tmpl", "w").write(base)
        st, o = sh("./install --unattended")
        show("this version, unattended, with the system's SpamAssassin", o, 60)
        res(st == 0, "the install to start from: status %d" % st)
        rows = "".join("INSERT INTO txrep (username, email, ip, signedby, msgcount, totscore) VALUES ('maia', 'wrong%d.example', 'none', 'wrong%d.example', 2, -600);" % (i, i) for i in range(6))
        st, o = sh("$(command -v mariadb || command -v mysql) -u root maia", input=None) if False else sh("printf '%%s' \"%s\" | $(command -v mariadb || command -v mysql) -u root maia" % rows)
        show("records in TxRep that no mail can have given", o or "added")
        sh("crontab -u root -l | grep -v sa-update | crontab -u root -")
        lock = {"FreeBSD": "pkg lock -y spamassassin", "Linux": "apt-mark hold spamassassin 2>/dev/null || true"}.get(OS, "true")
        show("locked", sh(lock)[1])
        tpl = "/usr/local/share/maia-mailguard/templates" if OS == "FreeBSD" else "/var/lib/maia/templates"
        sh("echo '<!-- this site -->' >>%s/digest.tpl; echo '# this site' >>%s/maia.conf; echo '# an earlier one' >>/usr/local/sbin/maiad" % (tpl, CONF))
    no = [Q("is on this host already", "enter"), Q("What this host does for Maia", "enter")]
    q = lambda a: [Q("SpamAssassin(?! 's|'s).*\\n(.*\\n)*.*(recommends|nstall|eplace|uild it again)", a, maybe=True), Q("Set TxRep right", a, maybe=True), Q("rules each night|root's crontab", a, maybe=True), Q("Maia's configuration files|Bring them up to date", a, maybe=True),
                   Q("database's layout", a, maybe=True), Q("dump of the database", a, maybe=True), Q("Install the web interface's packages", a, maybe=True)]
    found_choice("found: left", "pick:Leave", True, expect=1)
    b = snapshot()
    p = person("an upgrade, no to everything", "./install", no + q("no") + [Q("What the upgrade does|Upgrade now", "no")], True, None)
    unchanged("an upgrade, no to everything", b)
    p = person("an upgrade, yes to everything", "./install", no + q("yes") + [Q("What the upgrade does|Upgrade now", "yes")], True, limit=5400)
    show("the upgrade's last words", p.log[p.log.rfind("The upgrade is done"):], 120)
    w = [l for l in p.log.split("\n") if re.search(r"^\s*(warning|error)[: ]", l)]
    show("warnings and errors the upgrade shows", "\n".join(w) or "none")
    if old:
        st, o = sh("./install --check --unattended")
        show("./install --check", o, 420)
        res(st in (0, 1), "--check finds no problem after the upgrade (status %d)" % st)
    else:
        verify2("after the upgrade", "", "local")
    p = person("an upgrade again, as plain text, a role taken off and put back", "./install",
               [Q("is on this host already", "enter"), Q("type this host's roles", "type:scan cron"), Q("type this host's roles", "enter")] + q("no") + [Q("What the upgrade does|Upgrade now", "no", maybe=True)], False, None)
    p = person("an upgrade again", "./install", no + q("yes") + [Q("What the upgrade does|Upgrade now", "yes", maybe=True)], True)
    res("nothing needed changing" in p.log, "an upgrade once more changes nothing")
    bk = sorted(glob.glob("/var/backups/maia-upgrade-*/rollback.sh"))
    if bk:
        st, o = sh("sh %s" % bk[0])
        show("rollback.sh", o, 60)
        res(st == 0, "rollback.sh puts the earlier version back: status %d" % st)
        p = person("and the upgrade once more", "./install", no + q("yes") + [Q("What the upgrade does|Upgrade now", "yes", maybe=True)], False)

def c_options():
    """the options, on a host without Maia and then on one with it: a rescue
    with nothing here, KAM's rules as an option, --cron, --show-roles, a
    narrow terminal and a wide one"""
    for o in ("--help", "-n", "--show-roles", "--check", "--cron", "--wrong", "--sa-remove-channel=kam", "--mail=x@y", "--sa-add-channel=nosuch"):
        st, t = sh("./install %s" % o)
        show("%s, without Maia: status %d" % (o, st), t, 40)
    p = person("a new install with KAM's rules, on a wide terminal", "./install --sa-add-channel=kam", new_install(sa="yes", delivery="none"), True, size=(50, 160))
    verify("with KAM's rules", p.log, "database mx scan web cron", "none")
    for o in ("--show-roles", "--cron", "--sa-add-channel=kam", "--sa-remove-channel=kam", "--sa-remove-channel=kam", "--check --parts=scan --url=http://localhost/maia/"):
        p = person("./install %s" % o, "./install %s" % o, [Q("(Y/n)|(y/N)", "enter", maybe=True, times=0)], False, None)
    b = snapshot()
    person("a narrow terminal", "./install", [Q("is on this host already", "pick:Leave", maybe=True)], True, 1, size=(18, 60))
    unchanged("a narrow terminal", b)
    st, t = sh("crontab -u %s -l | sed '/begin_maia_cron/,/end_maia_cron/d' | crontab -u %s -; ./install --cron --unattended" % (ACCT, ACCT))
    show("--cron, unattended, with the jobs taken out", t, 60)
    person("--cron, with the jobs taken out", "./install --cron", [Q("\\((y/N|Y/n)\\)", "yes", maybe=True, times=0)], False, None)
    res("begin_maia_cron" in sh("crontab -u %s -l" % ACCT)[1], "--cron puts the maintenance jobs in")

def unattended(name, lines, expect=0):
    base = "HOST=mx\nFQDN=%s\nDOMAIN=%s\nDBUSER=maia\nDBNAME=maia\nMAIAPASS=%s\nWEBSRV=%s\n" % (FQDN, DOMAIN, PW, FQDN)
    open("installer.tmpl", "w").write(base + lines)
    st, o = sh("./install --unattended")
    show(name, o, 80)
    if not res(st == expect, "%s: status %d" % (name, st)):
        raise SystemError("what the trial starts from is not there")
    return o

def c_clear():
    """rescue mode's other choices: the database wiped, after a dump; then the
    whole database server, with another database in it, and the web server"""
    unattended("an install to start from", "DBSERVER=localhost\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=database mx scan web cron\nDB_INSTALL\n" % DOMAIN)
    found_choice("found: left", "pick:Leave", True, expect=1)
    b = snapshot()
    person("rescue mode, another word", "./install", [Q("is on this host already", "pick:Rescue mode"), Q("what to clear", "enter"), Q('Type "rescue" to go on', "type:yes")], True, 1)
    unchanged("rescue mode, another word", b)
    p = rescue("rescue mode: Maia's database wiped, with a dump", False, wipe=True, dump="yes", more=new_install(sa=None, websrv="webmail.maia.test"))
    verify("after the wipe", p.log, "database mx scan web cron", "local", expect_tmpl={"WEBSRV": "webmail.maia.test"})
    show("the dump", sh("ls -la /var/backups/maia-rescue-*/ | head -40")[1])
    res(bool(glob.glob("/var/backups/maia-rescue-*/*.sql*")), "there is a dump of the database")
    sh("$(command -v mariadb || command -v mysql) -u root -e 'CREATE DATABASE shop; CREATE TABLE shop.t (a int)'")
    p = rescue("rescue mode: the whole database server, and the web server", False, erase=True, more=new_install(dbname="maia2", dbuser="maia2", sa=None))
    verify("after all of it", p.log, "database mx scan web cron", "local", expect_tmpl={"DBNAME": "maia2"})

def c_logins():
    """why an account's password is refused"""
    unattended("an install to start from", "DBSERVER=localhost\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=database mx scan web cron\nDB_INSTALL\n" % DOMAIN)
    open("/tmp/l.sh", "w").write(r"""
set -x
useradd -m -s /usr/sbin/nologin t1; useradd -m t2
for t in t1 t2; do echo "$t:Maia-test-0a1b2c3d4e5f" | chpasswd; echo "chpasswd $?"; grep "^$t:" /etc/shadow; doveadm auth test $t Maia-test-0a1b2c3d4e5f; done
python3 -W ignore -c 'import crypt,spwd; h=spwd.getspnam("t2").sp_pwdp; print(crypt.crypt("Maia-test-0a1b2c3d4e5f",h)==h)'
rpm -V pam shadow-utils libxcrypt dovecot; cat /etc/login.defs | grep -v '^#' | grep -i -e crypt -e pass
""")
    show("logins", sh("sh /tmp/l.sh")[1])
    show("before --check", sh("sh tests/mailboxes-test.sh %s http://127.0.0.1/maia %s; true" % (DOMAIN, sys.executable))[1])
    sh("useradd -m tester")
    show("without", sh("sh tests/mailboxes-test.sh %s http://127.0.0.1/maia %s" % (DOMAIN, sys.executable))[1])
    st, o = sh("./install --check --unattended --mail=tester@%s" % DOMAIN)
    show("after", sh("sh tests/mailboxes-test.sh %s http://127.0.0.1/maia %s; doveadm auth test t2 Maia-test-0a1b2c3d4e5f; doveadm auth test t1 Maia-test-0a1b2c3d4e5f" % (DOMAIN, sys.executable))[1])

def c_php():
    """which PHP a host ends up with"""
    unattended("an install to start from", "DBSERVER=localhost\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=database mx scan web cron\nDB_INSTALL\n" % DOMAIN)
    show("packages", sh("""dpkg -l | grep -i -e php -e debsury; ls -l /etc/apache2/mods-enabled | grep -e php -e mpm; ls -l /etc/alternatives/php; php -v; php -m | tr '\\n' ' '
        cat /etc/apt/sources.list.d/php.list; ls /etc/apt/preferences.d; echo '<?php echo phpversion(), " ", implode(" ", get_loaded_extensions());' >/var/www/html/v.php; curl -s http://127.0.0.1/v.php; rm /var/www/html/v.php
        apachectl -t; for p in php8.4-mcrypt php8.6-mcrypt php-common php-gd php-phpseclib3 php-constant-time php-random-compat php8.4-common; do apt-cache policy $p; done; apt-cache show php8.4-mcrypt php-phpseclib3 | grep -e ^Version -e ^Depends; apt-get -s upgrade | grep -e Inst -e upgraded""")[1])
    show("the installer's log of PHP", sh("grep -n -i -A14 -e 'NEW packages' -e 'be upgraded' install.log | grep -i -e php -e NEW -e upgraded")[1])

def c_pfcert():
    """the certificate of the RHEL family's Postfix, after it was removed and installed again"""
    open("/tmp/l.sh", "w").write(r"""
two() { ls -l /etc/pki/tls/certs/postfix.pem* /etc/pki/tls/private/postfix.key*; openssl x509 -noout -pubkey -in /etc/pki/tls/certs/postfix.pem | md5sum; openssl pkey -pubout -in /etc/pki/tls/private/postfix.key | md5sum; rpm -V postfix; }
set -x
dnf -y -q install postfix openssl; two
rpm -q --scripts postfix | grep -n -i -B2 -A6 ssl; rpm -q --qf '[%{FILEFLAGS:fflags} %{FILENAMES}\n]' postfix | grep pki
rpm -e --nodeps postfix; ls -l /etc/pki/tls/certs /etc/pki/tls/private; dnf -y install postfix | tail -n 20; two
""")
    show("Postfix's certificate", sh("sh /tmp/l.sh")[1])

def c_pgmap():
    """OpenBSD: why Postfix's proxymap crashes with PostgreSQL's tables"""
    open("/tmp/l.sh", "w").write(r"""
export PATH=$PATH:/usr/local/sbin:/usr/local/bin
t() { echo "== $*"; "$@" & p=$!; ( sleep 12; kill -9 $p 2>/dev/null ) & w=$!; wait $p; echo "status $?"; kill $w 2>/dev/null; }
pkg_add -I postfix--pgsql%stable || pkg_info -Q postfix; pkg_add -I gdb; pkg_info | grep -e postfix -e postgres -e openssl -e gdb
ldd /usr/local/libexec/postfix/proxymap; ls /usr/local/lib/postfix /usr/local/libexec/postfix | head -80; ldd /usr/local/lib/postfix/postfix-pgsql.so /usr/local/lib/libpq.so*
cat > /etc/postfix/m.cf <<E
hosts = inet:db.maia.test:5432
user = maiapg
password = $DBPW
dbname = maiapg
query = SELECT 1 WHERE '%s' = 'maia.test'
E
sed 's/^dbname.*/dbname = postgresql:\/\/db.maia.test:5432\/maiapg?sslmode=disable\&gssencmode=disable/; s/^hosts.*/hosts = postgresql:\/\/db.maia.test:5432\/maiapg?sslmode=disable\&gssencmode=disable/' /etc/postfix/m.cf >/etc/postfix/m2.cf
sed 's/^hosts.*/hosts = inet:127.0.0.1:5432/' /etc/postfix/m.cf >/etc/postfix/m3.cf
chgrp _postfix /etc/postfix/m*.cf; chmod 640 /etc/postfix/m*.cf
postconf -e 'proxy_read_maps = proxy:pgsql:/etc/postfix/m.cf proxy:pgsql:/etc/postfix/m2.cf proxy:pgsql:/etc/postfix/m3.cf' 'inet_interfaces = loopback-only'
/etc/rc.d/smtpd stop; postconf -Mf | grep -A2 proxymap; postfix start
t postmap -q maia.test pgsql:/etc/postfix/m.cf
sysctl kern.nosuidcoredump=3; mkdir -p /var/crash/proxymap; chmod 700 /var/crash/proxymap
t postmap -q maia.test proxy:pgsql:/etc/postfix/m.cf
sleep 2; ls -l /var/crash/proxymap; dmesg | tail -n 3
c=$(ls -t /var/crash/proxymap/*.core | head -1); egdb -batch -ex 'bt 40' -ex 'info registers rip rsp' -ex 'x/6i $rip' /usr/local/libexec/postfix/proxymap $c 2>&1 | tail -n 70
for m in m2 m3; do postfix stop; sleep 2; postfix start; sleep 1; t postmap -q maia.test proxy:pgsql:/etc/postfix/$m.cf; done
postconf -F '*/*/chroot' | grep proxy; tail -n 25 /var/log/maillog
""")
    db_server("pgsql", "maiapg", "maiapg")
    show("proxymap", sh("sh /tmp/l.sh", env=dict(os.environ, DBPW=PW))[1])

def c_pglink():
    """OpenBSD: the same crash in a program of a few lines, and whether hiding
    the built-in OpenSSL's names (-Wl,--exclude-libs,ALL) ends it, there and
    in Postfix itself"""
    open("/tmp/l.sh", "w").write(r"""
export PATH=$PATH:/usr/local/sbin:/usr/local/bin
t() { echo "== $*"; "$@" & p=$!; ( sleep 20; kill -9 $p 2>/dev/null ) & w=$!; wait $p; echo "status $?"; kill $w 2>/dev/null; }
pkg_add -I openssl%3.5 sqlite3 pcre2; pkg_add -I gmake; pkg_info | grep -e postgres -e openssl; uname -a
mkdir -p /tmp/b && cd /tmp/b
cat >t.c <<E
#include <stdio.h>
#include <libpq-fe.h>
#include <openssl/ssl.h>
#include <openssl/evp.h>
int main(int c, char **v) {
    SSL_CTX *x = SSL_CTX_new(TLS_method());
    EVP_MD_CTX *m = EVP_MD_CTX_new();
    PGconn *p;
    if (!x || !EVP_DigestInit_ex(m, EVP_sha256(), NULL)) return 2;
    p = PQconnectdb(v[1]);
    printf("%s, to PostgreSQL: %s\n", OpenSSL_version(0), PQstatus(p) == CONNECTION_OK ? "connected" : PQerrorMessage(p));
    return PQstatus(p) != CONNECTION_OK;
}
E
o=/usr/local/lib/eopenssl35
for f in "" "-Wl,--exclude-libs,ALL"; do
    n=t$( [ -z "$f" ] && echo 1 || echo 2 )
    cc -o $n t.c -I/usr/local/include/eopenssl35 -I/usr/local/include/postgresql $o/libssl.a $o/libcrypto.a -L/usr/local/lib -lpq -lpthread $f || echo "not built"
    echo "== $n ($f): names of libcrypto and libssl that it gives to the libraries"; nm -D $n | grep -c ' T '; nm -D $n | grep ' T ' | grep EVP_ | head -n 40
    PGPASSWORD=$DBPW; export PGPASSWORD; t ./$n "host=db.maia.test dbname=maiapg user=maiapg"; unset PGPASSWORD
done
nm -D /usr/local/lib/libpq.so.* | grep ' U ' | grep -e EVP_ -e HMAC
cat > /etc/pgtest.cf <<E
hosts = inet:db.maia.test:5432
user = maiapg
password = $DBPW
dbname = maiapg
query = SELECT 1 WHERE '%s' = 'maia.test'
E
for u in https://de.postfix.org/ftpmirror/official https://postfix-mirror.horus-it.com/postfix-release/official https://archive.mgm51.com/mirrors/postfix-source/official; do ftp -o p.tar.gz $u/postfix-3.11.8.tar.gz && break; done
tar xzf p.tar.gz && cd postfix-3.11.8 && for f in "" "-Wl,--exclude-libs,ALL"; do
    make tidy >/dev/null 2>&1
    make makefiles CCARGS='-DUSE_TLS -DNO_EAI -DHAS_PGSQL -DNO_NIS -I/usr/local/include -I/usr/local/include/eopenssl35 -I/usr/local/include/postgresql' \
        AUXLIBS="$o/libssl.a $o/libcrypto.a -L/usr/local/lib -lpq -lpthread $f" OPT=-O1 >/tmp/b/m.log 2>&1 && make -j4 >>/tmp/b/m.log 2>&1 || tail -n 15 /tmp/b/m.log
    ls -l bin/postmap; mkdir -p /tmp/b/c; printf "mail_owner = _smtpd\\nsetgid_group = _smtpq\\ndefault_privs = nobody\\ncompatibility_level = 3.6\\n" >/tmp/b/c/main.cf
    echo "== postmap ($f)"; t ./bin/postmap -c /tmp/b/c -q maia.test pgsql:/etc/pgtest.cf
done
""")
    db_server("pgsql", "maiapg", "maiapg")
    show("proxymap", sh("sh /tmp/l.sh", env=dict(os.environ, DBPW=PW))[1], 400)

def c_pgport():
    """OpenBSD: the port of Postfix with its maintainer's change, built as a
    package, and used with PostgreSQL: before, the package as it is"""
    sh("cp tests/trials/vendor/openbsd-postfix.tgz /tmp/")
    env = dict(os.environ, DBPW=PW)
    open("/tmp/t.sh", "w").write(r"""
export PATH=$PATH:/usr/local/sbin:/usr/local/bin
t() { echo "== $*"; "$@" & p=$!; ( sleep 20; kill -9 $p 2>/dev/null ) & w=$!; wait $p; echo "status $?"; kill $w 2>/dev/null; }
pkg_info | grep -e '^postfix' -e '^postgresql' -e '^openssl'
for f in /usr/local/sbin/postmap /usr/local/libexec/postfix/proxymap; do echo "$f gives $(nm -D $f | grep ' [TDBRW] ' | grep -c -e 'EVP_' -e 'SSL_' -e 'CRYPTO_' -e 'OPENSSL_' -e 'HMAC' -e 'X509') names of OpenSSL to the libraries"; done
c() { printf 'hosts = inet:db.maia.test:5432\nuser = maiapg\npassword = %s\ndbname = maiapg\nquery = %s\n' "$DBPW" "$2" >/etc/postfix/$1.cf; chgrp _postfix /etc/postfix/$1.cf; chmod 640 /etc/postfix/$1.cf; }
c domains "SELECT 1 WHERE '%s' = 'maia.test'"
c aliases "SELECT 'root@localhost' WHERE '%s' = 'someone@maia.test'"
[ -f /etc/postfix/k.pem ] || openssl req -x509 -newkey rsa:2048 -nodes -keyout /etc/postfix/k.pem -out /etc/postfix/c.pem -days 30 -subj /CN=mx.maia.test 2>/dev/null
postconf -e 'inet_interfaces = loopback-only' 'virtual_alias_domains = proxy:pgsql:/etc/postfix/domains.cf' 'virtual_alias_maps = proxy:pgsql:/etc/postfix/aliases.cf' \
    'smtpd_tls_cert_file = /etc/postfix/c.pem' 'smtpd_tls_key_file = /etc/postfix/k.pem' 'smtpd_tls_security_level = may' 'smtpd_tls_loglevel = 1' 'maillog_file ='
/etc/rc.d/smtpd stop >/dev/null 2>&1; postfix stop >/dev/null 2>&1; sleep 2; : >/var/log/maillog; pkill -HUP syslogd; sleep 1; postfix start
t postmap -q maia.test pgsql:/etc/postfix/domains.cf
t postmap -q someone@maia.test proxy:pgsql:/etc/postfix/aliases.cf
cat >/tmp/m.py <<E
import smtplib, ssl
s = smtplib.SMTP("127.0.0.1", 25, timeout=40)
x = ssl.create_default_context(); x.check_hostname = False; x.verify_mode = ssl.CERT_NONE
print(s.starttls(context=x), s.sock.version())
print(s.sendmail("a@example.com", ["someone@maia.test"], "Subject: through the tables\\r\\n\\r\\nhello\\r\\n"))
E
python3 /tmp/m.py 2>&1 | tail -n 3
sleep 8; grep -e signal -e status= -e 'TLS connection' -e warning /var/log/maillog | cut -c1-210 | head -n 14; postqueue -p | tail -n 4
grep -h 'connection authorized: user=maiapg' /var/postgresql/data/log/* /var/postgresql/logfile /var/log/messages /var/log/daemon 2>/dev/null | tail -n 2 | cut -c1-250
""")
    open("/tmp/b1.sh", "w").write(r"""
df -h; uname -a; r=$(uname -r)
cd /tmp && ftp -o ports.tar.gz https://cdn.openbsd.org/pub/OpenBSD/$r/ports.tar.gz && ls -l ports.tar.gz
""")
    open("/tmp/b2.sh", "w").write(r"""
cd /usr && tar xzf /tmp/ports.tar.gz; ls /usr/ports; df -h /usr
grep -E -h '^(VERSION|REVISION|EPOCH)' /usr/ports/mail/postfix/stable/Makefile
rm -rf /usr/ports/mail/postfix && tar xzf /tmp/openbsd-postfix.tgz -C /usr/ports
echo "== with the change"; grep -E -h '^(VERSION|REVISION|EPOCH)' /usr/ports/mail/postfix/stable/Makefile; grep -B4 exclude-libs /usr/ports/mail/postfix/Makefile.inc
""")
    open("/tmp/b3.sh", "w").write(r"""
export PATH=$PATH:/usr/local/sbin:/usr/local/bin
pkg_add -I openssl%3.5 sqlite3 pcre2 postgresql-client; mkdir -p /usr/pobj
cd /usr/ports/mail/postfix/stable && export FLAVOR=pgsql && make package >/tmp/build.log 2>&1; echo "make package: status $?"
grep -m 3 -n 'exclude-libs' /tmp/build.log | cut -c1-200; grep 'exclude-libs' /tmp/build.log | tail -n 1 | grep -o -- '-Wl,--exclude-libs[^ ]*'; tail -n 25 /tmp/build.log
make port-lib-depends-check 2>&1 | tail -n 5; make show=PKGFILE; ls -l /usr/ports/packages/*/all/
""")
    db_server("pgsql", "maiapg", "maiapg")
    show("PostgreSQL with TLS, and its connections logged", sh(r"""cd /var/postgresql/data && openssl req -x509 -newkey rsa:2048 -nodes -keyout server.key -out server.crt -days 30 -subj /CN=db.maia.test 2>/dev/null; chown _postgresql server.key server.crt; chmod 600 server.key
printf "ssl = on
log_connections = on
logging_collector = on
log_directory = 'log'
" >>postgresql.conf; rcctl restart postgresql; sleep 3; tail -n 4 postgresql.conf; grep -v '^#' pg_hba.conf | grep .""")[1])
    show("the package as it is: installed", sh("PATH=$PATH:/usr/local/sbin; pkg_add -I postfix--pgsql%stable 2>&1 | tail -n 6")[1])
    st, o = sh("sh /tmp/t.sh", env=env); show("the package as it is: used", o)
    res("Segmentation fault" in o or "killed by signal 11" in o or "status 139" in o, "the package as it is crashes")
    for f, what in (("b1", "the ports tree"), ("b2", "the change"), ("b3", "the package, built")):
        show(what, sh("sh /tmp/%s.sh" % f)[1])
    show("the new package: installed", sh("PATH=$PATH:/usr/local/sbin; postfix stop; f=$(ls /usr/ports/packages/*/all/postfix-*pgsql*.tgz | head -n 1); echo $f; pkg_add -I -r -D unsigned $f 2>&1 | tail -n 8")[1])
    st, o = sh("sh /tmp/t.sh", env=env); show("the new package: used", o)
    res("p0" in o.split("names of OpenSSL")[0], "it is the package that was built")
    res("signal 11" not in o and "status 139" not in o and o.count("status 0") >= 2 and "root@localhost" in o, "both lookups answer, directly and through proxymap")
    res("status=sent" in o and "TLSv1" in o, "a message sent with STARTTLS is delivered by way of the tables")
    res("SSL enabled" in o, "the connection to PostgreSQL is one with TLS")

def c_my8():
    """OpenBSD: Postfix's MySQL tables with a MySQL 8 server on another host
    (the runner's own), and its password methods"""
    open("/tmp/l.sh", "w").write(r"""
export PATH=$PATH:/usr/local/sbin:/usr/local/bin
t() { echo "== $*"; "$@" & p=$!; ( sleep 20; kill -9 $p 2>/dev/null ) & w=$!; wait $p; echo "status $?"; kill $w 2>/dev/null; }
pkg_add -I postfix--mysql%stable 2>&1 | tail -n 2; pkg_info | grep -e '^postfix' -e '^mariadb'
/etc/rc.d/smtpd stop >/dev/null 2>&1
gw=$(route -n get default | awk '/gateway:/ { print $2 }'); ifconfig | grep 'inet '; echo "gateway $gw"
for h in $gw 10.0.2.2 192.168.122.1; do nc -w 5 $h 3306 </dev/null 2>&1 | head -c 60 | strings | head -n 2 >/tmp/nc.out; [ -s /tmp/nc.out ] && { cat /tmp/nc.out; break; }; echo "nothing at $h"; h=; done
[ -n "$h" ] || exit 0
for u in sha2 native; do for tls in "" "tls_verify_cert = yes"; do
    printf 'hosts = inet:%s:3306\nuser = maia%s\npassword = plain-pw-1\ndbname = maia8\nquery = SELECT 1 WHERE "%%s" = "maia.test"\n%s\n' "$h" "$u" "$tls" >/etc/postfix/$u.cf
    chgrp _postfix /etc/postfix/$u.cf; chmod 640 /etc/postfix/$u.cf
    echo "=== the password by $u, ${tls:-no word about TLS}"
    t postmap -q maia.test mysql:/etc/postfix/$u.cf; t postmap -q maia.test mysql:/etc/postfix/$u.cf
    postconf -e "relay_domains = proxy:mysql:/etc/postfix/$u.cf"; postfix stop >/dev/null 2>&1; sleep 1; postfix start >/dev/null 2>&1; sleep 1
    t postmap -q maia.test proxy:mysql:/etc/postfix/$u.cf
done; done
grep -e signal -e warning /var/log/maillog | sort | uniq -c | tail -n 12
""")
    ask = "sh -c '. ./openbsd/scripts/installer-lib.sh; postfix_pgsql_ok; echo is it mended: $?'"
    show("which Postfix packages there are, and what the installer makes of it", sh("pkg_info -Q postfix; " + ask)[1])
    sh("pkg_add -I postfix--pgsql%stable"); show("the same with it installed", sh("pkg_info -e 'postfix-*-pgsql'; nm -D /usr/local/libexec/postfix/proxymap | grep -c ' T EVP_DigestInit_ex$'; " + ask)[1]); sh("pkg_delete postfix")
    st, o = sh("sh /tmp/l.sh"); show("Postfix and a MySQL 8 server", o)
    res("139" not in o and "signal 11" not in o, "no lookup crashes")

def c_boxes():
    """the menus and lists as this system's own program draws them"""
    prog = {"FreeBSD": "bsddialog", "NetBSD": "cui", "OpenBSD": "dialog"}.get(OS, "whiptail")
    show("the program for menus", sh("MAIA_INSTALL_UNATTENDED=0 sh -c '. ./frontend/ui.sh; menus_package; [ -z \"$menus_pkg\" ] || menus_install' </dev/null")[1], 20)
    env = dict(os.environ, PYTHONPATH="tests/trials/vendor")
    st, o = sh(sys.executable + " tests/boxes.py " + prog, env=env)
    show("the boxes", o)
    res(st == 0, "the boxes have their sides, and no line is cut by " + prog)

OLD_CONFIG = "tests/upgrade/config-1.0.php"
def c_oldweb():
    """a web interface from before 1.05 that no web server serves: left, moved
    to the backup folder, or upgraded"""
    db_server("mysql", "maia", "maia")
    unattended("a mail server and scanner", "DBSERVER=db.maia.test\nMAILDOMAIN=%s\nDELIVERY=local\nPARTS=mx scan cron\nDB_LOAD_TABLES=yes\n" % DOMAIN)
    web = {"FreeBSD": "/usr/local/www/maia", "Linux": "/var/www/html/maia"}.get(OS, "/var/www/maia")
    for menus, do, line, gone in ((True, "leave", "Leave it where", False), (False, "leave", "", False), (True, "move", "Move it to the", True), (True, "convert", "Upgrade it", False)):
        sh("mkdir -p %s && cp -R php/. %s/ && cp %s %s/config.php" % (web, web, OLD_CONFIG, web))
        a = ("pick:" + line if do != "leave" else "enter")
        p = person("the old web interface: %s%s" % (do, "" if menus else ", as plain text"), "./install",
                   [Q("is on this host already", "enter"), Q("What this host does for Maia|type this host's roles", "enter"), Q("What is to be done with it|Leave it where it is .Enter.", a),
                    Q("nstall the web interface's packages", "yes", maybe=True), Q("What the upgrade does|Upgrade now", "yes", maybe=True)], menus, None)
        res(os.path.exists(web + "/config.php") != gone, "the old web interface is %s" % ("in the backup folder" if gone else "there"))
        show("the upgrade's last words", p.log[p.log.rfind("The upgrade is done"):], 60)

def c_later():
    """a database that is not there yet: gone on without it; and one that
    is empty when a host joins"""
    p = person("the database comes later", "./install", new_install("own", dbname="maia_l", dbuser="maia_l", host="127.0.0.1", delivery="none", sa="no")
               + [Q("Enter the database details again", "type:t"), Q("Enter the database details again", "type:l")], True, None)
    show("the installer's last words", p.log[p.log.rfind("The install is done"):], 150)
    db_server("mysql", "maia_l", "maia_l")
    p = person("then, with the database there", "./install", [Q("An install did not finish|is on this host already", "pick:Start the install again"), Q("The answers that were given|Install with these", "yes")], True, None)
    verify("the database came later", p.log, "mx scan web cron", "none")
    sh("$(command -v mariadb || command -v mysql) -u root -e 'DROP DATABASE maia_l; CREATE DATABASE maia_l CHARACTER SET utf8mb4'")
    joins = new_install("mxscan", begin="join", dbname="maia_l", dbuser="maia_l", cron=False, delivery="none")
    joins = [q for q in joins if "Load Maia" not in q.title]
    p = rescue("rescue mode, joins, and the database is empty: no", False, more=joins + [Q("Load Maia's tables into it now", "no")], expect=1)
    p = person("the same: yes", "./install", [Q("An install did not finish|The install that began here", "enter", maybe=True), Q("The answers that were given|Install with these", "yes"), Q("Load Maia's tables into it now", "yes")], False)
    verify("joined an empty database", p.log, "mx scan", "none")

def c_legacy():
    """an earlier Maia, laid out as before 1.05 (Linux) or from FreeBSD's
    package, upgraded by a person"""
    name, cut = ("tests/linux/legacy-upgrade-and-test.sh", 'note "what the upgrade finds by itself"') if OS == "Linux" else ("tests/freebsd/package-upgrade-and-test.sh", 'note "with UPGRADE but not UPGRADE_PACKAGE')
    s = open(name).read()
    open("tests/legacy-part.sh", "w").write(s[:s.index(cut)] + "\nexit 0\n")
    inst = sh("./install -n | sed -n 's|^  sh installers/||p'")[1].strip().replace(".sh", "")
    st, o = sh("bash tests/legacy-part.sh upgrade-from " + inst if OS == "Linux" else "sh tests/legacy-part.sh upgrade-from")
    show("an earlier host", o, 60)
    if not res(st == 0, "a host laid out as an earlier Maia had it: status %d" % st):
        raise SystemError("what the trial starts from is not there")
    found_choice("found: left", "pick:Leave", True, expect=1)
    b = snapshot()
    qs = [Q("is on this host already", "enter"), Q("Is this right", "yes", maybe=True), Q("What this host does for Maia", "enter"), Q("Locked packages|Unlock them for the install", "yes", maybe=True), Q("nstall the web interface's packages", "yes", maybe=True),
          Q("Maia recommends it", "yes", maybe=True), Q("Set TxRep right", "yes", maybe=True), Q("SpamAssassin's rules each night|rules each night", "yes", maybe=True), Q("Maia's configuration files|Bring them up to date", "yes", maybe=True), Q("database's layout", "yes", maybe=True), Q("dump of the database", "yes", maybe=True)]
    person("the earlier Maia: no at the end", "./install", qs + [Q("What the upgrade does|Upgrade now", "no")], True, None)
    unchanged("the earlier Maia: no at the end", b)
    p = person("the earlier Maia, upgraded", "./install", qs + [Q("What the upgrade does|Upgrade now", "yes")], True)
    show("the upgrade's last words", p.log[p.log.rfind("The upgrade is done"):], 150)
    st, o = sh("./install --check --unattended")
    show("./install --check", o, 420)
    res(st in (0, 1), "--check finds no problem after the upgrade (status %d)" % st)
    p = person("upgraded again", "./install", UPGRADE, False, None)
    res("nothing needed changing" in p.log, "an upgrade once more changes nothing")

# (rescue mode's list as plain text, with some lines answered no, or yes)
_rescue = rescue
def rescue(name, menus, tick=(), more=(), dump="no", keep=(), wipe=False, erase=False, **kw):
    if not (keep or wipe or erase):
        return _rescue(name, menus, tick, more, dump, **kw)
    q = [Q("is on this host already|An install did not finish", "pick:Rescue mode"), Q('Type "rescue" to go on', "type:rescue"), Q("Dump the database", dump, maybe=True)] + RESCUE_END + list(more)
    q += [Q(k + ":.*$(\\n.*)?\\Z", "no") for k in keep]
    if wipe:
        q += [Q("Wipe Maia's database:.*\\Z", "yes")]
    if erase:
        q += [Q("Database server:.*\\Z", "yes"), Q("eb server.*\\[y/N\\].*\\Z", "yes"), Q('Type "erase all databases"', "type:erase all databases")]
    q += [Q("Maia's folders:|Database server:|Wipe Maia's|Postfix:|Dovecot:|ClamAV:|SpamAssassin:|Cron jobs:|eb server", "enter", times=0)]
    return person(name, "./install", q, menus, **kw)

CHAINS = {"menus": c_menus, "text": c_text, "hosts": c_hosts, "web": c_web, "ownmail": c_ownmail, "unfinished": c_unfinished, "unattended": c_unattended, "older": c_older, "options": c_options, "clear": c_clear, "oldweb": c_oldweb, "later": c_later, "legacy": c_legacy, "logins": c_logins, "php": c_php, "pfcert": c_pfcert, "pgmap": c_pgmap, "pglink": c_pglink, "pgport": c_pgport, "my8": c_my8, "boxes": c_boxes}
start = time.time()
try:
    CHAINS[chain]()
except Exception as e:
    import traceback
    traceback.print_exc()
    res(False, "the trial itself stopped: %r" % e)
out("\n==================== %s, %s: %d minutes" % (chain, sh("./install -n | head -1")[1].strip(), (time.time() - start) / 60))
for good, text in results:
    if not good:
        out("FAIL - " + text)
n = len([1 for g, _ in results if not g])
out("%d of %d checks failed" % (n, len(results)))
sys.exit(1 if n else 0)
