{* Users: look up accounts, add an address (a new account), link addresses
   to an account, delete addresses, delete accounts. Each form goes to
   xadminusers.php, which shows what came of it. *}
{include file="admin_head.tpl"}
<div class="adm-grid">
<section class="card set-card">
<h2>{$lang.text_lookup_user} <a class="set-help" href="adminhelp.php{$sid}#find_users">[?]</a></h2>
{form action="xadminusers.php$sid" name="adminusers_find"}
<div class="set-row">
<label class="set-label" for="lookup">{$lang.text_lookup_user} (* = {$lang.text_wildcard})</label>
<input type="text" id="lookup" name="lookup" value="*" autocomplete="off" autocapitalize="none" spellcheck="false">
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="button_find" value="1">{$lang.button_lookup}</button></div>
</form>
</section>

<section class="card set-card">
<h2>{$lang.header_add_email} <a class="set-help" href="adminhelp.php{$sid}#add_email_address">[?]</a></h2>
{form action="xadminusers.php$sid" name="adminusers_add"}
<div class="set-row">
<label class="set-label" for="new_email">{$lang.text_new_email}</label>
<input type="text" id="new_email" name="new_email" value="" required autocomplete="off" autocapitalize="none" spellcheck="false">
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="button_add" value="1">{$lang.button_add_email}</button></div>
</form>
</section>

<section class="card set-card">
<h2>{$lang.header_link_email} <a class="set-help" href="adminhelp.php{$sid}#link_email_address">[?]</a></h2>
{if $addresses && $users}
{form action="xadminusers.php$sid" name="adminusers_link"}
<div class="set-row adm-pick">
<label class="set-label" for="link_email">{$lang.text_email}</label>
<select id="link_email" name="email[]" size="8" multiple required class="set-multi">
{foreach from=$address key=email item=id}
<option value="{$id}">{$email|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-row adm-pick">
<label class="set-label" for="link_user">{$lang.text_user}</label>
<select id="link_user" name="user" size="8" required class="set-multi">
{foreach from=$user key=name item=id}
<option value="{$id}">{$name|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-primary" name="button_link" value="1">{$lang.button_link_email}</button></div>
</form>
{elseif $addresses}
<p class="muted">{$lang.text_no_users}</p>
{else}
<p class="muted">{$lang.text_no_addresses}</p>
{/if}
</section>

<section class="card set-card">
<h2>{$lang.header_delete_email} <a class="set-help" href="adminhelp.php{$sid}#delete_email_address">[?]</a></h2>
{if $delete_addresses}
{form action="xadminusers.php$sid" name="adminusers_delete_email"}
<div class="set-row adm-pick">
<label class="set-label" for="delete_email">{$lang.text_delete_email}</label>
<select id="delete_email" name="delete_email[]" size="8" multiple required class="set-multi">
{foreach from=$delete_address key=email item=id}
<option value="{$id}">{$email|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-spam" name="button_delete_email" value="1">{$lang.button_delete_email}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_addresses}</p>
{/if}
</section>

<section class="card set-card">
<h2>{$lang.header_delete_user} <a class="set-help" href="adminhelp.php{$sid}#delete_user">[?]</a></h2>
{if $del_users}
{form action="xadminusers.php$sid" name="adminusers_delete_user"}
<div class="set-row adm-pick">
<label class="set-label" for="del_user">{$lang.text_user}</label>
<select id="del_user" name="del_user[]" size="8" multiple required class="set-multi">
{foreach from=$del_user key=name item=id}
<option value="{$id}">{$name|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-buttons"><button type="submit" class="btn btn-spam" name="button_delete_user" value="1">{$lang.button_delete_user}</button></div>
</form>
{else}
<p class="muted">{$lang.text_no_users}</p>
{/if}
</section>
</div>
{include file="admin_foot.tpl"}
