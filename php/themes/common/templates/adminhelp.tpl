{* Admin Help. Its paragraphs are this language's own (locale/.../adminhelp.php,
   filled in by adminhelp.php with the names the pages use). Each keeps the
   anchor the pages' [?] links use. The System Configuration paragraphs
   follow that page's groups; the statistics reporting settings and the chart
   refresh interval, which the page does not show, are left out. A domain
   administrator sees Users and Domains only. *}
{include file="admin_head.tpl"}
<div class="help-layout">
<nav class="help-toc" aria-label="{$admin_title|escape:'html':'UTF-8'}">
<ul>
<li><a href="#sec-users">{$lang.menu_users}</a></li>
<li><a href="#sec-domains">{$lang.menu_domains}</a></li>
{if $super}
<li><a href="#sec-viruses">{$lang.menu_viruses}</a></li>
<li><a href="#sec-languages">{$lang.menu_languages}</a></li>
<li><a href="#sec-themes">{$lang.menu_themes}</a></li>
<li><a href="#sec-system">{$lang.menu_system}</a>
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
</li>
<li><a href="#sec-statistics">{$lang.menu_statistics}</a></li>
{/if}
</ul>
</nav>
<article class="card help-text adm-help">
<h2 id="sec-users">{$lang.menu_users}</h2>
<p id="find_users">{$lang.adminhelp_find_users}</p>
<p id="add_email_address">{$lang.adminhelp_add_email_address}</p>
<p id="link_email_address">{$lang.adminhelp_link_email_address}</p>
<p id="delete_email_address">{$lang.adminhelp_delete_email_address}</p>
<p id="delete_user">{$lang.adminhelp_delete_user}</p>
<p id="impersonate">{$lang.adminhelp_impersonate}</p>

<h2 id="sec-domains">{$lang.menu_domains}</h2>
<p id="domain_administration">{$lang.adminhelp_domain_administration}</p>
<p id="add_domain">{$lang.adminhelp_add_domain}</p>
<p id="domain_settings">{$lang.adminhelp_domain_settings}</p>
{if $super}
<p id="administrators">{$lang.adminhelp_administrators}</p>
<p id="add_administrator">{$lang.adminhelp_add_administrator}</p>
<p id="domain_transport">{$lang.adminhelp_domain_transport}</p>

<h2 id="sec-viruses">{$lang.menu_viruses}</h2>
<p id="virus_aliases">{$lang.adminhelp_virus_aliases}</p>
<p id="add_virus_alias">{$lang.adminhelp_add_virus_alias}</p>

<h2 id="sec-languages">{$lang.menu_languages}</h2>
<p id="languages">{$lang.adminhelp_languages}</p>
<p id="install_languages">{$lang.adminhelp_install_languages}</p>

<h2 id="sec-themes">{$lang.menu_themes}</h2>
<p id="themes">{$lang.adminhelp_themes}</p>
<p id="install_themes">{$lang.adminhelp_install_themes}</p>

<h2 id="sec-system">{$lang.menu_system}</h2>
<h3 id="sys-accounts">{$lang.header_accounts_login}</h3>
<p id="enable_user_autocreation">{$lang.adminhelp_enable_user_autocreation}</p>
<p id="internal_auth">{$lang.adminhelp_internal_auth}</p>
<p id="enable_address_linking">{$lang.adminhelp_enable_address_linking}</p>
<p id="enable_username_changes">{$lang.adminhelp_enable_username_changes}</p>
<p id="enable_privacy_invasion">{$lang.adminhelp_enable_privacy_invasion}</p>

<h3 id="sys-checks">{$lang.header_mail_checks}</h3>
<p id="enable_virus_scanning">{$lang.adminhelp_enable_virus_scanning}</p>
<p id="user_virus_scanning">{$lang.adminhelp_user_virus_scanning}</p>
<p id="enable_spam_filtering">{$lang.adminhelp_enable_spam_filtering}</p>
<p id="user_spam_filtering">{$lang.adminhelp_user_spam_filtering}</p>
<p id="enable_banned_files_checking">{$lang.adminhelp_enable_banned_files_checking}</p>
<p id="user_banned_files_checking">{$lang.adminhelp_user_banned_files_checking}</p>
<p id="enable_bad_header_checking">{$lang.adminhelp_enable_bad_header_checking}</p>
<p id="user_bad_header_checking">{$lang.adminhelp_user_bad_header_checking}</p>
<p id="enable_spamtraps">{$lang.adminhelp_enable_spamtraps}</p>
<p id="enable_false_negative_management">{$lang.adminhelp_enable_false_negative_management}</p>
<p id="system_default_user_is_local">{$lang.adminhelp_system_default_user_is_local}</p>
<p id="size_limit">{$lang.adminhelp_size_limit}</p>
<p id="oversize_policy">{$lang.adminhelp_oversize_policy}</p>

