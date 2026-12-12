{* The administration pages, each with a line on what it is for. *}
{include file="admin_head.tpl"}
<ul class="adm-cards">
{foreach from=$admin_tabs item=t}
{if $t.name != 'index'}
<li class="card adm-card">
<a href="{$t.href}">{$t.label}</a>
<p class="muted">{if $t.name == 'users'}{$lang.text_hint_users}{elseif $t.name == 'domains'}{$lang.text_hint_domains}{elseif $t.name == 'viruses'}{$lang.text_hint_viruses}{elseif $t.name == 'languages'}{$lang.text_hint_languages}{elseif $t.name == 'themes'}{$lang.text_hint_themes}{elseif $t.name == 'system'}{$lang.text_hint_system}{elseif $t.name == 'statistics'}{$lang.text_hint_statistics}{else}{$lang.text_hint_help}{/if}</p>
</li>
{/if}
{/foreach}
</ul>
{include file="admin_foot.tpl"}
