#!/usr/bin/env bash
# Convertit en .t3x toutes les images PNG utilisées par les tilesets de
# assets/maps/*.tmx qui n'ont pas encore de .t3x à jour.
#
# Pourquoi : sur la vraie 3DS, love.graphics.newImage() a besoin d'un .t3x
# (pas juste le .png) à côté de l'image. Sans ce script, il faut lancer
# tex3ds à la main sur chaque nouvelle image ajoutée dans Tiled - ce qui a
# déjà causé plusieurs "le fichier .t3x n'existe pas" au fil du projet.
#
# Usage : ./scripts/build_textures.sh
#   (relance-le à chaque fois que tu ajoutes/changes une image de tileset)

set -euo pipefail

TEX3DS="${TEX3DS:-/opt/devkitpro/tools/bin/tex3ds}"
GAME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$GAME_DIR"

if [ ! -x "$TEX3DS" ]; then
    echo "tex3ds introuvable (cherché dans $TEX3DS)." >&2
    echo "Installe devkitPro/tex3ds, ou passe le chemin via TEX3DS=..." >&2
    exit 1
fi

# Résout un chemin relatif (ex: "../tileset/foo.png" depuis "assets/maps")
# en chemin normalisé, en pur bash (pas de dépendance à python3).
resolve_path() {
    local base="$1" rel="$2"
    local combined="$base/$rel"
    local -a parts=()
    local count=0
    local IFS='/'
    local -a segments
    read -ra segments <<< "$combined"
    for seg in "${segments[@]}"; do
        if [ "$seg" = "." ] || [ -z "$seg" ]; then
            continue
        elif [ "$seg" = ".." ]; then
            if [ "$count" -gt 0 ]; then
                unset "parts[$((count - 1))]"
                count=$((count - 1))
            fi
        else
            parts[$count]="$seg"
            count=$((count + 1))
        fi
    done
    (IFS=/; echo "${parts[*]}")
}

converted=0
skipped=0
failed=0

for tmx in assets/maps/*.tmx; do
    [ -f "$tmx" ] || continue
    tmx_dir="$(dirname "$tmx")"

    # Extrait chaque source="..." de tileset référencée dans le .tmx
    while IFS= read -r rel_path; do
        [ -n "$rel_path" ] || continue

        png_path="$(resolve_path "$tmx_dir" "$rel_path")"

        if [ ! -f "$png_path" ]; then
            echo "MANQUANT (png introuvable) : $png_path"
            failed=$((failed + 1))
            continue
        fi

        t3x_path="${png_path%.png}.t3x"

        if [ -f "$t3x_path" ] && [ "$t3x_path" -nt "$png_path" ]; then
            skipped=$((skipped + 1))
            continue
        fi

        echo "Conversion : $png_path"
        if "$TEX3DS" "$png_path" -o "$t3x_path" >/dev/null 2>&1; then
            converted=$((converted + 1))
        else
            echo "  ECHEC (probablement trop grand pour la 3DS, max 1024x1024) : $png_path" >&2
            failed=$((failed + 1))
        fi
    done < <(grep -o 'source="[^"]*\.png"' "$tmx" | sed -E 's/^source="//; s/"$//')
done

echo ""
echo "Termine : $converted converti(s), $skipped deja a jour, $failed echec(s)."
if [ "$failed" -gt 0 ]; then
    exit 1
fi
