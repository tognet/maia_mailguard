[%# The plain-text part of the quarantine digest. digest.tpl holds the mail
    headers and the HTML part, and says what can be used in both; this file is
    the text body only, and the digest is sent with both. Without this file the
    digest is HTML only.
    Write it in UTF-8 (plain ASCII is UTF-8). Values are not HTML-escaped
    here, and the links stand on lines of their own so that mail programs
    make them clickable. -%]
Maia Mailguard:
[%- IF held_count; ' '; held_count; held_count == 1 ? ' message held' : ' messages held'; ',' IF delivered_count; END;
    IF delivered_count; ' '; delivered_count; IF !held_count; delivered_count == 1 ? ' message' : ' messages'; END; ' delivered'; END %]

If a decision was wrong, open the link under that message: "Release" for one
that was held by mistake, "Report spam" for a delivered one that is spam. The
page that opens asks you to confirm before anything is done.

To manage your Maia Mailguard account, log in here:
[% baseurl %]/confirm.php?id=[% maia_user_id %]&euid=[% euid %]&ts=[% date | uri %]&token=[% confirm_token %]&manage=true
[% FOREACH r IN list -%]
[% FOREACH l IN r -%]


==== [% titles.${l.key} %]: [% l.value.size %] ====
[% FOREACH l.value -%]

Subject:  [% subject %]
From:     [% sender %]
Received: [% received_date.replace(':\d\d$', '') %]
[% IF l.key == 'spam' || l.key == 'ham' -%]
Score:    [% score %]
[% END -%]
[% IF l.key == 'ham' %]Report spam[% ELSE %]Release[% END %]:
[% baseurl %]/rescue.php?id=[% maia_user_id %]&euid=[% euid %]&token=[% token %]&user_token=[% confirm_token %]&type=[% l.key %]
Read it:
[% baseurl %]/viewer.php?id=[% maia_user_id %]&euid=[% euid %]&token=[% token %]&user_token=[% confirm_token %]&cache_type=[% l.key %]&mail_id=[% mail_id %]
[% END -%]
[% END -%]
[% IF loop.last -%]


==== Is everything else right? ====

This confirms all remaining messages, and clears them from your quarantine
and your list of delivered mail:
[% baseurl %]/confirm.php?id=[% maia_user_id %]&euid=[% euid %]&ts=[% date | uri %]&token=[% confirm_token %][% report_types %]
[% END -%]
[% END -%]

[% IF expiry_period -%]
Held messages are deleted after [% expiry_period %] days.
[% END -%]
Questions? Write to [% admin_email %].
