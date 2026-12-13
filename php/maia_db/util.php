<?php
    /*
     * get_config_value(): Returns the value corresponding to a single
     *                     key from the system configuration table.  This
     *                     is a convenient way to read one configuration
     *                     setting, but if multiple configuration settings
     *                     are required, it becomes more efficient to
     *                     use a manual query, rather than calling this
     *                     function repeatedly.
     */
function get_config_value($key)
{
    global $dbh;

    $sth = $dbh->prepare("SELECT " . $key . " FROM maia_config WHERE id = 0");

    $sth->execute();
    
    while ($row = $sth->fetch(PDO::FETCH_ASSOC)) {
        $value = $row[$key];
    }

    return $value;
}


function get_database_type($dbh)
{
try {
    $driverName = $dbh->getAttribute(PDO::ATTR_DRIVER_NAME);
    }  catch (PDOException $e) {
    echo "Connection failed: " . $e->getMessage();
    }
    return $driverName;
}

    /*
     * generate_random_password(): Generates an 8-character alphanumeric
     *                             password, and returns both the password
     *                             and its corresponding MD5 hash.
     */
function generate_random_password()
{
    $password_length = 8;

    for ($i = "A"; $i < "Z"; $i++) {
        $chars[] = $i;
    }
    for ($i = "a"; $i < "z"; $i++) {
        $chars[] = $i;
    }
    for ($i = "0"; $i < "9"; $i++) {
        $chars[] = $i;
    }

    $password = "";
    for ($i = 0; $i < $password_length; $i++) {
        $password .= $chars[mt_rand(0, count($chars)-1)];
    }
    $digest = md5($password);

    return array($password, $digest);
}


function get_chart_colors()
{
    global $dbh;

    $sth = $dbh->prepare(
        "SELECT chart_suspected_ham_colour AS sh, chart_ham_colour AS h, chart_wl_colour as wl, " .
                      "chart_bl_colour as bl, chart_suspected_spam_colour as ss, chart_spam_colour as s, " .
                      "chart_fp_colour as fp, chart_fn_colour as fn, chart_virus_colour as v " .
              "FROM maia_config WHERE id=0"
    );

    $sth->execute();
    
    if ($row = $sth->fetch()) {
        $value = $row;
    }

    $value["bf"] = "#C9BBFF";
    $value["bh"] = "#FFCC79";
    $value["os"] = "#FF8080";

    return $value;
}

    /*
     * Pager_Wrapper_DB(): Runs $query for one page of its rows and
     *                     returns that page's rows ('data') with what is
     *                     needed to move between pages: the page links
     *                     ('links'), the current page and the number of
     *                     pages ('page_numbers'), the first and last row
     *                     numbers of the page ('from', 'to') and the
     *                     number of rows in all ('totalItems').
     *
     *                     $pager_options are those of PEAR's Pager;
     *                     'perPage' is the number of rows on a page, and
     *                     'totalItems' the number of rows in all, which
     *                     is counted here if it is not given. The page
     *                     asked for comes from the request (pageID).
     *                     With $disabled set, all rows are returned as
     *                     one page.
     */
function Pager_Wrapper_DB(&$db, $query, $pager_options = array(), $disabled = false, $fetchMode = null,     $dbparams = null)
{
    if ($dbparams === null) {
        $dbparams = array();
    }

    if (!array_key_exists('totalItems', $pager_options)) {
        try {
            $sth = $db->prepare("SELECT COUNT(*) FROM (" . $query . ") AS pager_rows");
            $sth->execute($dbparams);
        } catch (PDOException $e) {
            die("Action failed: " . $e->getMessage());
        }
        $pager_options['totalItems'] = (int) $sth->fetchColumn();
    }
    $pager_options['totalItems'] = (int) $pager_options['totalItems'];

    // A page holds at least one row.
    $per_page = isset($pager_options['perPage']) ? (int) $pager_options['perPage'] : 10;
    if ($per_page < 1) {
        $per_page = 1;
    }
    $pager_options['perPage'] = $per_page;

    $pager_options['delta'] = 3;
    include_once 'Pager/Pager.php';
    $pager =& Pager::factory($pager_options);

    $page = array();
    $page['totalItems'] = $pager_options['totalItems'];
    $page['links'] = $pager->links;
    $page['page_numbers'] = array(
        'current' => $pager->getCurrentPageID(),
        'total'   => $pager->numPages()
    );
    list($page['from'], $page['to']) = $pager->getOffsetByPageId();

    // Only the rows of this page. MySQL, MariaDB and PostgreSQL all take
    // LIMIT ... OFFSET ...; both numbers are integers worked out above.
    if (!$disabled) {
        $query .= " LIMIT " . $per_page . " OFFSET " . max(0, (int) $page['from'] - 1);
    }

    try {
        $sth = $db->prepare($query);
        $sth->execute($dbparams);
    } catch (PDOException $e) {
        die("Action failed: " . $e->getMessage());
    }

    $page['data'] = array();

    while ($row = ($fetchMode === null ? $sth->fetch() : $sth->fetch($fetchMode))) {
        $page['data'][] = $row;
    }
    if ($disabled) {
        $page['links'] = '';
        $page['page_numbers'] = array(
            'current' => 1,
            'total'   => 1
        );
    }

    return $page;
}


