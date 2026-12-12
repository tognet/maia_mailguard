{* The help text. Its paragraphs are this language's own (locale/.../help.php,
   filled in by help.php with the names the pages use); which of them are
   shown goes by what the site has switched on. The list of sections comes
   first and stays beside the text on a wide screen. *}
{include file="page_head.tpl" current="help"}
<main class="page help">
<h1>{$lang.heading_introduction}</h1>
<div class="help-layout">
<nav class="help-toc" aria-label="{$lang.menu_help|escape:'html':'UTF-8'}">
<ul>
<li><a href="#welcome">{$lang.heading_welcome}</a></li>
{if $enable_stats_tracking}<li><a href="#statistics">{$lang.heading_statistics}</a></li>{/if}
<li><a href="#settings">{$lang.heading_settings}</a></li>
<li><a href="#wblist">{$lang.heading_wblist}</a></li>
<li><a href="#quarantine">{$lang.heading_quarantine}</a></li>
{if $enable_false_negative_management}<li><a href="#report">{$lang.heading_report}</a></li>{/if}
<li><a href="#mail_viewer">{$lang.heading_mail_viewer}</a></li>
{if $is_an_administrator}<li><a href="#admin">{$lang.heading_admin}</a></li>{/if}
<li><a href="#assistance">{$lang.heading_for_further_assistance}</a></li>
<li><a href="#credits">{$lang.heading_credits}</a></li>
</ul>
</nav>
<article class="card help-text">
<p>{$lang.help_introduction_1}</p>

<p>{$lang.help_introduction_2}</p>

<h2 id="welcome">{$lang.heading_welcome}</h2>

<p>{$lang.help_welcome_1}</p>

{if $enable_stats_tracking}
<h2 id="statistics">{$lang.heading_statistics}</h2>

<p>{$lang.help_stats_1}</p>

{if $enable_false_negative_management}

<p>{$lang.help_stats_2}</p>

{/if}

<p>{$lang.help_stats_3}</p>

{if $enable_spam_filtering}

<p>{$lang.help_stats_4}</p>

<p>{$lang.help_stats_5}</p>

<p>{$lang.help_stats_6}</p>

{/if}

{if $enable_false_negative_management}

<p>{$lang.help_stats_7}</p>

{/if}

<p>{$lang.help_stats_8}</p>

<p>{$lang.help_stats_9}</p>

{if $enable_virus_scanning}

<p>{$lang.help_stats_10}</p>

{/if}

{if $enable_banned_files_checking}

<p>{$lang.help_stats_11}</p>

{/if}

{if $enable_bad_header_checking}
<p>{$lang.help_stats_12}</p>
{/if}
<p>{$lang.help_stats_13}</p>
{/if}

<h2 id="settings">{$lang.heading_settings}</h2>

<p>{$lang.help_settings_1}</p>

<h3>{$lang.header_addresses}</h3>

<p>{$lang.help_settings_2}</p>

<p>{$lang.help_settings_3}</p>

{if $auth_method == "internal"}
<h3>{$lang.header_login_info}</h3>

<p>{$lang.help_settings_21}</p>

{/if}

<h3>{$lang.header_miscellaneous}</h3>

<p>{$lang.help_settings_4}</p>

<p>{$lang.help_settings_5}</p>

<p>{$lang.help_settings_6}</p>

<p>{$lang.help_settings_22}</p>

<p>{$lang.help_settings_23}</p>

<p>{$lang.help_settings_7}</p>

<h3>{$lang.heading_per_address_settings}</h3>

{if $enable_virus_scanning}

<p>{$lang.help_settings_9}</p>

<p>{$lang.help_settings_10}</p>

{/if}

{if $enable_spam_filtering}

<p>{$lang.help_settings_11}</p>

<p>{$lang.help_settings_12}</p>

<p>{$lang.help_settings_13}</p>

<p>{$lang.help_settings_14}</p>

<p>{$lang.help_settings_15}</p>

<p>{$lang.help_settings_16}</p>

{/if}

{if $enable_banned_files_checking}

<p>{$lang.help_settings_17}</p>

<p>{$lang.help_settings_18}</p>

{/if}

{if $enable_bad_header_checking}

<p>{$lang.help_settings_19}</p>

<p>{$lang.help_settings_20}</p>

{/if}

<h2 id="wblist">{$lang.heading_wblist}</h2>

<p>{$lang.help_wblist_1}</p>

<p>{$lang.help_wblist_2}</p>

<p>{$lang.help_wblist_3}</p>

<p>{$lang.help_wblist_4}</p>

<p>{$lang.help_wblist_5}</p>

<p>{$lang.help_wblist_6}</p>

<h2 id="quarantine">{$lang.heading_quarantine}</h2>

<p>{$lang.help_quarantine_1}</p>

{if $enable_spam_filtering}

<p>{$lang.help_quarantine_2}</p>

<p>{$lang.help_quarantine_9}
</p>

{/if}
{if $enable_virus_scanning}

<p>{$lang.help_quarantine_3}
</p>

{/if}
{if $enable_banned_files_checking}
<p>{$lang.help_quarantine_4}
</p>

{/if}

{if $enable_bad_header_checking}

<p>{$lang.help_quarantine_5}
</p>

{/if}
{if $enable_spam_filtering}

<p>{$lang.help_quarantine_6}</p>

{/if}

<p>{$lang.help_quarantine_7}</p>

<p>{$lang.help_quarantine_8}</p>

{if $enable_false_negative_management}
<h2 id="report">{$lang.heading_report}</h2>

<p>{$lang.help_fn_1}</p>

<p>{$lang.help_fn_2}</p>

<p>{$lang.help_fn_3}</p>

<p>{$lang.help_fn_6}</p>

<p>{$lang.help_fn_4}</p>

<p>{$lang.help_fn_5}</p>

{/if}
<h2 id="mail_viewer">{$lang.heading_mail_viewer}</h2>

<p>{$lang.help_mail_viewer_1}</p>

<p>{$lang.help_mail_viewer_2}</p>

<p>{$lang.help_mail_viewer_3}</p>

<p>{$lang.help_mail_viewer_4}</p>

{if $is_an_administrator}
<h2 id="admin">{$lang.heading_admin}</h2>
<p>{$lang.help_admin_1}</p>

{/if}
<h2 id="assistance">{$lang.heading_for_further_assistance}</h2>

<p>{$lang.help_assistance_1}</p>

<h2 id="credits">{$lang.heading_credits}</h2>

<p>{$lang.help_credits_1}</p>
</article>
</div>
</main>
{include file="page_foot.tpl"}
