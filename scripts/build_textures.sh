#!/usr/bin/env bash
# Prépare toutes les images de tilesets pour la 3DS :
#   - convertit chaque PNG en .t3x (format exigé par la 3DS) s'il n'est pas
#     déjà à jour ;
#   - découpe automatiquement les images trop grandes (> 1024 px) en
#     morceaux <nom>_part_<ligne>_<colonne>.png, chacun converti en .t3x.
#     Le jeu (states/room.lua) recolle les morceaux tout seul : rien à
#     changer dans Tiled.
#
# Images prises en compte : cartes exportées en Lua (assets/lua), .tmx et
# .tsx (assets/maps, assets/tileset).
#
# Usage : ./scripts/build_textures.sh
#   (deploy_ftp.sh le lance automatiquement avant chaque envoi)

set -euo pipefail

TEX3DS="${TEX3DS:-/opt/devkitpro/tools/bin/tex3ds}"
GAME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$GAME_DIR"
source scripts/tileset_images.sh

if [ ! -x "$TEX3DS" ]; then
    echo "tex3ds introuvable (cherché dans $TEX3DS)." >&2
    echo "Installe devkitPro/tex3ds, ou passe le chemin via TEX3DS=..." >&2
    exit 1
fi

converted=0
skipped=0
split=0
failed=0

convert_one() {
    local png="$1"
    local t3x="${png%.png}.t3x"
    if [ -f "$t3x" ] && [ "$t3x" -nt "$png" ]; then
        skipped=$((skipped + 1))
        return
    fi
    echo "Conversion : $png"
    if "$TEX3DS" "$png" -o "$t3x" >/dev/null 2>&1; then
        converted=$((converted + 1))
    else
        echo "  ECHEC tex3ds : $png" >&2
        failed=$((failed + 1))
    fi
}

while IFS= read -r png; do
    [ -n "$png" ] || continue
    if [ ! -f "$png" ]; then
        echo "MANQUANT (png introuvable) : $png"
        failed=$((failed + 1))
        continue
    fi

    if is_oversized "$png"; then
        # Redécoupe si les morceaux n'existent pas ou sont plus vieux que
        # l'image d'origine.
        first_part="$(list_parts "$png" | head -1)"
        if [ -z "$first_part" ] || [ "$png" -nt "$first_part" ]; then
            echo "Decoupage (trop grand pour la 3DS) : $png"
            list_parts "$png" | while IFS= read -r old; do rm -f "$old" "${old%.png}.t3x"; done
            if swift scripts/split_texture.swift "$png" "$MAX_TEXTURE_SIZE" >/dev/null; then
                split=$((split + 1))
            else
                echo "  ECHEC decoupage : $png" >&2
                failed=$((failed + 1))
                continue
            fi
        fi
        while IFS= read -r part; do
            convert_one "$part"
        done < <(list_parts "$png")
    else
        convert_one "$png"
    fi
done < <(list_all_images)

echo ""
echo "Termine : $converted converti(s), $split decoupe(s), $skipped deja a jour, $failed echec(s)."
if [ "$failed" -gt 0 ]; then
    exit 1
fi
