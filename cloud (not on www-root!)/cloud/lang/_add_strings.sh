#!/bin/bash


# ==============================================================================
# CONFIGURATION
# ==============================================================================

TARGET_ANCHOR="tabbar_handle_tip"

# ==============================================================================
# ARRAYS
# ==============================================================================

KEYS=(
    "offline_cached_view"
    "retry"
    "maintenance_pending"
    "session_expired"
    "encrypting_verb"
    "uploading_verb"
    "retrying_chunk"
    "delete_perm_confirm"
    "prev"
    "cmp_wipe_slider"
    "cmp_side_by_side"
)

declare -A TRANSLATIONS

TRANSLATIONS[en]="Offline Mode - Showing cached directory state. Changes will sync when reconnected.|Retry|Maintenance mode pending. Please save your work and wait for tasks to finish.|Session expired. Please refresh the page.|Encrypting|Uploading|Reconnecting & resuming chunk|Permanently delete? This cannot be undone.|Previous|Wipe Slider|Side-by-Side"
TRANSLATIONS[de]="Offline-Modus - Zwischengespeicherter Ordnerstatus wird angezeigt. Änderungen werden bei Wiederverbindung synchronisiert.|Erneut versuchen|Wartungsmodus steht bevor. Bitte speichern Sie Ihre Arbeit und warten Sie, bis laufende Aufgaben abgeschlossen sind.|Sitzung abgelaufen. Bitte laden Sie die Seite neu.|Verschlüssele|Lade hoch|Verbinde erneut & setze Teil-Upload fort|Endgültig löschen? Dies kann nicht rückgängig gemacht werden.|Vorheriges|Wisch-Schieberegler|Nebeneinander"
TRANSLATIONS[es]="Modo sin conexión - Mostrando el estado en caché de la carpeta. Los cambios se sincronizarán al reconectar.|Reintentar|Modo de mantenimiento pendiente. Guarde su trabajo y espere a que terminen las tareas.|Sesión expirada. Por favor, recargue la página.|Cifrando|Subiendo|Reconectando y reanudando fragmento|¿Eliminar permanentemente? Esta acción no se puede deshacer.|Anterior|Control deslizante|Lado a lado"
TRANSLATIONS[fr]="Mode hors ligne - Affichage de l'état en cache du dossier. Les modifications seront synchronisées   la reconnexion.|Réessayer|Mode maintenance imminent. Veuillez enregistrer votre travail et attendre la fin des tâches.|Session expirée. Veuillez actualiser la page.|Chiffrement|Téléversement|Reconnexion et reprise du bloc|Supprimer définitivement ? Cette action est irréversible.|Précédent|Curseur de balayage|Côte   côte"
TRANSLATIONS[it]="Modalit  offline - Visualizzazione dello stato della cartella in cache. Le modifiche verranno sincronizzate alla riconnessione.|Riprova|Modalit  di manutenzione imminente. Salva il lavoro e attendi il completamento delle attivit .|Sessione scaduta. Ricarica la pagina.|Crittografia in corso|Caricamento in corso|Riconnessione e ripresa del blocco|Eliminare definitivamente? Questa azione non può essere annullata.|Precedente|Cursore a tendina|Affiancato"
TRANSLATIONS[pt]="Modo offline - Exibindo o estado em cache da pasta. As alterações serão sincronizadas ao reconectar.|Tentar novamente|Modo de manutenção pendente. Salve seu trabalho e aguarde a conclusão das tarefas.|Sessão expirada. Por favor, atualize a página.|Criptografando|Enviando|Reconectando e retomando parte|Excluir permanentemente? Esta ação não pode ser desfeita.|Anterior|Controle deslizante|Lado a lado"
TRANSLATIONS[ru]="Автономный режим - показан кэш папки. Изменения синхронизируются при подключении.|Повторить|Ожидается режим обслуживания. Сохраните работу и дождитесь завершения задач.|Сессия истекла. Пожалуйста, обновите страницу.|Шифрование|Загрузка|Переподключение и возобновление фрагмента|Удалить навсегда? Это действие нельзя отменить.|Предыдущий|Шторка сравнения| ядом"
TRANSLATIONS[tr]="Çevrimdışı Mod - Önbelleğe alınmış klasör durumu gösteriliyor. Değişiklikler yeniden bağlanıldığında eşitlenecek.|Yeniden dene|Bakım modu bekleniyor. Lütfen çalışmanızı kaydedin ve görevlerin bitmesini bekleyin.|Oturum süresi doldu. Lütfen sayfayı yenileyin.|Şifreleniyor|Yükleniyor|Yeniden bağlanılıyor ve parça devam ettiriliyor|Kalıcı olarak silinsin mi? Bu işlem geri alınamaz.|Önceki|Kaydırma Çubuğu|Yan Yana"
TRANSLATIONS[zh-cn]="离线模式 - 显示缓存的目录状态。重新连接后将同步更改。|重试|维护模式即将开始。请保存您的工作并等待任务完成。|会话已过期。请刷新页面。|正在 密|正在上 |正在重新连接并恢复分片|永久 除？此操作 法撤销。|上一个|滑动对比|并排对比"
TRANSLATIONS[ja]="オフラインモード - キャッシュされたフォルダ状態を表示しています。再接続時に変更が同期されます。|再試行|メンテナンスモード待機中です。作業を保存し、タスクの完了をお待ちく さい。|セッションの有効期限が切れました。ページを再読み込みしてく さい。|暗号化中|アップロード中|再接続してチャンクを再開中|完全に削除しますか？この操作は元に戻せません。|前へ|ワイプスライダー|並べて表示"
TRANSLATIONS[ko]="오프라인 모드 - 캐시된 폴더 상태를 표시 중입니다. 다시 연결되면 변경 사항이 동기화됩니다.|다시 시도| 지 관리 모드가 대기 중입니다. 작업을  장하  진행 중인 작업이 끝  때까지 기다  주세요.|세션이 만료되었습니다. 페이지를 새로  쳐 주세요.|암호화 중|업로드 중|다시 연결하  청크 재개 중|영구 으로 삭 하시 습니까? 이 작업은 취소  수 없습니다.|이 |와이프 슬라이더|나란히 보기"
TRANSLATIONS[ar]="وضع عدم الاتصال - عرض حالة المجلد المخزنة مؤقتاً. ستتم مزامنة التغييرات عند إعادة الاتصال.|إعادة المحاولة|وضع الصيانة قيد الانتظار. يرجى حفظ عملك والانتظار حتى انتهاء المهام.|انتهت صلاحية الجلسة. يرجى تحديث الصفحة.|جاري التشفير|جاري الرفع|جاري إعادة الاتصال واستئناف الجزء|حذف نهائياً؟ لا يمكن التراجع عن هذا الإجراء.|السابق|شريط المسح|جنباً إلى جنب"
TRANSLATIONS[fa]="حالت آفلاین - نمایش وضعیت کششده پوشه. تغییرات پس از اتصال مجدد همگامسازی میشوند.|تلاش مجدد|حالت تعمیر و نگهداری در انتظار است. لطفاً کار خود را ذخیره کنید و منتظر پایان کارها بمانید.|نشست منقضی شد. لطفاً صفحه را بازآوری کنید.|در حال رمزگذاری|در حال بارگذاری|در حال اتصال مجدد و ادامه بخش|برای همیشه حذف شود؟ این عمل قابل بازگشت نیست.|قبلی|اسلایدر مقایسهای|کنار هم"
TRANSLATIONS[hi]="ऑफ़लाइन मोड - कैश की गई फ़ोल्डर स्थिति दिखाई जा रही है। पुनः कनेक्ट होने पर परिवर्तन सिंक हो जाएंगे।|पुनः प्रयास करें|रखरखाव मोड लंबित है। कृपया अपना काम सहेजें और कार्यों के पूरा होने की प्रतीक्षा करें।|सत्र समाप्त हो गया। कृपया पृष्  को रीफ़्रेश करें।|एन्क्रिप्ट किया जा रहा है|अपलोड हो रहा है|पुनः कनेक्ट कर रहे हैं और भाग जारी रख रहे हैं|स्थायी रूप से हटाएं? इसे पूर्ववत नहीं किया जा सकता।|पिछला|वाइप स्लाइडर|साथ-साथ"
TRANSLATIONS[vi]="Chế độ ngoại tuyến - Đang hiển thị trạng thái thư mục đã lưu đệm. Thay đổi sẽ đồng bộ khi kết nối lại.|Thử lại|Chế độ bảo trì sắp bắt đầu. Vui lòng lưu công việc v  chờ các tác vụ ho n tất.|Phiên đã hết hạn. Vui lòng tải lại trang.|Đang mã hóa|Đang tải lên|Đang kết nối lại v  tiếp tục phần tải|Xóa vĩnh viễn? H nh động n y không thể ho n tác.|Trước|Thanh trượt so sánh|Song song"
TRANSLATIONS[uk]="Автономний режим - показано кеш папки. Зміни синхронізуються після відновлення з'єднання.|Повторити|Очікується режим обслуговування. Збережіть роботу та дочекайтеся завершення завдань.|Сесія закінчилася. Будь ласка, оновіть сторінку.|Шифрування|Завантаження|Повторне підключення та продовження фрагмента|Видалити назавжди? Цю дію неможливо скасувати.|Попередній|Повзунок порівняння|Поруч"
TRANSLATIONS[bar]="Offline-Modus - Zwischngspeicherter Ordnerstatus werd ozoagt. Änderunga wern bei da Wiedervabindung synchronisiert.|Nomoi probiern|Wartungsmodus steht bevor. Bittschön speicherts eichere Arbat und wartets bis ois fertig is.|Sitzung abglaufn. Bittschön ladts d'Seitn nei.|Vaschlüssln|Nauf-lodn|Verbind nei & mach mitm Teil-Upload weida|Endgültig löschn? Des ko ma nimma rückgängig macha.|Vorherigs|Wisch-Schieberegla|Nebanand"
TRANSLATIONS[hes]="Offline-Modus - Zwischengespeicherter Ordnerstatus werd aagezeischt. Änderunge wern bei de Wiedervabindung synchronisiert.|Nochma probiern|Wartungsmodus steht bevor. Bidde speicher dei Arweit un wart bis alles ferdisch is.|Sitzung abgelaufe. Bidde lad die Seit neu.|Vaschlüssle|Hochlade|Vabind neu & mach mim Teil-Upload weider|Endgültisch lösche? Des kann mer net rückgängisch mache.|Vorherisches|Wisch-Schieberegler|Newenanner"
TRANSLATIONS[lb]="Offline-Modus - Tëschegespäicherten Dossierstatus gëtt ugewisen. Ännerunge gi bei neier Verbindung synchroniséiert.|Nach eng Kéier probéieren|Wartungsmodus steet un. Späichert w.e.g. Är Aarbecht a waart bis d'Aufgaben ofgeschloss sinn.|Sessioun ofgelaf. Luet d'Säit w.e.g. nei.|Verschlësselen|Eroplueden|Nei verbannen an Deel-Upload weiderféieren|Definitiv läschen? Dëst kann net réckgängeg gemaach ginn.|Vireg|Wësch-Schieberegler|Niefteneen"
TRANSLATIONS[pcm]="Offline Mode - Showing saved folder state. Changes go sync when network come back.|Try again|Maintenance mode dey come. Abeg save your work and wait make tasks finish.|Session don expire. Abeg refresh di page.|Dey encrypt|Dey upload|Dey reconnect & continue chunk|Delete forever? You no fit undo dis one.|Previous|Wipe Slider|Side-by-Side"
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