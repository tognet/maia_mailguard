{* The filter settings of one address, or of a domain: for each of the four
   checks whether it is on and what becomes of the mail it catches, and the
   spam scores. A check the administrator has not left to the users is
   shown as it is, with no choice. *}
{form action="xsettings.php$sid" name="settings"}
<input type="hidden" name="address_id" value="{$address_id}">
<div class="set-cards">
<section class="card set-card">
<div class="set-row">
<h2 class="set-label">{$lang.text_virus_scanning}</h2>
{if $user_virus_scanning}
<div class="seg seg-plain" role="group" aria-label="{$lang.text_virus_scanning|escape:'html':'UTF-8'}">
<label><input type="radio" name="viruses" value="yes" {$bv_y_checked}><span>{$lang.text_enabled}</span></label>
<label><input type="radio" name="viruses" value="no" {$bv_n_checked}><span>{$lang.text_disabled}</span></label>
</div>
{else}<span>{if $bv_y_checked}{$lang.text_enabled}{else}{$lang.text_disabled}{/if}</span>{/if}
</div>
<div class="set-row">
<span class="set-label">{$lang.text_detected_viruses}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_detected_viruses|escape:'html':'UTF-8'}">
<label><input type="radio" name="virus_destiny" value="label" {$v_l_checked}><span>{$lang.text_labeled}</span></label>
<label><input type="radio" name="virus_destiny" value="quarantine" {$v_q_checked}><span>{$lang.text_quarantined}</span></label>
<label><input type="radio" name="virus_destiny" value="discard" {$v_d_checked}><span>{$lang.text_discarded}</span></label>
</div>
</div>
</section>

<section class="card set-card">
<div class="set-row">
<h2 class="set-label">{$lang.text_spam_filtering}</h2>
{if $user_spam_filtering}
<div class="seg seg-plain" role="group" aria-label="{$lang.text_spam_filtering|escape:'html':'UTF-8'}">
<label><input type="radio" name="spam" value="yes" {$bs_y_checked}><span>{$lang.text_enabled}</span></label>
<label><input type="radio" name="spam" value="no" {$bs_n_checked}><span>{$lang.text_disabled}</span></label>
</div>
{else}<span>{if $bs_y_checked}{$lang.text_enabled}{else}{$lang.text_disabled}{/if}</span>{/if}
</div>
<div class="set-row">
<span class="set-label">{$lang.text_detected_spam}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_detected_spam|escape:'html':'UTF-8'}">
<label><input type="radio" name="spam_destiny" value="label" {$s_l_checked}><span>{$lang.text_labeled}</span></label>
<label><input type="radio" name="spam_destiny" value="quarantine" {$s_q_checked}><span>{$lang.text_quarantined}</span></label>
<label><input type="radio" name="spam_destiny" value="discard" {$s_d_checked}><span>{$lang.text_discarded}</span></label>
</div>
</div>
<div class="set-row">
<span class="set-label">{$lang.text_prefix_subject}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_prefix_subject|escape:'html':'UTF-8'}">
<label><input type="radio" name="modify_subject" value="yes" {$sms_y_checked}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="modify_subject" value="no" {$sms_n_checked}><span>{$lang.text_no}</span></label>
</div>
</div>
<div class="set-row">
<label class="set-label" for="level1">{$lang.text_add_spam_header}</label>
<span class="set-score">&ge; <input type="text" inputmode="decimal" id="level1" name="level1" value="{$level1|string_format:'%g'}" size="7"></span>
</div>
<div class="set-row">
<label class="set-label" for="level2">{$lang.text_consider_mail_spam}</label>
<span class="set-score">&ge; <input type="text" inputmode="decimal" id="level2" name="level2" value="{$level2|string_format:'%g'}" size="7"></span>
</div>
<p class="muted set-hint">{$lang.text_spam_level_hint}</p>
</section>

<section class="card set-card">
<div class="set-row">
<h2 class="set-label">{$lang.text_attachment_filtering}</h2>
{if $user_banned_files_checking}
<div class="seg seg-plain" role="group" aria-label="{$lang.text_attachment_filtering|escape:'html':'UTF-8'}">
<label><input type="radio" name="banned" value="yes" {$bb_y_checked}><span>{$lang.text_enabled}</span></label>
<label><input type="radio" name="banned" value="no" {$bb_n_checked}><span>{$lang.text_disabled}</span></label>
</div>
{else}<span>{if $bb_y_checked}{$lang.text_enabled}{else}{$lang.text_disabled}{/if}</span>{/if}
</div>
<div class="set-row">
<span class="set-label">{$lang.text_mail_with_attachments}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_mail_with_attachments|escape:'html':'UTF-8'}">
<label><input type="radio" name="banned_destiny" value="label" {$b_l_checked}><span>{$lang.text_labeled}</span></label>
<label><input type="radio" name="banned_destiny" value="quarantine" {$b_q_checked}><span>{$lang.text_quarantined}</span></label>
<label><input type="radio" name="banned_destiny" value="discard" {$b_d_checked}><span>{$lang.text_discarded}</span></label>
</div>
</div>
</section>

<section class="card set-card">
<div class="set-row">
<h2 class="set-label">{$lang.text_bad_header_filtering}</h2>
{if $user_bad_header_checking}
<div class="seg seg-plain" role="group" aria-label="{$lang.text_bad_header_filtering|escape:'html':'UTF-8'}">
<label><input type="radio" name="headers" value="yes" {$bh_y_checked}><span>{$lang.text_enabled}</span></label>
<label><input type="radio" name="headers" value="no" {$bh_n_checked}><span>{$lang.text_disabled}</span></label>
</div>
{else}<span>{if $bh_y_checked}{$lang.text_enabled}{else}{$lang.text_disabled}{/if}</span>{/if}
</div>
<div class="set-row">
<span class="set-label">{$lang.text_mail_with_bad_headers}</span>
<div class="seg seg-plain" role="group" aria-label="{$lang.text_mail_with_bad_headers|escape:'html':'UTF-8'}">
<label><input type="radio" name="headers_destiny" value="label" {$h_l_checked}><span>{$lang.text_labeled}</span></label>
<label><input type="radio" name="headers_destiny" value="quarantine" {$h_q_checked}><span>{$lang.text_quarantined}</span></label>
<label><input type="radio" name="headers_destiny" value="discard" {$h_d_checked}><span>{$lang.text_discarded}</span></label>
</div>
</div>
</section>
</div>
<div class="set-buttons">
<button type="submit" class="btn btn-primary" name="upone" value="1">{$lang.button_update_address}</button>
{if !$domain_user}<button type="submit" class="btn" name="upall" value="1">{$lang.button_update_all_addresses}</button>{/if}
<button type="reset" class="btn">{$lang.button_reset}</button>
</div>
</form>
