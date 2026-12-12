{* The statistics pages as tabs. $stats_tabs comes from stats_tabs();
   $stats_tab names the one being looked at. *}
<nav class="tabs" aria-label="{$lang.menu_stats|escape:'html':'UTF-8'}">
{foreach from=$stats_tabs item=t}
<a class="tab" href="{$t.href}"{if $t.name == $stats_tab} aria-current="page"{/if}>{$t.label}</a>
{/foreach}
</nav>
