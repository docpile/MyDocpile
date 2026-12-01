#!/bin/bash


# ==============================================================================
# CONFIGURATION
# ==============================================================================

TARGET_ANCHOR="source_mailbox_hint"

# ==============================================================================
# ARRAYS
# ==============================================================================

KEYS=(
    "unknown_date"
    "today"
    "yesterday"
    "this_week"
    "no_geotagged_photos"
    "places_map"
    "all"
    "photos"
    "videos"
    "favorites"
    "group_by_date"
    "compare_photos"
)

declare -A TRANSLATIONS

TRANSLATIONS[en]="Other|Today|Yesterday|Last 7 Days|No geotagged photos found in this folder.|Places|All|Photos|Videos|Favorites|Group by Date|Compare Photos"
TRANSLATIONS[de]="Sonstige|Heute|Gestern|Letzte 7 Tage|Keine Fotos mit Standortdaten in diesem Ordner gefunden.|Orte|Alle|Fotos|Videos|Favoriten|Nach Datum gruppieren|Fotos vergleichen"
TRANSLATIONS[es]="Otros|Hoy|Ayer|Últimos 7 días|No se encontraron fotos con ubicación en esta carpeta.|Lugares|Todo|Fotos|Videos|Favoritos|Agrupar por fecha|Comparar fotos"
TRANSLATIONS[fr]="Autres|Aujourd'hui|Hier|7 derniers jours|Aucune photo géolocalisée trouvée dans ce dossier.|Lieux|Tout|Photos|Vidéos|Favoris|Grouper par date|Comparer les photos"
TRANSLATIONS[it]="Altro|Oggi|Ieri|Ultimi 7 giorni|Nessuna foto con posizione trovata in questa cartella.|Luoghi|Tutto|Foto|Video|Preferiti|Raggruppa per data|Confronta foto"
TRANSLATIONS[pt]="Outros|Hoje|Ontem|Últimos 7 dias|Nenhuma foto com localização encontrada nesta pasta.|Locais|Tudo|Fotos|Vídeos|Favoritos|Agrupar por data|Comparar fotos"
TRANSLATIONS[ru]="Другое|Сегодня|Вчера|Последние 7 дней|В этой папке не найдено фотографий с геотегами.|Места|Все|Фото|Видео|Избранное|Группировать по дате|Сравнить фото"
TRANSLATIONS[tr]="Diğer|Bugün|Dün|Son 7 Gün|Bu klasörde konum bilgili fotoğraf bulunamadı.|Yerler|Tümü|Fotoğraflar|Videolar|Favoriler|Tarihe göre grupla|Fotoğrafları karşılaştır"
TRANSLATIONS[zh-cn]="其他|今天|昨天|最近 7 天|此文件夹中未找到包含位置信息的照片。|地点|全部|照片|视频|收藏|按日期分组|对比照片"
TRANSLATIONS[ja]="その他|今日|昨日|過去7日間|このフォルダに位置情 付きの写真が見つかりませんでした。|撮影地|すべて|写真|動画|お気に入り|日付でグループ化|写真を比較"
TRANSLATIONS[ko]="기타|오늘|어 |최근 7일|이 폴더에서 위치  보가 있는 사진을 찾을 수 없습니다.|장소| 체|사진|동영상|즐겨찾기| 짜별 그룹화|사진 비교"
TRANSLATIONS[ar]="أخرى|اليوم|أمس|آخر 7 أيام|لم يتم العثور على صور تحتوي على موقع جغرافي في هذا المجلد.|الأماكن|الكل|الصور|الفيديوهات|المفضلة|تجميع حسب التاريخ|مقارنة الصور"
TRANSLATIONS[fa]="سایر|امروز|دیروز|۷ روز گذشته|هیچ عکسی با موقعیت مکانی در این پوشه یافت نشد.|مکان ها|همه|عکس ها|ویدیوها|علاقه مندی ها|گروه بندی بر اساس تاریخ|مقایسه عکس ها"
TRANSLATIONS[hi]="अन्य|आज|कल|पिछले 7 दिन|इस फ़ोल्डर में लोकेशन वाली कोई फ़ोटो नहीं मिली।|स्थान|सभी|फ़ोटो|वीडियो|पसंदीदा|तारीख के अनुसार समूहित करें|फ़ोटो की तुलना करें"
TRANSLATIONS[vi]="Khác|Hôm nay|Hôm qua|7 ng y qua|Không tìm thấy ảnh có vị trí trong thư mục n y.|Địa điểm|Tất cả|Ảnh|Video|Yêu thích|Nhóm theo ng y|So sánh ảnh"
TRANSLATIONS[uk]="Інше|Сьогодні|Вчора|Останні 7 днів|У цій папці не знайдено фотографій із геотегами.|Місця|Усі|Фото|Відео|Обране|Групувати за датою|Порівняти фото"
TRANSLATIONS[bar]="Andere|Heit|Gestern|Letzte 7 Dog|In dem Ordner san koane Buidl mit Standortdatn gfundn worn.|Orte|Olle|Buidl|Videos|Favoritn|Nach Datum gruppiern|Buidl vagleicha"
TRANSLATIONS[hes]="Annere|Heut|Gestern|Letzte 7 Tach|In dem Ordner sinn kaan Fotos mit Standortdate gefunne worn.|Orte|Alle|Fotos|Videos|Favorite|Nach Datum gruppiere|Fotos vergleiche"
TRANSLATIONS[lb]="Anerer|Haut|Gëschter|Lescht 7 Deeg|Keng Fotoe mat Standortdaten an dësem Dossier fonnt.|Plazen|All|Fotoen|Videoen|Favoritten|Nom Datum gruppéieren|Fotoe vergläichen"
TRANSLATIONS[pcm]="Oda ones|Today|Yesterday|Last 7 Days|No photo with location data dey inside dis folder.|Places|All|Photos|Videos|Favorites|Group by Date|Compare Photos"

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
    if grep -qE $'\xC2\xA0|\xA0|\xE2\x80[\x80-\x8F]|\xEF\xBB\xBF' "$0" 2>/dev/null; then
        echo " ️ Invisible/rogue space characters detected in the script."
        echo "🔧 Initiating self-repair..."
        
        # Perl is used for safe, cross-platform in-place replacement (macOS/Linux)
        # 1. Replace NBSP and typographic spaces with standard spaces
        # 2. Strip zero-width formatting characters and Byte Order Mark (BOM)
        perl -pi -e 's/\xC2\xA0/ /g; s/\xA0/ /g; s/\xE2\x80[\x80-\x8A]/ /g; s/\xE2\x80[\x8B-\x8F]//g; s/\xEF\xBB\xBF//g' "$0"
       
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