# Fonctions partagées par build_textures.sh et deploy_ftp.sh (à "sourcer",
# pas à lancer directement). Compatible bash 3.2 (celui de macOS).

MAX_TEXTURE_SIZE=1024

# Résout un chemin relatif (ex: "../tileset/foo.png" depuis "assets/maps")
# en chemin normalisé.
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

# Images réellement chargées par le jeu : celles des cartes exportées en Lua
# (assets/lua/*.lua). Une par ligne, dédoublonnées.
list_runtime_images() {
    local f rel
    for f in assets/lua/*.lua; do
        [ -f "$f" ] || continue
        grep -E '^[[:space:]]*image = "' "$f" | sed -E 's/^[[:space:]]*image = "(.*)",?[[:space:]]*$/\1/' |
        while IFS= read -r rel; do
            resolve_path "assets/lua" "$rel"
        done
    done | sort -u
}

# Toutes les images de tilesets connues : cartes exportées + .tmx + .tsx
# (pour préparer les textures avant même d'exporter une carte).
list_all_images() {
    {
        list_runtime_images
        local f rel dir
        for f in assets/maps/*.tmx assets/maps/*.tsx assets/tileset/*.tsx; do
            [ -f "$f" ] || continue
            dir="$(dirname "$f")"
            grep -o 'source="[^"]*\.png"' "$f" | sed -E 's/^source="//; s/"$//' |
            while IFS= read -r rel; do
                resolve_path "$dir" "$rel"
            done
        done
    } | sort -u
}

# Vrai si l'image dépasse la taille max d'une texture 3DS.
is_oversized() {
    local w h
    w="$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/ {print $2}')"
    h="$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight/ {print $2}')"
    [ -n "$w" ] && [ -n "$h" ] && { [ "$w" -gt "$MAX_TEXTURE_SIZE" ] || [ "$h" -gt "$MAX_TEXTURE_SIZE" ]; }
}

# Morceaux déjà découpés d'une image trop grande (voir split_texture.swift).
list_parts() {
    local base="${1%.png}" part
    for part in "${base}"_part_*_*.png; do
        [ -f "$part" ] && echo "$part"
    done
    return 0
}
