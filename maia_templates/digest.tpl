[%# The quarantine digest: the mail's headers, an empty line, and its HTML part.
    (digest-text.tpl, beside this file, is the plain-text part.)

    What can be used here:
      recipient, admin_email   whose digest it is, and whom to ask
      held_count, delivered_count   how many messages it lists
      list     the parts of the digest, in the order of @report_order in
               maia.conf; each is spam, virus, attachment, header or ham, and
               has its messages: token, received_date, sender, subject,
               mail_id and, for spam and ham, score
      titles   the headings of the parts, $titles in maia.conf
      baseurl, maia_user_id, euid, confirm_token, date, report_types
               what the links are made of
      expiry_period   the days until a held message is deleted

    Mail programs know little of today's HTML: hence the tables, and the
    styles in each element. Keep each line under 900 characters.

    The colors of each part: of its heading, the heading's text, and its rows,
    two taken in turn. They are those of the lists in the web interface. -%]
[% colors = {
    spam       = [ '#FFB0B0', '#3B0A0E', '#FFDCDC', '#FFCFCF' ],
    ham        = [ '#E4E36A', '#2B2A00', '#F8F7D6', '#F1F0C2' ],
    virus      = [ '#A6FFA6', '#0B3B14', '#DFFBDF', '#D0F5D0' ],
    attachment = [ '#C9BBFF', '#1F1147', '#ECE8FC', '#E1DAF8' ],
    header     = [ '#FFB040', '#3D2400', '#FFE9C6', '#FFDFAD' ]
   };
   font = "font-family: 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif";
   blue = '#0A4A6E';
   red  = '#B3261E';
   account = "id=$maia_user_id&amp;euid=$euid";
   confirm = BLOCK; "$baseurl/confirm.php?$account&amp;ts="; date | uri; "&amp;token=$confirm_token"; END;
   the_rest = BLOCK; confirm; report_types | html; END -%]
