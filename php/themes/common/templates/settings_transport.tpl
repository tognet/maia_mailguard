{* A domain's routing domain and SMTP transport, for a superadministrator. *}
<section class="card set-card">
<h2>{$lang.header_transport} <a class="set-help" href="adminhelp.php{$sid}#domain_transport" target="_blank" rel="noopener">[?]</a></h2>
{form action="xsettings.php$sid" name="domaintransport"}
<input type="hidden" name="domain_id" value="{$domain_id}">
<div class="set-row">
<label class="set-label" for="routing_domain">{$lang.text_routing_domain}</label>
<input type="text" id="routing_domain" name="routing_domain" value="{$routing_domain|escape:'html':'UTF-8'}" autocapitalize="none" spellcheck="false">
</div>
<div class="set-row">
<label class="set-label" for="transport">{$lang.text_transport}</label>
<input type="text" id="transport" name="transport" value="{$transport|escape:'html':'UTF-8'}" autocapitalize="none" spellcheck="false">
</div>
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="set_transport" value="1">{$lang.button_transport}</button>
</div>
</form>
</section>
