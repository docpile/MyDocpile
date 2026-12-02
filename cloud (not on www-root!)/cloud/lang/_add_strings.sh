#!/bin/bash


# ==============================================================================
# CONFIGURATION
# ==============================================================================

TARGET_ANCHOR="source_mailbox_hint"

# ==============================================================================
# ARRAYS
# ==============================================================================

KEYS=(
    "set_autohide_tabbar"
    "set_autohide_tabbar_hint"
    "tabbar_handle_tip"
)

declare -A TRANSLATIONS

TRANSLATIONS[en]="Auto-hide Top Tab Bar|Double-click tab bar to toggle|Show tabs (double-click to pin/unpin)"
TRANSLATIONS[de]="Obere Tab-Leiste automatisch ausblenden|Doppelklick auf Tab-Leiste zum Umschalten|Tabs anzeigen (Doppelklick zum Anheften/Lösen)"
TRANSLATIONS[es]="Ocultar automáticamente la barra de pestañas superior|Doble clic en la barra de pestañas para alternar|Mostrar pestañas (doble clic para fijar/desfijar)"
TRANSLATIONS[fr]="Masquer automatiquement la barre d'onglets supérieure|Double-cliquez sur la barre d'onglets pour basculer|Afficher les onglets (double-clic pour épingler/détacher)"
TRANSLATIONS[it]="Nascondi automaticamente la barra schede superiore|Doppio clic sulla barra schede per alternare|Mostra schede (doppio clic per fissare/sganciare)"
TRANSLATIONS[pt]="Ocultar automaticamente a barra de abas superior|Clique duas vezes na barra de abas para alternar|Mostrar abas (clique duplo para fixar/desafixar)"
TRANSLATIONS[ru]="Автоскрытие верхней панели вкладок|Двойной клик по панели вкладок для переключения|Показать вкладки (двойной клик - закрепить/открепить)"
TRANSLATIONS[tr]="Üst sekme çubuğunu otomatik gizle|Geçiş yapmak için sekme çubuğuna çift tıklayın|Sekmeleri göster (sabitlemek/kaldırmak için çift tıklayın)"
TRANSLATIONS[zh-cn]="自动隐藏顶部 签 |双击 签 以切换|显示 签页（双击固定/取消固定）"
TRANSLATIONS[ja]="上部のタブバーを自動的に す|タブバーをダブルクリックして切り替え|タブを表示（ダブルクリックで固定/解除）"
TRANSLATIONS[ko]="상단 탭 표시줄 자동 숨기기|탭 표시줄을 두 번 클릭하여  환|탭 표시(두 번 클릭하여   /해 )"
TRANSLATIONS[ar]="إخفاء شريط علامات التبويب العلوي تلقائياً|انقر نقراً مزدوجاً على شريط التبويب للتبديل|إظهار علامات التبويب (نقر مزدوج للتثبيت/إلغاء التثبيت)"
TRANSLATIONS[fa]="مخفی سازی خودکار نوار تب بالایی|برای تغییر وضعیت روی نوار تب دوبار کلیک کنید|نمایش تب ها (دوبار کلیک برای سنجاق/لغو سنجاق)"
TRANSLATIONS[hi]="शीर्ष टैब बार स्वतः छिपाएं|टॉगल करने के लिए टैब बार पर डबल-क्लिक करें|टैब दिखाएं (पिन/अनपिन करने के लिए डबल-क्लिक करें)"
TRANSLATIONS[vi]="Tự động ẩn thanh tab trên cùng|Nhấp đúp v o thanh tab để chuyển đổi|Hiện các tab (nhấp đúp để ghim/bỏ ghim)"
TRANSLATIONS[uk]="Автоприховування верхньої панелі вкладок|Подвійний клік по панелі вкладок для перемикання|Показати вкладки (подвійний клік - закріпити/відкріпити)"
TRANSLATIONS[bar]="Obere Tab-Leistn automatisch ausblendn|Doppelklick auf d'Tab-Leistn zum Umschaltn|Tabs ozoagn (Doppelklick zum Anheftn/Lösen)"
TRANSLATIONS[hes]="Obere Tab-Leist automatisch ausblende|Doppelklick uff die Tab-Leist zum Umschalde|Tabs aazeische (Doppelklick zum Fesdmache/Löse)"
TRANSLATIONS[lb]="Iewescht Tab-Läischt automatesch verstoppen|Duebelklick op d'Tab-Läischt fir ze wiesselen|Tabs weisen (Duebelklick fir ze fixéieren/léisen)"
TRANSLATIONS[pcm]="Auto-hide Top Tab Bar|Double-click tab bar to switch am|Show tabs (double-click to pin/unpin)"

# ==============================================================================
# EXECUTION ENGINE
# ==============================================================================


