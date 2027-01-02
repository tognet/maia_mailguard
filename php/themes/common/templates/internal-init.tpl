{* The first-run setup for internal authentication (internal-init.php):
   shown before anyone can log in, while there is no super administrator.
   It saves the settings below, makes an account for the address given
   and mails its login there. The login link then registers whoever logs
   in with it first as super administrator, as the installers say
   (login.php?super=register). $error is HTML: the page escapes the mail
   server's answer, the rest is its own text. *}
{include file="auth_head.tpl" wide=true}

{if $submitted}
<div class="card" role="status">
{if $created}
<p>{$lang.text_auto_creation}</p>
<p>{$lang.text_auto_passwords}</p>
<p>{$lang.text_instructions}</p>
{/if}
{if $error}<p class="notice notice-error">{$error}</p>{/if}
</div>
<a class="btn btn-primary" href="login.php?super=register&amp;lang={$display_language|escape:'url'}">{$lang.link_login}</a>
{else}
<form method="post" action="internal-init.php?lang={$display_language|escape:'url'}" class="card">
<h2>{$lang.header_initial_settings}</h2>
{if $error}<div class="notice notice-error" role="alert">{$error}</div>{/if}

<div class="field">
<label for="your_email">{$lang.text_your_email}</label>
<input type="email" id="your_email" name="your_email" value="{$your_email|escape:'html':'UTF-8'}" required autocomplete="email" autocapitalize="none" spellcheck="false" autofocus>
</div>

<div class="field">
<label for="admin_email">{$lang.text_admin_email}</label>
<input type="email" id="admin_email" name="admin_email" value="{$admin_email|escape:'html':'UTF-8'}" autocapitalize="none" spellcheck="false">
</div>

<div class="field">
<label for="reminder_login_url">{$lang.text_reminder_login_url}</label>
<input type="text" id="reminder_login_url" name="reminder_login_url" value="{$reminder_login_url|escape:'html':'UTF-8'}" inputmode="url" autocapitalize="none" spellcheck="false">
</div>

<div class="field">
<label for="newuser_template_file">{$lang.text_newuser_template_file}</label>
<input type="text" id="newuser_template_file" name="newuser_template_file" value="{$newuser_template_file|escape:'html':'UTF-8'}" autocapitalize="none" spellcheck="false">
</div>

<div class="field">
<label for="trusted_server">{$lang.text_trusted_mail_server}</label>
<input type="text" id="trusted_server" name="trusted_server" value="{$trusted_server|escape:'html':'UTF-8'}" required autocapitalize="none" spellcheck="false">
</div>

<div class="field">
<label for="trusted_port">{$lang.text_trusted_mail_server_port}</label>
<input type="number" id="trusted_port" name="trusted_port" value="{$trusted_port|escape:'html':'UTF-8'}" min="1" max="65535" step="1" required>
</div>

<button type="submit" name="submit" value="{$lang.button_initialize|escape:'html':'UTF-8'}" class="btn btn-primary">{$lang.button_initialize}</button>
</form>
{/if}

{include file="auth_foot.tpl"}
