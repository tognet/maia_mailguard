# packages-lib.sh: pkg_add_all, for the OpenBSD package lists
# (scanner-packages.sh, web-packages.sh), read from the top of the source
# tree after installer-lib.sh.

# pkg_add_all NAME...: the packages installed, and each one checked
# afterwards: pkg_add -I says "Can't find NAME" for one it does not have,
# and still ends with status 0. A NAME may name a branch (php-gd%8.3). The
# missing ones are named; status 1 if there are any.
pkg_add_all() {
  pkg_add -I "$@"
  _missing=
  for _p in "$@"; do
    case "$_p" in
    *%*) _spec="${_p%%\%*}-${_p#*%}*" ;;
    *) _spec="$_p-*" ;;
    esac
    pkg_info -e "$_spec" >/dev/null 2>&1 || _missing="$_missing $_p"
  done
  if [ -n "$_missing" ]; then
    warn "not installed:$_missing"
    return 1
  fi
  return 0
}