# ==============================================================================
# SELF-REPAIR PRE-FLIGHT CHECK
# ==============================================================================
# Prevents infinite loops by setting an environment flag during the restart
if [[ -z "$_SELF_REPAIR_ATTEMPTED" ]]; then
    # Check if the script contains hidden UTF-8 non-breaking spaces
    # Check for NBSP, typographic spaces (U+2000-U+200A), zero-width characters (U+200B-U+200F), and BOM
    if grep -qE $'\xC2\xA0|\xE2\x80[\x80-\x8F]|\xEF\xBB\xBF' "$0" 2>/dev/null; then
        echo " ️ Invisible/rogue space characters detected in the script."
        echo "🔧 Initiating self-repair..."
        
        # Perl is used for safe, cross-platform in-place replacement (macOS/Linux)
        # 1. Replace NBSP and typographic spaces with standard spaces
        # 2. Strip zero-width formatting characters and Byte Order Mark (BOM)
        perl -pi -e 's/\xC2\xA0/ /g; s/\xE2\x80[\x80-\x8A]/ /g; s/\xE2\x80[\x8B-\x8F]//g; s/\xEF\xBB\xBF//g' "$0"
       
        echo "✅ Self-repair complete! Restarting script..."
        export _SELF_REPAIR_ATTEMPTED=1
        exec bash "$0" "$@"
    fi
fi





remove_duplicate_keys() {
    local target_dir="${1:-.}"
    
    echo "Scanning for duplicate keys in $target_dir..."
    
    for file in "$target_dir"/*.php; do
        [[ -f "$file" ]] || continue
        
        # This awk block loads all lines, determines the *last* occurrence of each key,
        # and then prints the lines, skipping over non-last duplicates.
        local duplicates
        duplicates=$(awk '
        BEGIN { removed=0 }
        
        # Pass 1: Read all lines and find the index of the LAST occurrence of each key
        {
            lines[NR] = $0
            if (/^[ \t]*['\''"][^'\''"]+['\''"][ \t]*=>/) {
                split($0, parts, "=>")
                key = parts[1]
                gsub(/^[ \t]*['\''"]|['\''"][ \t]*$/, "", key)
                last_seen[key] = NR
            }
        }
        
        # Pass 2: Output lines, skipping keys that are not at their last_seen index
        END {
            for (i=1; i<=NR; i++) {
                is_duplicate = 0
                line = lines[i]
                
                if (line ~ /^[ \t]*['\''"][^'\''"]+['\''"][ \t]*=>/) {
                    split(line, parts, "=>")
                    key = parts[1]
                    gsub(/^[ \t]*['\''"]|['\''"][ \t]*$/, "", key)
                    
                    if (last_seen[key] != i) {
                        is_duplicate = 1
                        removed++
                    }
                }
                
                if (!is_duplicate) {
                    print line > tmp_file
                }
            }
            print removed
        }
        ' tmp_file="${file}.tmp" "$file")
        
        if [[ "$duplicates" -gt 0 ]]; then
            mv "${file}.tmp" "$file"
            echo "✅ Removed $duplicates duplicate key(s) from $(basename "$file")"
        else
            rm -f "${file}.tmp"
        fi
    done
    
    echo "Done."
}


for lang in "${!TRANSLATIONS[@]}"; do
    file="${lang}.php"
    
    if [[ -f "$file" ]]; then
        IFS='|' read -r -a vals <<< "${TRANSLATIONS[$lang]}"
        
        if [[ ${#KEYS[@]} -ne ${#vals[@]} ]]; then
            echo "❌ Error in $file: Provided ${#vals[@]} translations, but expected ${#KEYS[@]} keys. Skipping."
            continue
        fi

        payload=""
        
        for i in "${!KEYS[@]}"; do
            key="${KEYS[$i]}"
            val="${vals[$i]}"
            val_esc="${val//\'/\\\'}"
            
            # Check if key already exists (handles both single and double quotes)
            if grep -qE "^[ \t]*['\"]${key}['\"][ \t]*=>" "$file"; then
                # Edit value of existing key in-place
            # Edit value of existing key in-place
            KEY="$key" VAL="$val_esc" awk '
            $0 ~ "^[ \t]*[\"\\047]" ENVIRON["KEY"] "[\"\\047][ \t]*=>" {
                match($0, /^[ \t]*/)
                indent = substr($0, RSTART, RLENGTH)
                print indent "\047" ENVIRON["KEY"] "\047 => \047" ENVIRON["VAL"] "\047,"
                next
            }
            { print }
            ' "$file" > "${file}.tmp" && mv "${file}.tmp" "$file"
            else
                # Buffer new key for appending at target anchor
                payload+="    '${key}' => '${val_esc}',"$'\n'
            fi
        done

        # If there are brand new keys missing from the file, inject them at the anchor
        if [[ -n "$payload" ]]; then
            PAYLOAD="$payload" ANCHOR="$TARGET_ANCHOR" awk '
            { print $0 }
            $0 ~ ENVIRON["ANCHOR"] { printf "%s", ENVIRON["PAYLOAD"] }
            ' "$file" > "${file}.tmp" && mv "${file}.tmp" "$file"
        fi
        
        echo "✅ Updated $file"
    else
        echo " ️  Warning: $file not found in the current directory."
    fi
done

echo Removing duplicates now...
remove_duplicate_keys
echo "🎉 All done!"