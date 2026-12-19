#!/bin/sh
# warnings.sh PLATFORM KIND:FILE...: the warnings in an install's output and
# reports, each checked against tests/expected-warnings.txt. One that is not
# listed there is a failed check: a warning is a problem until someone has
# looked at it and written down why it is all right.
#
# PLATFORM is the installer or system the test runs on (debian-13,
# freebsd-15, openbsd, netbsd...), matched against the list's first column.
# Each FILE is read as KIND says:
#   install, upgrade  the installer's or the upgrade's output: its warning:
#                     and error: lines, and lines from the programs it runs
#                     that say they warn, failed, are deprecated, missing or
#                     not installed (unmet requirements, Can't locate...)
#   configtest.pl     configtest.pl's output: rows whose result is not OK
#                     or PASSED
#   configtest.php    admin/configtest.php's page as fetched: rows that say
#                     SKIPPED or FAILED, and what PHP printed into the page
#   maillog           the mail log while the test ran (journalctl's output
#                     on Linux): maiad's lines that warn or report trouble,
#                     an error or a failure, and Postfix's warning:, error:,
#                     fatal: and panic: lines
# It prints each warning, with its reason when it is expected, and exits 1
# when one is not expected, 0 otherwise.
#
# tests/expected-warnings.txt: one warning a line, four fields separated by
# a tab: the platforms (comma-separated shell patterns: *, netbsd, debian-*),
# the kind (or *), an extended regular expression the line has to match, and
# why it is expected. Lines starting with # are comments.
cd "$(dirname "$0")/.." || exit 2
platform=$1
shift
list=tests/expected-warnings.txt
found=$(mktemp /tmp/warnings.XXXXXX) || exit 2
trap 'rm -f "$found"' EXIT

for arg in "$@"; do
  kind=${arg%%:*}
  file=${arg#*:}
  [ -s "$file" ] || continue
  case "$kind" in
  install|upgrade)
    # the installer's own lines, and what the programs it runs say
    tr -d '\033' <"$file" | sed 's/\[[0-9;]*m//g' \
      | grep -i -E -e '^(warning|error):' -e 'warn' -e 'deprecat' -e 'unmet' \
          -e 'not installed' -e "can't locate" -e 'no such file' -e 'failed' \
          -e 'partial install' -e 'permission denied' -e 'not found' \
      | grep -v -E -e '^ok:' -e '^==>' -e '^(ok|skip|FAIL) +- ' \
          -e 'warnings: 0, errors: 0$'
    ;;
  configtest.pl)
    awk -F' : ' 'NF >= 2 { r = $NF; sub(/^ +/, "", r); if (r !~ /^(OK|PASSED)/) print }' "$file"
    ;;
  configtest.php)
    # the page as fetched: a row a line ("gd graphics library | SKIPPED:
    # ..."), and what PHP printed into it (Warning:, Deprecated:, Notice:)
    tr '\n\r' '  ' <"$file" | awk '{
      n = split($0, row, /<\/?[Tt][Rr][^>]*>|<[Bb][Rr][^>]*>|<\/?[Tt][Aa][Bb][Ll][Ee][^>]*>/)
      for (i = 1; i <= n; i++) {
        r = row[i]
        gsub(/<\/[Tt][Dd]>/, " | ", r)
        gsub(/<[^>]*>/, "", r)
        gsub(/&nbsp;/, " ", r)
        gsub(/[ \t]+/, " ", r)
        sub(/[ |]+$/, "", r)
        print r
      }
    }' | grep -E -e 'SKIPPED|FAILED|(Warning|Deprecated|Notice|Fatal error|Parse error):'
    ;;
  maillog)
    sed -n -E 's/^.*[ /](maiad|postfix\/[a-z0-9_-]+)\[[0-9]+\]: (\([0-9-]+\) )?/\1: /p' "$file" \
      | grep -i -E -e '^maiad: .*(warn|trouble|error|fail|panic|died|fatal)' \
          -e '^postfix/[^:]*: (warning|error|fatal|panic):'
    ;;
  *)
    echo "warnings.sh: $kind: not a kind of file it reads" >&2
    exit 2
    ;;
  esac | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | cut -c1-300 | sed "s|^|$kind	|"
done | sort -u >"$found"

# each warning against the list
awk -F'\t' -v platform="$platform" '
  function glob_matches(globs, name,    n, i, g, parts) {
    n = split(globs, parts, ",")
    for (i = 1; i <= n; i++) {
      g = parts[i]
      gsub(/^ +| +$/, "", g)
      gsub(/\./, "\\.", g)
      gsub(/\*/, ".*", g)
      gsub(/\?/, ".", g)
      if (name ~ ("^" g "$")) return 1
    }
    return 0
  }
  FILENAME == ARGV[1] {
    if ($0 ~ /^#/ || $0 ~ /^[[:space:]]*$/ || NF < 4) next
    if (!glob_matches($1, platform)) next
    n++; ekind[n] = $2; ere[n] = $3; why[n] = $4
    next
  }
  {
    kind = $1
    line = substr($0, length(kind) + 2)
    reason = ""
    for (i = 1; i <= n; i++)
      if ((ekind[i] == "*" || ekind[i] == kind) && line ~ ere[i]) { reason = why[i]; break }
    if (reason != "") {
      printf "ok   - expected warning (%s), %s: %s\n", reason, kind, line
    } else {
      printf "FAIL - warning, %s: %s\n", kind, line
      bad++
    }
  }
  END {
    if (bad) printf "%d warning(s) not in tests/expected-warnings.txt: look at each, then fix it or list it there with why it is all right\n", bad
    exit bad ? 1 : 0
  }' "$list" "$found"
