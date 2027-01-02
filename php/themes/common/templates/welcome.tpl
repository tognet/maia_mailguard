{* The Welcome page: what is waiting in each mail list, the protection
   level, what has been blocked so far, and the way to empty the lists.
   $lists comes from mail_lists(): the lists whose checks are switched on
   or that hold something. *}
{include file="page_head.tpl" current="welcome"}
<main class="page welcome">
{if $message}<div class="notice" role="status">{$message}</div>{/if}
<h1>{$lang.text_welcome_greeting}</h1>
{if $firsttime}<div class="card welcome-first">{$lang.text_welcome_first_time}</div>{/if}
<section class="welcome-part">
<h2>{$lang.header_waiting}</h2>
{foreach from=$lists item=list}
<div class="waiting" data-list="{$list.type}">
<div class="waiting-count{if $list.count == 0} waiting-none{/if}">{$list.count}</div>
<div class="waiting-text">
<div class="waiting-title">{$list.title}</div>
<div class="muted">{if $list.count == 0}{$lang.text_nothing_waiting}{elseif $list.type == 'ham'}{$hamtext}{elseif $list.type == 'spam'}{$spamtext}{elseif $list.type == 'virus'}{$virustext}{elseif $list.type == 'attachment'}{$bannedtext}{else}{$headertext}{/if}</div>
</div>
{if $list.count > 0}
<a class="btn btn-primary" href="list-cache.php{$msid}cache_type={$list.type}">{if $list.type == 'ham'}{$lang.action_ham_cache}{elseif $list.type == 'spam'}{$lang.action_spam_cache}{elseif $list.type == 'virus'}{$lang.action_virus_cache}{elseif $list.type == 'attachment'}{$lang.action_banned_cache}{else}{$lang.action_header_cache}{/if}</a>
{/if}
</div>
{/foreach}
</section>
{* Personalized filter training ($training from filter_training()): until
   the account's own Bayes database is in use, a card with how far each
   side has learned; after that, one line saying how recently mail was
   confirmed. *}
{if $training}
{if $training.active}
<section class="welcome-part train-line" aria-label="{$lang.header_training|escape:'html':'UTF-8'}">
<div class="train-status train-{$training.state}">
<span class="train-dot" aria-hidden="true">{if $training.state == "good"}&#10003;{else}!{/if}</span>
<span class="train-text"><b>{$lang.header_training}: {$training.state_text}.</b> {$training.detail}</span>
{if $training.state != "good"}<a href="list-cache.php{$msid}cache_type=spam">{$lang.link_training_review}</a>{/if}
</div>
</section>
{else}
<section class="card welcome-part train">
<h2>{$lang.header_training}</h2>
<div class="train-bars">
{foreach from=$training.sides item=side}
<div class="train-row">
<span class="train-label">{$side.label}</span>
<span class="train-track" aria-hidden="true"><span class="train-learned" style="width:{$side.learned_pct}%"></span>{if $side.waiting_pct > 0}<span class="train-waiting" style="left:{$side.learned_pct}%;width:{$side.waiting_pct}%"></span>{/if}</span>
<span class="train-count">{if $side.reached}<span class="train-reached" aria-hidden="true">&#10003;</span> {/if}{$side.text}</span>
</div>
{/foreach}
</div>
<p class="muted train-note">{$training.until}{if $training.waiting} {$lang.text_training_waiting}{/if}</p>
<div class="train-next">
<p>{$training.next}</p>
{if $training.button_ham || $training.button_spam}
<div class="train-buttons">
{if $training.button_ham}<a class="btn btn-primary" href="list-cache.php{$msid}cache_type=ham">{$lang.button_training_ham}</a>{/if}
{if $training.button_spam}<a class="btn btn-primary" href="list-cache.php{$msid}cache_type=spam">{$lang.button_training_spam}</a>{/if}
</div>
{/if}
</div>
</section>
{/if}
{/if}
<div class="welcome-row">
{* (no level where the system configuration leaves none of the checks to
   the user) *}
{if $protection != ""}
<section class="card welcome-part">
<h2>{$lang.text_welcome_current_level} {$lang.radio_protection.$protection}</h2>
{form name="protectionlevel" action="welcome.php$sid"}
<div class="welcome-level">
<div class="seg" role="group" aria-label="{$lang.text_welcome_current_level|escape:'html':'UTF-8'}">
<label><input type="radio" name="protection_level" value="off"{if $protection == "off"} checked{/if}><span>{$lang.radio_protection.off}</span></label>
<label><input type="radio" name="protection_level" value="low"{if $protection == "low"} checked{/if}><span>{$lang.radio_protection.low}</span></label>
<label><input type="radio" name="protection_level" value="medium"{if $protection == "medium"} checked{/if}><span>{$lang.radio_protection.medium}</span></label>
<label><input type="radio" name="protection_level" value="high"{if $protection == "high"} checked{/if}><span>{$lang.radio_protection.high}</span></label>
</div>
<button type="submit" name="change_protection" value="1" class="btn">{$lang.button_change_protection}</button>
</div>
</form>
{if $protection == "custom"}<p class="muted">{$lang.text_welcome_custom_level}</p>{/if}
</section>
{/if}
<section class="card welcome-part">
<h2>{$lang.header_blocked}</h2>
<ul class="welcome-blocked">
<li><b>{$spam_for_user}</b> {$lang.text_welcome_spam_blocked}</li>
<li><b>{$virus_for_user}</b> {$lang.text_welcome_virus_blocked}</li>
<li><b>{$spam_for_system}</b> {$lang.text_welcome_spam_blocked_system}</li>
<li><b>{$virus_for_system}</b> {$lang.text_welcome_virus_blocked_system}</li>
</ul>
</section>
</div>
{* (not to an administrator who may not read this account's mail) *}
{if $itemcount > 0 && $showmail}
<details class="welcome-delete">
<summary>{$lang.button_delete_all_items}</summary>
{form action="welcome.php$sid" name="cache"}
<input type="hidden" name="maxitemid" value="{$maxitemid}">
<p>{$lang.text_delete_all_confirm|sprintf:$itemcount}</p>
<button type="submit" name="delete_all_items" value="1" class="btn btn-spam">{$lang.button_delete_all_items}</button>
</form>
</details>
{/if}
</main>
{include file="page_foot.tpl"}
