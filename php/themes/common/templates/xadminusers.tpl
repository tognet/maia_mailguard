{* What came of a form on the Users page: a message, or for a lookup the
   accounts found. $button names the form. *}
{include file="admin_head.tpl"}
{if $button == "add"}
<div class="notice" role="status">{if $new_email && ($super || !$bad_domain) && !$bad_user && $succeeded}{$lang.text_address_added|escape:'html':'UTF-8'}{else}{$lang.text_address_not_added|escape:'html':'UTF-8'}{/if}</div>
{if $mail_failed}<div class="notice notice-error" role="alert">{$lang.text_newuser_mail_failed|escape:'html':'UTF-8'}</div>{/if}
{elseif $button == "delete_email"}
<div class="notice" role="status">{if $delete_email && !$delete_failed}{$lang.text_address_deleted}{else}{$lang.text_address_not_deleted}{/if}</div>
{elseif $button == "delete_user"}
<div class="notice" role="status">{if $del_user}{$lang.text_user_deleted}{else}{$lang.text_user_not_deleted}{/if}</div>
{elseif $button == "link"}
{if $email && $user}
{foreach from=$lang.text_address_linked_array item=text_address_linked}
<div class="notice" role="status">{$text_address_linked|escape:'html':'UTF-8'}</div>
{/foreach}
{else}
<div class="notice" role="status">{$lang.text_address_not_linked}</div>
{/if}
{elseif $button == "find"}
<section class="adm-list">
<h2>{$lang.text_search_results} <a class="set-help" href="adminhelp.php{$sid}#impersonate">[?]</a></h2>
{if $user}
{assign var="found" value=$user|@count}
<p class="muted">{$lang.text_user_found|sprintf:$found}</p>
{include file="admin_accounts.tpl" accounts=$user name_header=$lang.text_user delete=false}
{else}
<p class="card muted">{$lang.text_user_not_found}</p>
{/if}
</section>
{/if}
<p><a href="adminusers.php{$sid}">&larr; {$lang.link_users_menu}</a></p>
{include file="admin_foot.tpl"}
