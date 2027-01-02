<?php
    /*
     * $Id: config.php.dist 1215 2007-11-03 05:02:07Z rjl $
     *
     * A config.php as Maia Mailguard 1.0.x had it, with a site's settings,
     * for tests/upgrade/convert-config-test.sh.
     */

    // Defined log levels:
    $loglevel = LOG_WARNING;

    $debug_popup = false;

    // Language to use for text display
    $default_display_language = "de";

    // Timezone
    date_default_timezone_set('Europe/Berlin');

    // Database connection string: see
    // http://pear.php.net/manual/en/package.database.db.intro-dsn.php
    //$maia_sql_dsn = "dbtype://dbuser:passwd@tcp(hostname:port)/maia";
    $maia_sql_dsn = "mysql://amavis:p%40ss%3Aw0rd@tcp(db.example.net:3307)/maia";
    //$maia_sql_dsn = "pgsql://amavis:passwd@unix(/tmp/.s.PGSQL.5432)/maia";

    $default_session_timeout = 30;

    // the protection levels, as this site had them
    $protection = array(
        'off' => array ('Y','Y','Y','Y','Y','Y','Y','Y','N','N','N','N','N','999','999','999'),
        'low' => array ('N','Y','Y','Y','N','Y','Y','Y','N','N','N','N','N','999','999','999'),
        'medium' => array ('N','N','Y','Y','N','N','Y','Y','N','N','N','N','N','-999','6','6'),
        'high'    => array ('N','N','N','N','N','N','N','N','N','N','N','N','N','-999','4','4')
        );

    $chart_font = "verdana"; // the site's font

    // Smarty, where this host has it
    $smarty_path = "/usr/share/php/smarty/libs";

    $address_rewriting_type = 4;
    $routing_domain = "mail.example.net";

    $auth_method = "pop3";
    $auth_pop3_host = "pop.example.net";
    $auth_pop3_port = 995;

    // settings 1.05 does not have
    $enable_stats_tracking = true;
    $banner_title = "Example Spam Filter";
    if (isset($_SERVER['HTTPS'])) {
        $base_url = "https://maia.example.net/";
    } else {
        $base_url = "http://maia.example.net/";
    }
    ini_set('memory_limit', '128M');

    $auth_external = "/bin/false";
?>
