{* Languages: those installed, to uninstall (English stays), and the
   language folders not installed, to install. *}
{include file="admin_head.tpl"}
<section class="card set-card">
<h2>{$lang.header_languages_menu} <a class="set-help" href="adminhelp.php{$sid}#languages">[?]</a></h2>
{if $rowcount}
{form action="xadminlanguages.php$sid" name="adminlanguages"}
<table class="wb-table adm-table">
<thead><tr><th scope="col">{$lang.header_uninstall}</th><th scope="col">{$lang.header_language}</th><th scope="col">{$lang.header_abbrev}</th></tr></thead>
<tbody>
{foreach from=$languages item=row}
<tr>
<td class="adm-tick-cell">{if $row.language_abbrev != "en"}<input type="checkbox" name="languages[]" value="{$row.language_id}" aria-label="{$lang.header_uninstall|escape:'html':'UTF-8'}: {$row.language_label|escape:'html':'UTF-8'}">{else}<span class="muted">({$lang.text_required})</span>{/if}</td>
<td class="wb-addr">{$row.language_label|escape:'html':'UTF-8'}</td>
<td>{$row.language_abbrev|escape:'html':'UTF-8'}</td>
</tr>
{/foreach}
</tbody>
</table>
<div class="set-buttons"><button type="submit" class="btn btn-spam" name="uninstall" value="1">{$lang.button_uninstall}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_languages}</p>
{/if}
</section>
<section class="card set-card">
<h2>{$lang.header_install_language} <a class="set-help" href="adminhelp.php{$sid}#install_languages">[?]</a></h2>
{if $atleastone && $dirlist}
{form action="xadminlanguages.php$sid" name="adminlanguages_install"}
<div class="set-row">
<label class="set-label" for="language">{$lang.header_language}</label>
<select id="language" name="language">
{foreach from=$dirlist item=row}
<option value="{$row.language_abbrev|escape:'html':'UTF-8'}">{$row.language_label|escape:'html':'UTF-8'} ({$row.language_abbrev|escape:'html':'UTF-8'})</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="install" value="1">{$lang.button_install}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_uninstalled_languages}</p>
{/if}
</section>
{include file="admin_foot.tpl"}
