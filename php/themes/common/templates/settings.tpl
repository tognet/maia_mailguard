{* The Settings page. One address's filter settings when an address was
   picked (and the account is not a domain's); otherwise the parts of the
   page as tabs, which are links: settings.php shows the part asked for.
   $tabs holds the parts this account has, $tab_name the one shown. *}
{include file="page_head.tpl" current="settings"}
<main class="page set">
{if $message}<div class="notice" role="status">{$message}</div>{/if}
{if !$domain_user && $address_id !== 0}
<a class="set-back" href="settings.php{$sid}">&larr; {$lang.link_settings}</a>
<h1>{$address|escape:'html':'UTF-8'}</h1>
{include file="settings_filter.tpl"}
{else}
<h1>{if $domain_user}{$lang.header_domain}: {$domain_name|escape:'html':'UTF-8'}{else}{$lang.menu_settings}{/if}</h1>
<nav class="tabs" aria-label="{$lang.menu_settings|escape:'html':'UTF-8'}">
{foreach from=$tabs item=name}
<a class="tab" href="settings.php{$msid}tab={$name}"{if $name == $tab_name} aria-current="page"{/if}>{if $name == 'addresses'}{$lang.tab_addresses}{elseif $name == 'thresholds'}{$lang.tab_domain_settings}{elseif $name == 'misc'}{$lang.tab_misc_settings}{elseif $name == 'login'}{$lang.tab_change_login}{elseif $name == 'admins'}{$lang.header_admins}{else}{$lang.tab_transport}{/if}</a>
{/foreach}
</nav>
{if $tab_name == 'addresses'}{include file="settings_addresses.tpl"}
{elseif $tab_name == 'thresholds'}{include file="settings_filter.tpl"}
{elseif $tab_name == 'misc'}{include file="settings_misc.tpl"}
{elseif $tab_name == 'login'}{include file="settings_login.tpl"}
{elseif $tab_name == 'admins'}{include file="settings_admins.tpl"}
{elseif $tab_name == 'transport'}{include file="settings_transport.tpl"}
{/if}
{/if}
</main>
{include file="page_foot.tpl"}
