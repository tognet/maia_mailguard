# legacy-themes.sh: what a site changed in a theme whose pages were
# redesigned goes on in the theme that keeps the old pages. Read by
# maia-upgrade.sh.
#
# Ocean Surf and Desert Sand have new pages, which use none of the old
# templates, stylesheets and scripts. The old pages are themes of their own
# now, ocean_surf_legacy and desert_sand_legacy, with the same files at the
# same places. The upgrade that brings them to a host carries over
#
#   - each file of the old theme that was changed here. As with any theme file
#     that was changed, this version's goes beside it as .pkgnew;
#   - each file the site added to the old theme, a logo say, which its
#     templates may name. The old theme keeps it too.
#
# A later upgrade finds them there, and keeps what was changed as usual. An
# old file that has been carried over then moves to the backup folder with
# the others: see old-files.sh.

# legacy_themes_new DIR: the themes in DIR, the web interface's folder, whose
# legacy theme this upgrade brings, one per line
legacy_themes_new() {
    for _l in php/themes/*_legacy; do
        _t=$(basename "$_l" _legacy)
        [ -d "$_l" ] && [ -d "$1/themes/$_t" ] && [ ! -d "$1/themes/${_t}_legacy" ] && echo "$_t"
    done
    return 0
}

# legacy_themes_carry DIR: once this version's files are in DIR, for the
# themes in $tmp/legacy-new. The changed files that the legacy theme has as
# they were are in $tmp/legacy-carried afterwards, those the site added in
# $tmp/legacy-added, and those of the changed ones that the theme with new
# pages does not have (all but a logo or the like) in $tmp/legacy-hidden.
legacy_themes_carry() {
    : >"$tmp/legacy-carried"; : >"$tmp/legacy-added"; : >"$tmp/legacy-hidden"
    sed -n 's|^[0-9a-f]* php/||p' upgrade/shipped-checksums.txt | sort -u >"$tmp/web-shipped"
    while read -r _t; do
        ( cd "$1/themes/$_t" && find . -type f ! -path './compiled/*' ! -path './cached/*' ! -name '*.pkgnew' ) \
            | sed 's|^\./||' | sort >"$tmp/legacy-files"
        while read -r _f; do
            # (name: what the theme is called)
            [ "$_f" = name ] && continue
            _from=themes/$_t/$_f; _to=themes/${_t}_legacy/$_f
            grep -q -x -F "$(sha256_of "$1/$_from") php/$_from" upgrade/shipped-checksums.txt && continue
            if [ -f "php/$_to" ]; then
                # (the same as the legacy theme's: nothing to carry, and nothing to keep)
                if cmp -s "$1/$_from" "php/$_to"; then echo "$_to" >>"$tmp/legacy-carried"; continue; fi
                put "$1/$_from" "$1/$_to" && pkgnew "php/$_to" "$1/$_to" && echo "$_to" >>"$tmp/legacy-carried"
                [ -f "php/$_from" ] || echo "$_to" >>"$tmp/legacy-hidden"
            elif ! grep -q -x -F "$_from" "$tmp/web-shipped"; then
                make_backup
                put "$1/$_from" "$1/$_to" && echo "$1/$_to" >>"$backup/new.txt" && echo "$_to" >>"$tmp/legacy-added"
            fi
        done <"$tmp/legacy-files"
    done <"$tmp/legacy-new"
}

# theme_name FOLDER: what this version's theme in FOLDER is called
theme_name() { head -n 1 "php/themes/$1/name"; }

# legacy_names: the names of the legacy themes of the themes read from
# standard input: "A", or "A and B"
legacy_names() {
    while read -r _t; do theme_name "${_t}_legacy"; done | sed '$!s/$/ and/' | tr '\n' ' ' | sed 's/ $//'
}

# legacy_themes_say DIR: at the end of the upgrade, where the changes are,
# and how to use them
legacy_themes_say() {
    [ -s "$tmp/legacy-hidden" ] || return 0
    sed 's|^themes/||; s|/.*||; s|_legacy$||' "$tmp/legacy-hidden" | sort -u >"$tmp/legacy-themes"
    echo
    warn "These changes of this site's own do not show until the old pages are turned on:"
    sed 's/^/  /' "$tmp/legacy-hidden"
    echo "The themes have new pages now, which use none of these files. The old pages are"
    echo "themes of their own, $(legacy_names <"$tmp/legacy-themes"), with the changes in"
    echo "them. To turn one on, log in as the superadministrator:"
    echo "  1. Under Admin > Themes, install the legacy theme."
    echo "  2. Each account can choose it on its Settings page then. To have it on the login"
    echo "     page and for new accounts, choose it for the domain @. (Admin > Domains)."
    echo "  3. To move every account of a theme to the legacy one: after step 2, uninstall"
    echo "     the theme they have under Admin > Themes. It can be installed again afterwards."
    if [ -s "$tmp/legacy-added" ]; then
        echo "Files this site had added to the old themes were copied there as well: $(wc -l <"$tmp/legacy-added" | tr -d ' ')"
    fi
}
