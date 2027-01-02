{* The SpamAssassin rules that have fired, for all accounts, most frequent
   first, each with its explanation, score and share. With the script the
   table can be searched (names and explanations) and opens 100 rows at a
   time. $row.rule_description is HTML made by rulestats.php. *}
{include file="page_head.tpl" current="stats"}
<main class="page stats">
<div class="stats-head">
<h1>{$lang.header_rules1}: {$lang.header_rules2}</h1>
<p class="muted">{$lang.text_as_of} {$smarty.now|date_format:"%Y-%m-%d %H:%M:%S %Z"}</p>
</div>
{include file="stats_tabs.tpl"}
{if $enable_charts}
<div class="card stats-chart"><a href="chart_rules.php{$sid}" target="_blank" rel="noopener" title="{$lang.text_chart_larger|escape:'html':'UTF-8'}"><img src="chart_rules.php{$msid}thumb=1" alt=""></a></div>
{/if}
{if $data}
<section class="stats-list" data-wb-list data-wb-whole data-wb-step="100" data-wb-showing="{$lang.text_showing|escape:'html':'UTF-8'}">
<div class="wb-head">
<h2>{$rcount} {$lang.text_rules} &middot; {$total}</h2>
<div class="wb-tools" data-needs-js>
<label for="statsfind">{$lang.text_find}</label>
<input type="search" id="statsfind" data-wb-find placeholder="{$lang.text_find|escape:'html':'UTF-8'}" autocomplete="off" autocapitalize="none" spellcheck="false">
</div>
</div>
<div class="card wb-card">
<div class="stats-scroll">
<table class="wb-table stats-table">
<thead>
<tr>
<th scope="col">{$lang.header_rule_name}</th>
<th scope="col">{$lang.header_rule_description}</th>
<th scope="col" class="num">{$lang.header_rule_score}</th>
<th scope="col" class="num">{$lang.header_rule_count}</th>
<th scope="col">{$lang.header_percent}</th>
</tr>
</thead>
<tbody>
{foreach from=$data item=row}
{assign var="share" value=$row.rule_count*100/$total}
<tr data-list="spam">
<td class="rule-name">{$row.rule_name|escape:'html':'UTF-8'}</td>
<td>{if $row.rule_description|strlen > 0}{$row.rule_description}{else}{$lang.text_no_description}{/if}</td>
<td class="num">{$row.rule_score|string_format:"%.3f"}</td>
<td class="num">{$row.rule_count}</td>
<td class="stats-share"><span class="stats-bar" aria-hidden="true"><span style="width: {$share|string_format:'%.1f'}%"></span></span><span class="num">{$share|string_format:'%.1f'}%</span></td>
</tr>
{/foreach}
</tbody>
</table>
</div>
<p class="wb-note muted" data-wb-nomatch hidden>{$lang.text_no_match}</p>
<div class="wb-more" data-wb-more hidden>
<span class="muted" data-wb-count></span>
<button type="button" class="link-button">{$lang.link_show_more}</button>
</div>
</div>
</section>
{else}
<p class="card muted">{$lang.message_no_rules}</p>
{/if}
</main>
{include file="page_foot.tpl"}