function sql_check($res, $function, $text="")
{
    global $logger;
    // if (PEAR::isError($res)) {
    if ((new PEAR)->isError($res)) {
        $logger->err("$function  " . $res->getMessage() . " " . $text);
    }
}

function response_text($cache_type)
{
    global $lang;
    switch($cache_type) {
    case "ham":
        return array($lang['button_confirm_ham'], $lang['button_report_spam'], $lang['button_ns_delete']);
    case "spam":
        return array($lang['button_rescue'], $lang['button_confirm_spam'], $lang['button_ns_delete']);
    case "virus":
        return array($lang['button_rescue'], $lang['button_report'], $lang['button_delete']);
    case "header":
        return array($lang['button_rescue'], $lang['button_report_spam'], $lang['button_ns_delete']);
    case "attachment":
        return array($lang['button_rescue'], $lang['button_report_spam'], $lang['button_delete']);
    }
}

    /*
     * usable_theme_path(): Returns the first of the given theme folder
     *                      names that can be used, or false if none can.
     *                      A name can be used if it is a plain folder
     *                      name and that folder is there under
     *                      $themes_dir. "common" is never a theme: it
     *                      holds what all themes share.
     */
function usable_theme_path($candidates, $themes_dir)
{
    foreach ($candidates as $path) {
        if (is_string($path) && $path != "common"
            && preg_match('/^[A-Za-z0-9_-]{1,30}$/', $path)
            && is_dir($themes_dir . "/" . $path)
        ) {
            return $path;
        }
    }

    return false;
}

    /*
     * current_theme_path(): The folder, under themes/, of the theme a page
     *                       is shown in for this account: the account's own
     *                       theme, else the default account's ("@."), else
     *                       one of the two themes that come with Maia. A
     *                       theme whose folder is gone is passed over.
     *                       False if none of them is there.
     */
function current_theme_path($user_id)
{
    global $dbh;

    $sth = $dbh->prepare(
        "SELECT maia_users.id, user_name, maia_themes.path ".
              "FROM maia_users ".
              "LEFT JOIN maia_themes ON maia_users.theme_id = maia_themes.id ".
              "WHERE maia_users.id = ? OR maia_users.user_name = '@.' ".
        "ORDER BY maia_users.id DESC"
    );
    $sth->execute(array($user_id));

    $own_theme = array();
    $other_themes = array();
    while ($row = $sth->fetch()) {
        if ($user_id && $row['id'] == $user_id) {
            $own_theme[] = $row['path'];
        } else {
            $other_themes[] = $row['path'];
        }
    }
    return usable_theme_path(
        array_merge($own_theme, $other_themes, array('ocean_surf', 'desert_sand')),
        dirname(__FILE__) . "/../themes"
    );
}

    /*
     * theme_takes_shared_pages(): True for a theme made for the pages all
     *                             themes share (themes/common), which it
     *                             styles with its css/theme.css: Ocean Surf
     *                             and Desert Sand since the redesign. Its
     *                             own templates/ folder and code/smarty.php
     *                             are not used, so that files an upgrade
     *                             left from before the redesign cannot
     *                             bring old pages back. A theme without
     *                             css/theme.css (the legacy themes, or one
     *                             made in the old way) brings its own pages.
     */
function theme_takes_shared_pages($theme_dir)
{
    return is_file(rtrim($theme_dir, "/") . "/css/theme.css")
        && is_dir(dirname(__FILE__) . "/../themes/common/templates");
}

    /*
     * theme_has_own_page(): True if the theme the logged-in account sees
     *                       brings this page itself (themes/<theme>/
     *                       templates/<template>) instead of taking the one
     *                       all themes share. The legacy themes bring every
     *                       page, as it was before the redesign: where a
     *                       page then behaved differently (where a form
     *                       leads afterwards, what an empty list does), the
     *                       code asks here and keeps to the old way for them.
     */
