{* Shown when a link in a quarantine digest is opened (rescue.php for one
   mail, confirm.php for everything in the digest). The link itself changes
   nothing: the action is carried out when this form is sent. It works
   without JavaScript.
   $confirm_messages: received, sender and subject, already escaped by
   rescue.php. $confirm_counts: count and label, for confirm.php. With no
   $confirm_button there is nothing to do, and no form. *}
{include file="page_head.tpl"}
<main class="page dc">
<section class="card dc-card">
<h1>{$confirm_text}</h1>
{if $confirm_messages}
<table class="wb-table dc-table">
<thead><tr><th scope="col">{$lang.text_received}</th><th scope="col">{$lang.text_from}</th><th scope="col">{$lang.text_subject}</th></tr></thead>
<tbody>
{foreach from=$confirm_messages item=m}
<tr>
<td class="dc-date">{$m.received}</td>
<td class="dc-from">{$m.sender}</td>
<td class="dc-subject">{$m.subject}</td>
</tr>
{/foreach}
</tbody>
</table>
{/if}
{if $confirm_counts}
<ul class="dc-counts">
{foreach from=$confirm_counts item=c}
<li><span class="dc-count">{$c.count}</span> {$c.label}</li>
{/foreach}
</ul>
{/if}
{if $confirm_button}
{form action=$confirm_action name="digestconfirm"}
{if $confirm_wblist_label}
<label class="dc-wblist"><input type="checkbox" name="wblist" value="true"{if $confirm_wblist_checked} checked{/if}> {$confirm_wblist_label}</label>
{/if}
<div class="dc-buttons">
<button type="submit" name="digest_confirm" value="{$confirm_button|escape:'html':'UTF-8'}" class="btn btn-primary">{$confirm_button}</button>
<a class="btn" href="welcome.php{$sid}">{$lang.link_welcome}</a>
</div>
</form>
{else}
<div class="dc-buttons"><a class="btn" href="welcome.php{$sid}">{$lang.link_welcome}</a></div>
{/if}
</section>
</main>
{include file="page_foot.tpl"}
