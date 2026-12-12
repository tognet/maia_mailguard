{* The miscellaneous settings of the account, or of a domain. *}
<section class="card set-card">
<h2>{$lang.header_miscellaneous}</h2>
{form action="xsettings.php$sid" name="settings"}
<input type="hidden" name="domain_id" value="{$domain_id}">
{if !$domain_user && ($reminder_threshold_count > 0)}
<div class="set-row">
<span class="set-label">{$lang.text_reminders}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_reminders|escape:'html':'UTF-8'}">
<label><input type="radio" name="reminder" value="yes" {$rm_y_checked}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="reminder" value="no" {$rm_n_checked}><span>{$lang.text_no}</span></label>
</div>
</div>
{/if}
{if $enable_charts}
<div class="set-row">
<span class="set-label">{$lang.text_charts}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_charts|escape:'html':'UTF-8'}">
<label><input type="radio" name="charts" value="yes" {$ch_y_checked}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="charts" value="no" {$ch_n_checked}><span>{$lang.text_no}</span></label>
</div>
</div>
{/if}
{if $enable_spamtraps}
<div class="set-row">
<span class="set-label">{$lang.text_spamtrap}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_spamtrap|escape:'html':'UTF-8'}">
<label><input type="radio" name="spamtrap" value="yes" {$st_y_checked}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="spamtrap" value="no" {$st_n_checked}><span>{$lang.text_no}</span></label>
</div>
</div>
{/if}
<div class="set-row">
<span class="set-label">{$lang.text_auto_whitelist}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_auto_whitelist|escape:'html':'UTF-8'}">
<label><input type="radio" name="auto_whitelist" value="yes" {$wl_y_checked}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="auto_whitelist" value="no" {$wl_n_checked}><span>{$lang.text_no}</span></label>
</div>
</div>
<div class="set-row">
<span class="set-label">{$lang.text_cache_ham_question}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_cache_ham_question|escape:'html':'UTF-8'}">
<label><input type="radio" name="discard_ham" value="N" {if $discard_ham == 'N'}checked{/if}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="discard_ham" value="Y" {if $discard_ham == 'Y'}checked{/if}><span>{$lang.text_no}</span></label>
</div>
</div>
<div class="set-row">
<label class="set-label" for="items_per_page">{$lang.text_items_per_page}</label>
<input type="number" id="items_per_page" name="items_per_page" min="1" max="1000" value="{$items_per_page|escape:'html':'UTF-8'}" class="set-short">
</div>
<div class="set-row">
<label class="set-label" for="digest_interval">{if $domain_user}{$lang.text_domain_digest_interval}{else}{$lang.text_digest_interval}{/if}</label>
<input type="number" id="digest_interval" name="digest_interval" min="0" value="{$quarantine_digest_interval|escape:'html':'UTF-8'}" class="set-short">
</div>
<div class="set-row">
<label class="set-label" for="language">{$lang.text_language}</label>
<select id="language" name="language">
{foreach from=$opt_lang_labels key=abbrev item=language_option}
<option value="{$abbrev|escape:'html':'UTF-8'}"{if $abbrev == $language} selected{/if}>{$language_option|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-row">
<label class="set-label" for="theme_id">{if $domain_user}{$lang.text_domain_theme}{else}{$lang.text_theme}{/if}</label>
<select id="theme_id" name="theme_id">
{foreach from=$themes key=key item=value}
<option value="{$key}"{if $key == $theme_id} selected{/if}>{$value|escape:'html':'UTF-8'}</option>
{/foreach}
</select>
</div>
<div class="set-row">
<label class="set-label" for="truncate_subject">{$lang.text_truncate_subject}</label>
<input type="number" id="truncate_subject" name="truncate_subject" min="0" value="{$truncate_subject|escape:'html':'UTF-8'}" class="set-short">
</div>
<div class="set-row">
<label class="set-label" for="truncate_email">{$lang.text_truncate_email}</label>
<input type="number" id="truncate_email" name="truncate_email" min="0" value="{$truncate_email|escape:'html':'UTF-8'}" class="set-short">
</div>
{if $domain_user}{if $system_enable_user_autocreation}
<div class="set-row">
<span class="set-label">{$lang.text_enable_user_autocreation}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_enable_user_autocreation|escape:'html':'UTF-8'}">
<label><input type="radio" name="enable_user_autocreation" value="Y" {if $enable_user_autocreation == 'Y'}checked{/if}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="enable_user_autocreation" value="N" {if $enable_user_autocreation == 'N'}checked{/if}><span>{$lang.text_no}</span></label>
</div>
</div>
{/if}{/if}
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="update_misc" value="1">{$lang.button_update_misc}</button>
<button type="reset" class="btn">{$lang.button_reset}</button>
</div>
</form>
</section>