function theme_has_own_page($template)
{
    global $uid;
    static $path = null;

    if ($path === null) {
        $path = current_theme_path(isset($uid) ? $uid : 0);
    }
    $theme_dir = dirname(__FILE__) . "/../themes/" . $path;
    return $path !== false && !theme_takes_shared_pages($theme_dir) && is_file($theme_dir . "/templates/" . $template);
}

    /*
     * language_or_default(): $code if it names a language Maia has (two
     *                        letters with a folder under locale/), else
     *                        the default display language. For a language
     *                        asked for in a page's address, whose files the
     *                        page then loads.
     */
function language_or_default($code)
{
    global $default_display_language;

    $code = is_string($code) ? strtolower(trim($code)) : "";
    if (preg_match('/^[a-z]{2}$/', $code) && is_file(dirname(__FILE__) . "/../locale/" . $code . "/display.php")) {
        return $code;
    }
    return $default_display_language;
}

    /*
     * language_label(): A language's name from maia_languages as plain
     *                   text. The names are stored with HTML entities
     *                   (&#x0420;..., Fran&ccedil;ais), which the legacy
     *                   themes print as they are; the shared templates
     *                   escape what they print, so they are given the
     *                   names decoded.
     */
function language_label($name)
{
    return html_entity_decode($name, ENT_QUOTES | ENT_HTML5, 'UTF-8');
}

    /*
     * admin_tabs(): The administration pages as tabs, for the redesigned
     *               themes, as array(name, href, label): the overview, Users
     *               and Domains for every administrator; for a
     *               superadministrator also Virus Aliases, Languages,
     *               Themes, System Configuration and (where statistics are
     *               kept) Statistics; and Help. The labels are the
     *               administration menu's own (locale/.../admindex.php).
     */
function admin_tabs($user_id)
{
    global $display_language, $sid;
    global $lang;

    $menu = $lang;
    $menu_file = "./locale/" . $display_language . "/admindex.php";
    if (is_file($menu_file)) {
        // read in a scope of its own: the page's own strings stay as they are
        $menu = (function ($file, $lang) {
            include $file;
            return $lang;
        })($menu_file, $lang);
    }
    $label = function ($key, $fallback) use ($menu) {
        return isset($menu[$key]) ? $menu[$key] : $fallback;
    };

    $tabs = array(
        array('name' => 'index', 'href' => "admindex.php$sid", 'label' => $label('menu_admin', 'Admin')),
        array('name' => 'users', 'href' => "adminusers.php$sid", 'label' => $label('menu_users', 'Users')),
        array('name' => 'domains', 'href' => "admindomains.php$sid", 'label' => $label('menu_domains', 'Domains'))
    );
    if (is_superadmin($user_id)) {
        $tabs[] = array('name' => 'viruses', 'href' => "adminviruses.php$sid", 'label' => $label('menu_viruses', 'Virus Aliases'));
        $tabs[] = array('name' => 'languages', 'href' => "adminlanguages.php$sid", 'label' => $label('menu_languages', 'Languages'));
        $tabs[] = array('name' => 'themes', 'href' => "adminthemes.php$sid", 'label' => $label('menu_themes', 'Themes'));
        $tabs[] = array('name' => 'system', 'href' => "adminsystem.php$sid", 'label' => $label('menu_system', 'System Configuration'));
        if (get_config_value("enable_stats_tracking") == 'Y') {
            $tabs[] = array('name' => 'statistics', 'href' => "adminstats.php$sid", 'label' => $label('menu_statistics', 'Statistics'));
        }
    }
    $tabs[] = array('name' => 'help', 'href' => "adminhelp.php$sid", 'label' => $label('menu_help', 'Help'));
    return $tabs;
}

    /*
     * assign_admin_tabs(): Gives an administration page its tabs and its
     *                      title, the tab's label, for the redesigned
     *                      themes.
     */
function assign_admin_tabs($smarty, $user_id, $current)
{
    $tabs = admin_tabs($user_id);
    $title = "";
    foreach ($tabs as $tab) {
        if ($tab['name'] == $current) {
            $title = $tab['label'];
        }
    }
    $smarty->assign("admin_tabs", $tabs);
    $smarty->assign("admin_tab", $current);
    $smarty->assign("admin_title", $title);
}

function get_default_theme()
{
    global $dbh;
    $sth = $dbh->prepare("SELECT theme_id FROM maia_users WHERE user_name=?");
    $sth->execute(array('@.'));

    // One row is read. (A second read of the same result found nothing
    // and replaced the answer with false, so no default was ever found.)
    if ($row = $sth->fetch(PDO::FETCH_ASSOC)) {
        $default_theme_id = $row['theme_id'];
    } else {
        // ack! no default?
        $default_theme_id = false;
    }

    return $default_theme_id;
}
