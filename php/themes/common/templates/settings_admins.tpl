{* A domain's administrators, for a superadministrator: those it has, to
   revoke, and the accounts that could be given the role. *}
<section class="card set-card">
<h2>{$lang.header_admins} <a class="set-help" href="adminhelp.php{$sid}#administrators" target="_blank" rel="noopener">[?]</a></h2>
{if $admins}
{form action="xsettings.php$sid" name="del_domainadmin"}
<input type="hidden" name="domain_id" value="{$domain_id}">
<ul class="set-checks">
{foreach from=$admins item=admin}
<li><label><input type="checkbox" name="revoke_id[]" value="{$admin.id}"> {$admin.name|escape:'html':'UTF-8'}</label></li>
{/foreach}
</ul>
<div class="set-buttons">
<button type="submit" class="btn" name="revoke" value="1">{$lang.button_revoke}</button>
</div>
</form>
{else}
<p class="muted">{$lang.text_no_admins}</p>
{/if}
</section>
<section class="card set-card">
<h2>{$lang.header_add_administrator} <a class="set-help" href="adminhelp.php{$sid}#add_administrator" target="_blank" rel="noopener">[?]</a></h2>
{if isset($add_admins) && $add_admins}
{form action="xsettings.php$sid" name="add_domainadmin"}
<input type="hidden" name="domain_id" value="{$domain_id}">
<select multiple name="administrators[]" size="6" class="set-multi" aria-label="{$lang.header_add_administrator|escape:'html':'UTF-8'}">
{foreach from=$add_admins item=admin}
<option value="{$admin.id}">{$admin.name|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="grant" value="1">{$lang.button_grant}</button>
</div>
</form>
{else}
<p class="muted">{$lang.text_no_available_admins}</p>
{/if}
</section>