<h3 id="sys-reminders">{$lang.header_reminders}</h3>
<p id="expiry_period">{$lang.adminhelp_expiry_period}</p>
<p id="ham_cache_expiry_period">{$lang.adminhelp_ham_cache_expiry_period}</p>
<p id="reminder_threshold_count">{$lang.adminhelp_reminder_threshold_count}</p>
<p id="reminder_threshold_size">{$lang.adminhelp_reminder_threshold_size}</p>
<p id="reminder_template_file">{$lang.adminhelp_reminder_template_file}</p>
<p id="reminder_login_url">{$lang.adminhelp_reminder_login_url}</p>

<h3 id="sys-paths">{$lang.header_paths}</h3>
<p id="admin_email">{$lang.adminhelp_admin_email}</p>
<p id="smtp_server">{$lang.adminhelp_smtp_server}</p>
<p id="smtp_port">{$lang.adminhelp_smtp_port}</p>
<p id="key_file">{$lang.adminhelp_key_file}</p>
<p id="newuser_template_file">{$lang.adminhelp_newuser_template_file}</p>

<h3 id="sys-display">{$lang.header_display}</h3>
<p id="banner_title">{$lang.adminhelp_banner_title}</p>
<p id="use_icons">{$lang.adminhelp_use_icons}</p>
<p id="use_logo">{$lang.adminhelp_use_logo}</p>
<p id="logo_file">{$lang.adminhelp_logo_file}</p>
<p id="logo_alt_text">{$lang.adminhelp_logo_alt_text}</p>
<p id="logo_url">{$lang.adminhelp_logo_url}</p>

<h3 id="sys-virus">{$lang.header_virus_info}</h3>
<p id="virus_info_url">{$lang.adminhelp_virus_info_url}</p>
<p id="virus_lookup">{$lang.adminhelp_virus_lookup}</p>

<h3 id="sys-bandwidth">{$lang.header_bandwidth}</h3>
<p id="currency_label">{$lang.adminhelp_currency_label}</p>
<p id="bandwidth_cost">{$lang.adminhelp_bandwidth_cost}</p>

<h3 id="sys-charts">{$lang.header_charts}</h3>
<p id="enable_stats_tracking">{$lang.adminhelp_enable_stats_tracking}</p>
<p id="enable_charts">{$lang.adminhelp_enable_charts}</p>
<p id="chart_ham_colour">{$lang.adminhelp_chart_ham_colour}</p>
<p id="chart_suspected_ham_colour">{$lang.adminhelp_chart_suspected_ham_colour}</p>
<p id="chart_spam_colour">{$lang.adminhelp_chart_spam_colour}</p>
<p id="chart_suspected_spam_colour">{$lang.adminhelp_chart_suspected_spam_colour}</p>
<p id="chart_virus_colour">{$lang.adminhelp_chart_virus_colour}</p>
<p id="chart_fp_colour">{$lang.adminhelp_chart_fp_colour}</p>
<p id="chart_fn_colour">{$lang.adminhelp_chart_fn_colour}</p>
<p id="chart_wl_colour">{$lang.adminhelp_chart_wl_colour}</p>
<p id="chart_bl_colour">{$lang.adminhelp_chart_bl_colour}</p>
<p id="chart_background_colour">{$lang.adminhelp_chart_background_colour}</p>
<p id="chart_font_colour">{$lang.adminhelp_chart_font_colour}</p>

<h2 id="sec-statistics">{$lang.menu_statistics}</h2>
<p id="reset_statistics">{$lang.adminhelp_reset_stats}</p>
{/if}
</article>
</div>
{include file="admin_foot.tpl"}
