{* Domains: the domains, each a link to its settings, with the number of
   items in its mail lists; a superadministrator can delete them (and the
   addresses in them) and add new ones. *}
{include file="admin_head.tpl"}
<section class="adm-list">
<h2>{$lang.header_domains_menu} <a class="set-help" href="adminhelp.php{$sid}#domain_administration">[?]</a></h2>
{if $domains}
{if $super}
{form action="xadmindomains.php$sid" name="admindomains"}
{include file="admin_accounts.tpl" accounts=$domains name_header=$lang.header_domain delete=true}
<div class="adm-actions">
<label class="adm-check"><input type="checkbox" name="deleteaddresses" value="1"> {$lang.text_delete_all_addresses}</label>
<button type="submit" class="btn btn-spam" name="delete" value="1">{$lang.button_delete}</button>
</div>
</form>
{else}
{include file="admin_accounts.tpl" accounts=$domains name_header=$lang.header_domain delete=false}
{/if}
{else}
<p class="card muted">{if $super}{$lang.text_no_domains_registered}{else}{$lang.text_no_domains}{/if}</p>
{/if}
</section>
{if $super}
<section class="card set-card">
<h2>{$lang.header_add_domain} <a class="set-help" href="adminhelp.php{$sid}#add_domain">[?]</a></h2>
{form action="xadmindomains.php$sid" name="admindomains_add"}
<div class="set-row">
<label class="set-label" for="newdomain">{$lang.text_new_domain_name}</label>
<input type="text" id="newdomain" name="newdomain" value="@" required autocomplete="off" autocapitalize="none" spellcheck="false">
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="adddomain" value="1">{$lang.button_add_domain}</button></div>
</form>
</section>
{/if}
{include file="admin_foot.tpl"}
