<?php
    /*
     * Personalized filter training: with a Bayes database for each account
     * ($sa_per_user_bayes in config.php), how far an account's own database
     * has learned, and how recently the account confirmed mail. Shown on the
     * Welcome page and after confirming a mail list in the redesigned themes;
     * $show_filter_training = false in config.php turns it off.
     */

    /*
     * filter_training(): The account's training, or null when there is
     *                    nothing to show: switched off in config.php, spam
     *                    filtering off, a domain's or the system's default
     *                    account (never a database of its own), spam checks
     *                    bypassed for all of the account's addresses, or
     *                    SpamAssassin's Bayes data not kept in the Maia
     *                    database.
     *
     *   min_ham, min_spam          the minimums (bayes_min_ham_num and
     *                              bayes_min_spam_num in config.php)
     *   ham, spam                  learned so far (bayes_vars)
     *   ham_waiting, spam_waiting  marked as non-spam or spam, to be learned
     *                              at the next learning run
     *   active                     both minimums learned: SpamAssassin uses
     *                              the account's own database
     *   days                       days since the last confirmation, null if
     *                              there is none on record
     *   state                      once active: good (a confirmation in the
     *                              last $filter_training_warn_days days),
     *                              warn, or bad (none in more than
     *                              $filter_training_stale_days days)
     *   ham_list                   false when non-spam cannot be confirmed:
     *                              without false-negative management every
     *                              delivered message is learned as non-spam
     *                              and there is no list to confirm from
     */
function filter_training($euid)
{
    global $dbh, $sa_per_user_bayes, $show_filter_training,
           $bayes_min_ham_num, $bayes_min_spam_num,
           $filter_training_warn_days, $filter_training_stale_days;

    if (empty($sa_per_user_bayes) || (isset($show_filter_training) && !$show_filter_training)
        || $euid <= 0 || is_a_domain_default_user($euid)
        || get_config_value("enable_spam_filtering") != 'Y') {
        return null;
    }

    // Spam checks on for at least one of the account's addresses
    $sth = $dbh->prepare(
        "SELECT COUNT(*) FROM users LEFT JOIN policy ON users.policy_id = policy.id " .
        "WHERE users.maia_user_id = ? " .
        "AND (policy.bypass_spam_checks IS NULL OR policy.bypass_spam_checks <> 'Y')"
    );
    $sth->execute(array($euid));
    $checked = (int) $sth->fetchColumn();
    $sth->closeCursor();
    if ($checked == 0) {
        return null;
    }

    $t = array(
        "min_ham"  => (isset($bayes_min_ham_num) && intval($bayes_min_ham_num) > 0) ? intval($bayes_min_ham_num) : 200,
        "min_spam" => (isset($bayes_min_spam_num) && intval($bayes_min_spam_num) > 0) ? intval($bayes_min_spam_num) : 200,
        "ham" => 0,
        "spam" => 0,
        "ham_waiting" => 0,
        "spam_waiting" => 0,
    );
    try {
        $sth = $dbh->prepare("SELECT ham_count, spam_count FROM bayes_vars WHERE username = ?");
        $sth->execute(array("maia-user-" . intval($euid)));
        if ($row = $sth->fetch()) {
            $t["ham"] = intval($row["ham_count"]);
            $t["spam"] = intval($row["spam_count"]);
        }
        $sth->closeCursor();
    } catch (Exception $e) {
        // e.g. SpamAssassin's Bayes data is not kept in the Maia database
        return null;
    }

    // Marked (G)ood or (C)onfirmed spam, learned and removed at the next
    // learning run (process-quarantine.pl)
    $sth = $dbh->prepare(
        "SELECT type, COUNT(*) AS items FROM maia_mail_recipients " .
        "WHERE recipient_id = ? AND type IN ('C', 'G') GROUP BY type"
    );
    $sth->execute(array($euid));
    while ($row = $sth->fetch()) {
        if ($row["type"] == 'G') {
            $t["ham_waiting"] = intval($row["items"]);
        } else {
            $t["spam_waiting"] = intval($row["items"]);
        }
    }
    $sth->closeCursor();

    $t["ham_list"] = (get_config_value("enable_false_negative_management") == 'Y');
    $t["active"] = ($t["ham"] >= $t["min_ham"] && $t["spam"] >= $t["min_spam"]);

    // The last confirmation: the newest mail confirmed as spam, reported as
    // missed spam or rescued (and confirmed as non-spam, when that is done by
    // hand), going by the dates kept in the account's statistics. Mail marked
    // and not learned yet was marked today. Without false-negative
    // management maiad marks all delivered mail as non-spam itself, so that
    // says nothing about the account.
    $kinds = array("spam", "fn", "fp");
    if ($t["ham_list"]) {
        $kinds[] = "ham";
    }
    $last = null;
    if ($t["spam_waiting"] > 0 || ($t["ham_list"] && $t["ham_waiting"] > 0)) {
        $last = date("Y-m-d");
    } else {
        $columns = array();
        foreach ($kinds as $kind) {
            $columns[] = "newest_" . $kind . "_date";
        }
        $sth = $dbh->prepare("SELECT " . implode(", ", $columns) . " FROM maia_stats WHERE user_id = ?");
        $sth->execute(array($euid));
        if ($row = $sth->fetch(PDO::FETCH_ASSOC)) {
            foreach ($row as $date) {
                if (!empty($date) && ($last === null || substr($date, 0, 10) > $last)) {
                    $last = substr($date, 0, 10);
                }
            }
        }
        $sth->closeCursor();
    }
    $t["days"] = null;
    if ($last !== null && preg_match('/^\d{4}-\d{2}-\d{2}$/', $last)) {
        $diff = (new DateTime($last))->diff(new DateTime("today"));
        $t["days"] = $diff->invert ? 0 : $diff->days;
    }

    $warn = (isset($filter_training_warn_days) && intval($filter_training_warn_days) > 0) ? intval($filter_training_warn_days) : 14;
    $stale = (isset($filter_training_stale_days) && intval($filter_training_stale_days) > 0) ? intval($filter_training_stale_days) : 60;
    $stale = max($stale, $warn);
    if ($t["days"] === null) {
        $t["state"] = "warn";
    } elseif ($t["days"] <= $warn) {
        $t["state"] = "good";
    } elseif ($t["days"] <= $stale) {
        $t["state"] = "warn";
    } else {
        $t["state"] = "bad";
    }
    return $t;
}


    /*
     * filter_training_note(): After confirming a mail list, before the
     *                         account's own database is in use: how many
     *                         more it needs, or that the next learning run
     *                         brings it to the minimums. "" when there is
     *                         nothing to say.
     */
function filter_training_note($euid)
{
    global $lang;

    $t = filter_training($euid);
    if ($t === null || $t["active"]) {
        return "";
    }
    $ham = $t["ham"] + $t["ham_waiting"];
    $spam = $t["spam"] + $t["spam_waiting"];
    $short = array();
    if ($ham < $t["min_ham"]) {
        $short[] = sprintf($lang['text_training_note_ham'], $ham, $t["min_ham"], $t["min_ham"] - $ham);
    }
    if ($spam < $t["min_spam"]) {
        $short[] = sprintf($lang['text_training_note_spam'], $spam, $t["min_spam"], $t["min_spam"] - $spam);
    }
    if (empty($short)) {
        return sprintf($lang['text_training_note_ready'], $t["min_ham"], $t["min_spam"]);
    }
    return sprintf($lang['text_training_note'], implode(", ", $short));
}

?>
