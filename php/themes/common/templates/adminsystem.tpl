{* System Configuration: the site's settings, in groups, in one form with
   one Save button. The list of groups stays beside the form on a wide
   screen. Each setting is a row from adminsystem_row.tpl. *}
{include file="admin_head.tpl"}
<div class="sys-layout">
<nav class="help-toc sys-toc" aria-label="{$admin_title|escape:'html':'UTF-8'}">
<ul>
<li><a href="#sys-accounts">{$lang.header_accounts_login}</a></li>
<li><a href="#sys-checks">{$lang.header_mail_checks}</a></li>
<li><a href="#sys-reminders">{$lang.header_reminders}</a></li>
<li><a href="#sys-paths">{$lang.header_paths}</a></li>
<li><a href="#sys-display">{$lang.header_display}</a></li>
<li><a href="#sys-virus">{$lang.header_virus_info}</a></li>
<li><a href="#sys-bandwidth">{$lang.header_bandwidth}</a></li>
<li><a href="#sys-charts">{$lang.header_charts}</a></li>
</ul>
</nav>
{form action="xadminsystem.php$sid" name="adminsystem"}
<section class="card set-card sys-card" id="sys-accounts">
<h2>{$lang.header_accounts_login}</h2>
{include file="adminsystem_row.tpl" field="enable_user_autocreation" kind="yesno"}
{if $auth_method == "internal"}{include file="adminsystem_row.tpl" field="internal_auth" kind="yesno"}{/if}
{include file="adminsystem_row.tpl" field="enable_address_linking" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_username_changes" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_privacy_invasion" kind="yesno"}
</section>

<section class="card set-card sys-card" id="sys-checks">
<h2>{$lang.header_mail_checks}</h2>
{include file="adminsystem_row.tpl" field="enable_virus_scanning" kind="yesno"}
{include file="adminsystem_row.tpl" field="user_virus_scanning" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_spam_filtering" kind="yesno"}
{include file="adminsystem_row.tpl" field="user_spam_filtering" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_banned_files_checking" kind="yesno"}
{include file="adminsystem_row.tpl" field="user_banned_files_checking" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_bad_header_checking" kind="yesno"}
{include file="adminsystem_row.tpl" field="user_bad_header_checking" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_spamtraps" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_false_negative_management" kind="yesno"}
{include file="adminsystem_row.tpl" field="system_default_user_is_local" kind="yesno"}
{include file="adminsystem_row.tpl" field="size_limit" kind="number"}
{include file="adminsystem_row.tpl" field="oversize_policy" kind="accept"}
</section>

<section class="card set-card sys-card" id="sys-reminders">
<h2>{$lang.header_reminders}</h2>
{include file="adminsystem_row.tpl" field="expiry_period" kind="number"}
{include file="adminsystem_row.tpl" field="ham_cache_expiry_period" kind="number"}
{include file="adminsystem_row.tpl" field="reminder_threshold_count" kind="number"}
{include file="adminsystem_row.tpl" field="reminder_threshold_size" kind="number"}
{include file="adminsystem_row.tpl" field="reminder_template_file" kind="wide"}
{include file="adminsystem_row.tpl" field="reminder_login_url" kind="wide"}
</section>

<section class="card set-card sys-card" id="sys-paths">
<h2>{$lang.header_paths}</h2>
{include file="adminsystem_row.tpl" field="admin_email" kind="wide"}
{include file="adminsystem_row.tpl" field="smtp_server" kind="wide"}
{include file="adminsystem_row.tpl" field="smtp_port" kind="number" min=1 max=65535}
{include file="adminsystem_row.tpl" field="key_file" kind="wide"}
{if $auth_method == "internal"}{include file="adminsystem_row.tpl" field="newuser_template_file" kind="wide"}{/if}
</section>

<section class="card set-card sys-card" id="sys-display">
<h2>{$lang.header_display}</h2>
{include file="adminsystem_row.tpl" field="banner_title" kind="wide"}
{include file="adminsystem_row.tpl" field="use_icons" kind="yesno"}
{include file="adminsystem_row.tpl" field="use_logo" kind="yesno"}
{include file="adminsystem_row.tpl" field="logo_file" kind="wide"}
{include file="adminsystem_row.tpl" field="logo_alt_text" kind="wide"}
{include file="adminsystem_row.tpl" field="logo_url" kind="wide"}
</section>

<section class="card set-card sys-card" id="sys-virus">
<h2>{$lang.header_virus_info}</h2>
{include file="adminsystem_row.tpl" field="virus_info_url" kind="wide"}
{include file="adminsystem_row.tpl" field="virus_lookup" kind="lookup"}
</section>

<section class="card set-card sys-card" id="sys-bandwidth">
<h2>{$lang.header_bandwidth}</h2>
{include file="adminsystem_row.tpl" field="currency_label" kind="text"}
{include file="adminsystem_row.tpl" field="bandwidth_cost" kind="decimal"}
</section>

<section class="card set-card sys-card" id="sys-charts">
<h2>{$lang.header_charts}</h2>
{include file="adminsystem_row.tpl" field="enable_stats_tracking" kind="yesno"}
{include file="adminsystem_row.tpl" field="enable_charts" kind="yesno"}
{include file="adminsystem_row.tpl" field="chart_ham_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_suspected_ham_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_spam_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_suspected_spam_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_virus_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_fp_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_fn_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_wl_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_bl_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_background_colour" kind="colour"}
{include file="adminsystem_row.tpl" field="chart_font_colour" kind="colour"}
</section>

<div class="sys-save">
<button type="submit" class="btn btn-primary" name="submit" value="1">{$lang.button_submit}</button>
</div>
</form>
</div>
{include file="admin_foot.tpl"}
