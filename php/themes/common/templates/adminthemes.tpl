{* Themes: those installed, to uninstall (the default theme stays), and the
   theme folders not installed, to install. *}
{include file="admin_head.tpl"}
<section class="card set-card">
<h2>{$lang.header_themes_menu} <a class="set-help" href="adminhelp.php{$sid}#themes">[?]</a></h2>
{if $rowcount}
{form action="xadminthemes.php$sid" name="adminthemes"}
<table class="wb-table adm-table">
<thead><tr><th scope="col">{$lang.header_uninstall}</th><th scope="col">{$lang.header_name}</th><th scope="col">{$lang.header_path}</th></tr></thead>
<tbody>
{foreach from=$themes_installed item=row}
<tr>
<td class="adm-tick-cell">{if $default_theme != $row.id}<input type="checkbox" name="themes[]" value="{$row.id}" aria-label="{$lang.header_uninstall|escape:'html':'UTF-8'}: {$row.name|escape:'html':'UTF-8'}">{else}<span class="muted">({$lang.text_required})</span>{/if}</td>
<td class="wb-addr">{$row.name|escape:'html':'UTF-8'}</td>
<td>{$row.path|escape:'html':'UTF-8'}</td>
</tr>
{/foreach}
</tbody>
</table>
<p class="muted set-hint">{$lang.text_modification_warning}</p>
<div class="set-buttons"><button type="submit" class="btn btn-spam" name="uninstall" value="1">{$lang.button_uninstall}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_themes}</p>
{/if}
</section>
<section class="card set-card">
<h2>{$lang.header_install_theme} <a class="set-help" href="adminhelp.php{$sid}#install_themes">[?]</a></h2>
{if $atleastone && $themes_available}
{form action="xadminthemes.php$sid" name="adminthemes_install"}
<div class="set-row">
<label class="set-label" for="theme">{$lang.header_name}</label>
<select id="theme" name="theme">
{foreach from=$themes_available item=row}
<option value="{$row.theme_path|escape:'html':'UTF-8'}">{$row.theme_name|escape:'html':'UTF-8'} ({$row.theme_path|escape:'html':'UTF-8'})</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="install" value="1">{$lang.button_install}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_uninstalled_themes}</p>
{/if}
</section>
{include file="admin_foot.tpl"}
