{* Statistics: clearing the mail, virus and SpamAssassin rule statistics,
   each at once with its own button, as before. *}
{include file="admin_head.tpl"}
<section class="card set-card">
<h2>{$lang.header_reset_stats} <a class="set-help" href="adminhelp.php{$sid}#reset_statistics">[?]</a></h2>
{form action="xadminstats.php$sid" name="adminstats"}
<div class="set-row"><span class="set-label">{$lang.text_reset_user_stats}</span><button type="submit" class="btn" name="reset_users" value="1">{$lang.button_reset}</button></div>
<div class="set-row"><span class="set-label">{$lang.text_reset_virus_stats}</span><button type="submit" class="btn" name="reset_viruses" value="1">{$lang.button_reset}</button></div>
<div class="set-row"><span class="set-label">{$lang.text_reset_rule_stats}</span><button type="submit" class="btn" name="reset_rules" value="1">{$lang.button_reset}</button></div>
<div class="set-row"><span class="set-label">{$lang.text_reset_all_stats}</span><button type="submit" class="btn btn-spam" name="reset_all" value="1">{$lang.button_reset}</button></div>
</form>
</section>
{include file="admin_foot.tpl"}
