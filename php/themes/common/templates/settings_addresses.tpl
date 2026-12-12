{* The account's addresses: each leads to its own filter settings, and any
   but the primary one can be made primary. Under them, where the site
   allows it, the form that links another address to the account. *}
<section class="card set-card">
<h2>{$lang.header_addresses}</h2>
{form action="xsettings.php$sid" name="settings"}
<input type="hidden" name="user_id" value="{$euid}">
<ul class="set-addresses">
<li>
<a class="set-address" href="settings.php{$msid}addid={$primary_email_id}">{$address|escape:'html':'UTF-8'}</a>
<span class="set-chip">{$lang.text_primary}</span>
</li>
{foreach from=$user_addr item=row}
<li>
<a class="set-address" href="settings.php{$msid}addid={$row.addid}">{$row.address|escape:'html':'UTF-8'}</a>
<button type="submit" class="btn btn-small" name="make_primary_{$row.addid}" value="1">{$lang.button_make_primary}</button>
</li>
{/foreach}
</ul>
</form>
</section>
{if $enable_address_linking}
<section class="card set-card">
<h2>{$lang.header_add_email}</h2>
{form action="xsettings.php$sid" name="addresslinking"}
<div class="set-row">
<label class="set-label" for="link-login">{$login}</label>
<input type="text" id="link-login" name="login" value="" autocomplete="off" autocapitalize="none" spellcheck="false" required>
</div>
<div class="set-row">
<label class="set-label" for="link-pass">{$lang.text_password}</label>
<input type="password" id="link-pass" name="authpass" value="" autocomplete="off" required>
</div>
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="add_email_address" value="1">{$lang.button_add_email_address}</button>
</div>
</form>
</section>
{/if}
