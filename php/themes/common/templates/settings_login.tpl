{* The account's user name (where it may be changed) and password, for
   sites where Maia keeps the passwords itself. *}
<section class="card set-card">
<h2>{$lang.header_login_info}</h2>
{form action="xsettings.php$sid" name="settings"}
<input type="hidden" name="user_id" value="{$euid}">
{if $enable_username_changes || $super}
<div class="set-row">
<label class="set-label" for="new_login_name">{$lang.text_new_login_name}</label>
<input type="text" id="new_login_name" name="new_login_name" value="{$user_name|escape:'html':'UTF-8'}" autocomplete="username" autocapitalize="none" spellcheck="false">
</div>
{else}
<input type="hidden" name="new_login_name" value="{$user_name|escape:'html':'UTF-8'}">
{/if}
<div class="set-row">
<label class="set-label" for="new_password">{$lang.text_new_password}</label>
<input type="password" id="new_password" name="new_password" value="" autocomplete="new-password">
</div>
<div class="set-row">
<label class="set-label" for="confirm_new_password">{$lang.text_confirm_new_password}</label>
<input type="password" id="confirm_new_password" name="confirm_new_password" value="" autocomplete="new-password">
</div>
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="change_login_info" value="1">{$lang.button_change_login_info}</button>
</div>
</form>
</section>
