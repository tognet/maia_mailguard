{* A table of accounts (or of domains' default accounts), each a link that
   opens its settings as that account, with the number of items in each of
   its mail lists. $accounts is keyed by name; each row has maia_user_id,
   ham, spam, virus, file and header, and domain_id for a domain. With
   $delete (Domains, for a superadministrator) each row but the system
   default has a box to tick. With the script the table can be searched and
   opens 50 rows at a time. *}
<div data-wb-list data-wb-step="50" data-wb-showing="{$lang.text_showing|escape:'html':'UTF-8'}">
<div class="wb-tools adm-find" data-needs-js>
<label for="admfind">{$lang.text_find}</label>
<input type="search" id="admfind" data-wb-find placeholder="{$lang.text_find|escape:'html':'UTF-8'}" autocomplete="off" autocapitalize="none" spellcheck="false">
</div>
<div class="card wb-card">
<div class="stats-scroll">
<table class="wb-table adm-table">
<thead>
<tr>
<th scope="col">{$name_header}</th>
<th scope="col" class="num">{$lang.ham_header}</th>
<th scope="col" class="num">{$lang.spam_header}</th>
<th scope="col" class="num">{$lang.virus_header}</th>
<th scope="col" class="num">{$lang.banned_header}</th>
<th scope="col" class="num">{$lang.badheader_header}</th>
</tr>
</thead>
<tbody>
{foreach from=$accounts key=name item=row}
<tr>
<td class="wb-addr">{if $delete}{if $name == "@."}<span class="adm-tick" title="{$lang.text_required|escape:'html':'UTF-8'}"></span>{else}<label class="adm-tick"><input type="checkbox" name="domains[]" value="{$row.domain_id}"><span class="visually-hidden">{$lang.header_delete}: {$name|escape:'html':'UTF-8'}</span></label>{/if}{/if}<a href="ximpersonate.php{$msid}id={$row.maia_user_id}">{$name|escape:'html':'UTF-8'}</a>{if $name == "@." && isset($lang.text_default)} <span class="muted">({$lang.text_default})</span>{/if}</td>
<td class="num" data-label="{$lang.ham_header|escape:'html':'UTF-8'}">{$row.ham}</td>
<td class="num" data-label="{$lang.spam_header|escape:'html':'UTF-8'}">{$row.spam}</td>
<td class="num" data-label="{$lang.virus_header|escape:'html':'UTF-8'}">{$row.virus}</td>
<td class="num" data-label="{$lang.banned_header|escape:'html':'UTF-8'}">{$row.file}</td>
<td class="num" data-label="{$lang.badheader_header|escape:'html':'UTF-8'}">{$row.header}</td>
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
</div>