[%# button(link, words, color) -%]
[% MACRO button(link, words, color) BLOCK -%]
<table role="presentation" class="button" cellpadding="0" cellspacing="0" border="0" align="right">
<tr><td bgcolor="[% color %]" align="center" style="background-color: [% color %]; border-radius: 6px; mso-padding-alt: 7px 16px">
<a href="[% link %]"
style="display: inline-block; padding: 7px 16px; [% font %]; font-size: 14px; line-height: 20px; font-weight: bold; color: #FFFFFF; text-decoration: none">[% words %]</a></td></tr>
</table>
[% END -%]
To: [% recipient %]
From: Maia Mailguard <[% admin_email %]>
Reply-To: Maia Mailguard <[% admin_email %]>
Subject: Maia Mailguard Quarantine Digest
MIME-Version: 1.0
Content-Type: text/html; charset=ISO-8859-1
Content-Transfer-Encoding: 7bit

<!DOCTYPE html>
<html lang="en">
<head>
<meta http-equiv="Content-Type" content="text/html; charset=ISO-8859-1">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light">
<title>Maia Mailguard Quarantine Digest</title>
<style>
/* a telephone: the buttons under the message, and larger */
@media only screen and (max-width: 600px) {
  .page { padding: 0 !important; }
  .inside { padding-left: 12px !important; padding-right: 12px !important; }
  .message, .action { display: block !important; width: auto !important; text-align: left !important; }
  .message { padding: 12px 14px 0 !important; }
  .action { padding: 10px 14px 14px !important; }
  .sender { display: block !important; }
  .dot { display: none !important; }
  .button, .also { float: none !important; display: inline-block !important; vertical-align: middle !important; }
  .button a { padding: 11px 20px !important; font-size: 15px !important; line-height: 22px !important; }
  .also { padding: 11px 0 11px 16px !important; font-size: 15px !important; line-height: 22px !important; }
  .rest .button, .rest .button tbody, .rest .button tr, .rest .button td, .rest .button a { display: block !important; }
}
</style>
</head>
<body style="margin: 0; padding: 0; background-color: #F3FAFE">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#F3FAFE" style="background-color: #F3FAFE">
<tr><td class="page" align="center" style="padding: 24px 12px">
<table role="presentation" width="680" cellpadding="0" cellspacing="0" border="0" style="width: 100%; max-width: 680px; [% font %]; font-size: 15px; line-height: 22px; color: #0F2533; text-align: left">
<tr bgcolor="#28CAFF">
<td class="inside" style="background-color: #28CAFF; padding: 16px 0 16px 24px"><h1 style="margin: 0; [% font %]; font-size: 22px; line-height: 28px; color: #062B40">Maia Mailguard</h1></td>
<td class="inside" align="right" style="background-color: #28CAFF; padding: 16px 24px 16px 12px"><a href="[% confirm %]&amp;manage=true"
style="font-weight: bold; color: #062B40; white-space: nowrap">Log in</a></td>
</tr>
<tr><td class="inside" colspan="2" bgcolor="#FFFFFF" style="background-color: #FFFFFF; padding: 20px 24px 24px">
<p style="margin: 0 0 4px; font-size: 19px; line-height: 26px; font-weight: bold">
[%- IF held_count; held_count; held_count == 1 ? ' message held' : ' messages held'; ', ' IF delivered_count; END;
    IF delivered_count; delivered_count; IF !held_count; delivered_count == 1 ? ' message' : ' messages'; END; ' delivered'; END -%]
</p>
<p style="margin: 0 0 20px; color: #45596A">For [% recipient | html %]. If a decision was wrong, use that message's button.</p>
[% FOREACH r IN list -%]
[% FOREACH l IN r -%]
[% color = colors.${l.key}; released = l.key != 'ham' -%]
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin: 0 0 20px">
<tr bgcolor="[% color.0 %]">
<td style="background-color: [% color.0 %]; padding: 9px 14px"><h2 style="margin: 0; [% font %]; font-size: 15px; line-height: 22px; color: [% color.1 %]">[% titles.${l.key} | html %]</h2></td>
<td align="right" style="background-color: [% color.0 %]; padding: 9px 14px; font-weight: bold; color: [% color.1 %]">[% l.value.size %]</td>
</tr>
[% FOREACH l.value -%]
[% row = loop.index % 2 ? color.3 : color.2;
   act = "$baseurl/rescue.php?$account&amp;token=$token&amp;user_token=$confirm_token&amp;type=$l.key" -%]
<tr><td colspan="2">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
<tr bgcolor="[% row %]">
<td class="message" style="background-color: [% row %]; padding: 11px 14px; word-break: break-word">
<a href="[% baseurl %]/viewer.php?[% account %]&amp;token=[% token %]&amp;user_token=[% confirm_token %]&amp;cache_type=[% l.key %]&amp;mail_id=[% mail_id %]"
style="font-weight: bold; color: #0F2533">[% subject | html %]</a><br>
<span style="font-size: 13px; line-height: 20px; color: #3E4C57"><span class="sender">[% sender | html %]</span>
<span class="dot">&middot;</span> [% received_date.replace(':\d\d$', '') | html %]
[%- IF l.key == 'spam' || l.key == 'ham' %] &middot; score <span>[% score | html %]</span>[% END %]</span></td>
<td class="action" width="140" align="right" style="background-color: [% row %]; padding: 11px 14px 11px 0">
[% IF released; button(act, 'Release', blue); ELSE; button(act, 'Report spam', red); END -%]
<div class="also" style="clear: both; padding-top: 5px; font-size: 13px; line-height: 18px"><a href="[% act %]&amp;wblist=true"
style="color: #0B5A8F; white-space: nowrap">[% released ? 'and allow sender' : 'and block sender' %]</a></div></td>
</tr>
</table></td></tr>
[% END -%]
</table>
[% END -%]
[% IF loop.last -%]
<table role="presentation" class="rest" width="100%" cellpadding="0" cellspacing="0" border="0">
<tr bgcolor="#E3F5FC">
<td class="message" style="background-color: #E3F5FC; padding: 16px 20px"><b>Is everything else right?</b><br>
<span style="font-size: 14px; line-height: 20px; color: #33434F">This confirms all remaining messages, and clears them from your quarantine and your list of delivered mail.</span></td>
<td class="action" width="170" align="right" style="background-color: #E3F5FC; padding: 16px 20px 16px 0">
[% button(the_rest, 'Confirm the rest', blue) -%]
</td>
</tr>
</table>
[% END -%]
[% END -%]
</td></tr>
<tr><td class="inside" colspan="2" style="padding: 16px 24px; font-size: 13px; line-height: 20px; color: #45596A">
[%- IF expiry_period %]Held messages are deleted after [% expiry_period | html %] days. [% END -%]
Questions? Write to <a href="mailto:[% admin_email | html %]" style="color: #0B5A8F">[% admin_email | html %]</a>.</td></tr>
</table>
</td></tr>
</table>
</body>
</html>
