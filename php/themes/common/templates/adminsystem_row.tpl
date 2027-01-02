{* One setting of System Configuration: its label, a link to its help, and
   its field. field: the setting's name (also its help anchor); kind: yesno,
   accept (oversized mail), number, decimal, text, wide (paths, addresses
   and links), colour or lookup (the virus name rules); min and max for a
   number. The label is the language's text_<field>. *}
{assign var="label" value="text_`$field`"}
{assign var="value" value=$cfg[$field]}
<div class="set-row{if isset($invalid[$field])} sys-invalid{/if}">
{if $kind == "yesno" || $kind == "accept"}
<span class="set-label"><span id="lbl_{$field}">{$lang[$label]}</span> <a class="set-help" href="adminhelp.php{$sid}#{$field}" target="maia_help">[?]</a></span>
<div class="seg seg-plain" role="group" aria-labelledby="lbl_{$field}"{if isset($invalid[$field])} aria-invalid="true"{/if}>
{if $kind == "yesno"}
<label><input type="radio" name="{$field}" value="Y"{if $value} checked{/if}><span>{$lang.text_yes}</span></label>
<label><input type="radio" name="{$field}" value="N"{if !$value} checked{/if}><span>{$lang.text_no}</span></label>
{else}
<label><input type="radio" name="{$field}" value="P"{if $value == "P"} checked{/if}><span>{$lang.text_accept}</span></label>
<label><input type="radio" name="{$field}" value="B"{if $value != "P"} checked{/if}><span>{$lang.text_reject}</span></label>
{/if}
</div>
{else}
<span class="set-label"><label for="{$field}">{$lang[$label]}</label> <a class="set-help" href="adminhelp.php{$sid}#{$field}" target="maia_help">[?]</a></span>
{if $kind == "number"}
<input type="number" id="{$field}" name="{$field}" min="{$min|default:0}" max="{$max|default:2147483647}" step="1" required value="{$value|escape:'html':'UTF-8'}" class="sys-number"{if isset($invalid[$field])} aria-invalid="true"{/if}>
{elseif $kind == "decimal"}
<input type="number" id="{$field}" name="{$field}" min="0" step="0.01" required value="{$value|escape:'html':'UTF-8'}" class="sys-number"{if isset($invalid[$field])} aria-invalid="true"{/if}>
{elseif $kind == "colour" && preg_match('/^#[0-9a-fA-F]{6}$/', $value)}
<span class="sys-colour"><input type="color" id="{$field}" name="{$field}" value="{$value|lower}" data-hex="hex_{$field}"><code id="hex_{$field}">{$value|lower}</code></span>
{elseif $kind == "lookup"}
<select id="{$field}" name="{$field}"{if isset($invalid[$field])} aria-invalid="true"{/if}>
{foreach from=["" => "text_none", "fprot" => "text_fprot", "fsecure" => "text_fsecure", "fsecurejp" => "text_fsecurejp", "google" => "text_google", "mcafee" => "text_mcafee", "nod32" => "text_nod32", "norman" => "text_norman", "sophos" => "text_sophos", "symantec" => "text_symantec", "trend" => "text_trend"] key=rule item=rule_label}
<option value="{$rule}"{if $rule == $value} selected{/if}>{$lang[$rule_label]}</option>
{/foreach}
</select>
{else}
{* text, wide, and a colour stored in some other form than #rrggbb *}
<input type="text" id="{$field}" name="{$field}" value="{$value|escape:'html':'UTF-8'}" maxlength="{if $kind == 'colour'}32{elseif $field == 'currency_label'}15{else}255{/if}"{if $kind == "wide"} class="sys-wide"{elseif $kind == "text"} class="sys-number"{/if}{if isset($invalid[$field])} aria-invalid="true"{/if}>
{/if}
{/if}
</div>
