{* Statistics of one account, or of all of them: the mail of each type
   with its counts, scores, sizes and bandwidth, and how well the spam
   filter is doing. The share of each type is drawn as a bar beside its
   percentage. *}
{include file="page_head.tpl" current="stats"}
<main class="page stats">
<div class="stats-head">
<h1>{$header|escape:'html':'UTF-8'}</h1>
<p class="muted">{$lang.text_as_of} {$smarty.now|date_format:"%Y-%m-%d %H:%M:%S %Z"}</p>
</div>
{* (public.php shows this page to visitors: no tabs, chart or links then) *}
{if !$is_a_visitor}{include file="stats_tabs.tpl"}{/if}
{if !$is_a_visitor && $enable_charts}
<div class="card stats-chart"><img src="chart_stats.php{$msid}id={$user_id}" alt=""></div>
{/if}
<section class="card stats-card">
<div class="stats-scroll">
<table class="wb-table stats-table">
<thead>
<tr>
<th scope="colgroup" colspan="4">{$lang.header_items}</th>
<th scope="colgroup" colspan="3" class="stats-group">{$lang.header_score}</th>
<th scope="colgroup" colspan="3" class="stats-group">{$lang.header_size} (kB)</th>
<th scope="colgroup" colspan="2" class="stats-group">{$lang.header_bandwidth}/{$lang.text_day}</th>
</tr>
<tr>
<th scope="col">{$lang.header_type}</th>
<th scope="col" class="num">{$lang.header_count}</th>
<th scope="col" class="num">{$lang.header_items}/{$lang.text_day}</th>
<th scope="col">{$lang.header_percent}</th>
<th scope="col" class="num stats-group">{$lang.header_min}</th>
<th scope="col" class="num">{$lang.header_max}</th>
<th scope="col" class="num">{$lang.header_average}</th>
<th scope="col" class="num stats-group">{$lang.header_min}</th>
<th scope="col" class="num">{$lang.header_max}</th>
<th scope="col" class="num">{$lang.header_average}</th>
<th scope="col" class="num stats-group">MB</th>
<th scope="col" class="num">{$lang.header_cost} ({$currency_label|escape:'html':'UTF-8'})</th>
</tr>
</thead>
<tbody>
{foreach from=$data key=type item=row}
{* the colours of the mail list the type belongs with *}
{if $type == 'suspected_ham' || $type == 'ham' || $type == 'fp' || $type == 'wl'}{assign var="list" value="ham"}{elseif $type == 'suspected_spam' || $type == 'spam' || $type == 'fn' || $type == 'bl'}{assign var="list" value="spam"}{elseif $type == 'virus'}{assign var="list" value="virus"}{elseif $type == 'banned_file'}{assign var="list" value="attachment"}{elseif $type == 'bad_header'}{assign var="list" value="header"}{else}{assign var="list" value=""}{/if}
<tr{if $list} data-list="{$list}"{/if}>
<th scope="row">{if !$is_a_visitor && $links.$type}<a href="list-cache.php{$msid}cache_type={$links.$type}">{/if}{$lang.array_header[$type]}{if !$is_a_visitor && $links.$type}</a>{/if}</th>
<td class="num">{$row.items}</td>
<td class="num">{$row.rate}</td>
<td class="stats-share">{if $row.pct != '-'}<span class="stats-bar" aria-hidden="true"><span style="width: {$row.pct|replace:'%':''|string_format:'%.1f'}%"></span></span>{/if}<span class="num">{$row.pct}</span></td>
<td class="num stats-group">{$row.minscore}</td>
<td class="num">{$row.maxscore}</td>
<td class="num">{$row.avgscore}</td>
<td class="num stats-group">{$row.minsize}</td>
<td class="num">{$row.maxsize}</td>
<td class="num">{$row.avgsize}</td>
<td class="num stats-group">{$row.bandwidth}</td>
<td class="num">{$row.cost}</td>
</tr>
{/foreach}
</tbody>
</table>
</div>
</section>
{if $enable_spam_filtering}
<section class="card stats-card">
<h2>{$lang.header_filter_accuracy}</h2>
<dl class="stats-figures">
<div><dt>{$lang.text_efficiency}</dt><dd>{round($eff_pct*10000)/100}%</dd></div>
<div><dt>{$lang.text_false_positive}</dt><dd>{round($fp_pct*10000)/100}%</dd></div>
{if $enable_false_negative_management}<div><dt>{$lang.text_false_negative}</dt><dd>{round($fn_pct*10000)/100}%</dd></div>{/if}
<div><dt>{$lang.text_sensitivity}</dt><dd>{round($sensitivity_pct*10000)/100}%</dd></div>
<div><dt>{$lang.text_ppv}</dt><dd>{round($ppv_pct*10000)/100}%</dd></div>
{if $enable_false_negative_management}
<div><dt>{$lang.text_specificity}</dt><dd>{round($specificity_pct*10000)/100}%</dd></div>
<div><dt>{$lang.text_npv}</dt><dd>{round($npv_pct*10000)/100}%</dd></div>
{/if}
</dl>
{if !$is_a_visitor && $bayes_own_text}<p class="muted stats-note">{$bayes_own_text}</p>{/if}
</section>
{elseif !$is_a_visitor && $bayes_own_text}
<p class="card muted">{$bayes_own_text}</p>
{/if}
</main>
{include file="page_foot.tpl"}
