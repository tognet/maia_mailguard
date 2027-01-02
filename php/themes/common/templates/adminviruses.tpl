{* Virus aliases: the names counted as another virus, to delete, and the
   form that makes one virus a name of another. *}
{include file="admin_head.tpl"}
<section class="card set-card">
<h2>{$lang.header_virus_menu} <a class="set-help" href="adminhelp.php{$sid}#virus_aliases">[?]</a></h2>
{if $numrows}
{form action="xadminviruses.php$sid" name="adminviruses"}
<table class="wb-table adm-table adm-stack">
<thead><tr><th scope="col">{$lang.header_delete}</th><th scope="col">{$lang.header_alias}</th><th scope="col">{$lang.header_virus}</th></tr></thead>
<tbody>
{foreach from=$viruses item=row}
<tr>
<td class="adm-tick-cell"><input type="checkbox" name="aliases[]" value="{$row.virus_id}:{$row.virus_alias|escape:'html':'UTF-8'}" aria-label="{$lang.header_delete|escape:'html':'UTF-8'}: {$row.virus_alias|escape:'html':'UTF-8'}"></td>
<td class="wb-addr">{$row.virus_alias|escape:'html':'UTF-8'}</td>
<td data-label="{$lang.header_virus|escape:'html':'UTF-8'}">{$row.virus_name|escape:'html':'UTF-8'}</td>
</tr>
{/foreach}
</tbody>
</table>
<div class="set-buttons"><button type="submit" class="btn btn-spam" name="delete" value="1">{$lang.button_delete}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_aliases}</p>
{/if}
</section>
<section class="card set-card">
<h2>{$lang.header_add_alias} <a class="set-help" href="adminhelp.php{$sid}#add_virus_alias">[?]</a></h2>
{if $rows}
{form action="xadminviruses.php$sid" name="adminviruses_add"}
<div class="adm-sentence">
{if $lang.text_make}<span>{$lang.text_make}</span>{/if}
<select id="alias" name="alias" aria-label="{$lang.header_alias|escape:'html':'UTF-8'}">
{foreach from=$rows item=row}
<option value="{$row.id}">{$row.virus_name|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
<span>{$lang.text_an_alias_for}</span>
<select id="virus" name="virus" aria-label="{$lang.header_virus|escape:'html':'UTF-8'}">
{foreach from=$rows item=row}
<option value="{$row.id}">{$row.virus_name|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="add" value="1">{$lang.button_add}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_viruses}</p>
{/if}
</section>
{include file="admin_foot.tpl"}
