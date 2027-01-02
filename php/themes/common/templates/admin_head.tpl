{* The top of every administration page: the page's head, its message, its
   title and the administration pages as tabs. $admin_tabs, $admin_tab and
   $admin_title come from assign_admin_tabs(). *}
{include file="page_head.tpl" current="admin"}
<main class="page adm">
{if $message}<div class="notice" role="status">{$message}</div>{/if}
<h1>{$admin_title}</h1>
<nav class="tabs" aria-label="{$lang.menu_admin|escape:'html':'UTF-8'}">
{foreach from=$admin_tabs item=t}
<a class="tab" href="{$t.href}"{if $t.name == $admin_tab} aria-current="page"{/if}>{$t.label}</a>
{/foreach}
</nav>
