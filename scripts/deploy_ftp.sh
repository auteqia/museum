#!/usr/bin/env bash
# Envoie vers la 3DS (par FTP) uniquement ce dont le jeu a besoin pour
# tourner : le code Lua, les cartes, et les tilesets reellement references
# (pas tout le pack d'assets source, qui contient des milliers de fichiers
# inutilises).
#
# Usage : ./scripts/deploy_ftp.sh [ip] [port] [dossier_distant]
#   ip              defaut : 192.168.100.73
#   port            defaut : 5000
#   dossier_distant defaut : /3ds/lovepotion/game
#                    (a adapter si ton serveur FTP ne mappe pas la racine
#                    de la carte SD sur "/")
#
# Exemple : ./scripts/deploy_ftp.sh 192.168.100.73 5000 /3ds/lovepotion/game

set -euo pipefail

HOST="${1:-192.168.100.73}"
PORT="${2:-5000}"
REMOTE_BASE="${3:-/3ds/lovepotion/game}"
# Retire un "/" final eventuel pour eviter les doubles slash dans les URLs
REMOTE_BASE="${REMOTE_BASE%/}"

GAME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$GAME_DIR"

FTP_BASE="ftp://${HOST}:${PORT}"

uploaded=0
failed=0

# Resout un chemin relatif (ex: "../tileset/foo.png" depuis "assets/maps")
# en chemin normalise, en pur bash.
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

upload_file() {
    local local_path="$1"
    if [ ! -f "$local_path" ]; then
        echo "  (absent, ignore) $local_path"
        return
    fi
    local remote_path="${REMOTE_BASE}/${local_path}"
    echo "-> ${local_path}"
    local curl_error
    if curl_error="$(curl -sS --connect-timeout 5 --ftp-create-dirs --ftp-skip-pasv-ip --disable-epsv -T "$local_path" "${FTP_BASE}${remote_path}" 2>&1 >/dev/null)"; then
        uploaded=$((uploaded + 1))
    else
        echo "  ECHEC : ${local_path} -- ${curl_error}" >&2
        failed=$((failed + 1))
    fi
}

echo "Cible : ${FTP_BASE}${REMOTE_BASE}"
echo ""

# 1. Code du jeu
upload_file "main.lua"
upload_file "conf.lua"

while IFS= read -r f; do upload_file "$f"; done < <(find states -type f -name "*.lua" | sort)
while IFS= read -r f; do upload_file "$f"; done < <(find libs -type f -name "*.lua" | sort)
while IFS= read -r f; do upload_file "$f"; done < <(find assets/lua -type f -name "*.lua" | sort)
while IFS= read -r f; do upload_file "$f"; done < <(find assets/maps -type f -name "*.tmx" | sort)

# 2. Uniquement les images de tileset reellement referencees dans les .tmx
#    (png + t3x correspondant), pas tout le pack source.
for tmx in assets/maps/*.tmx; do
    [ -f "$tmx" ] || continue
    tmx_dir="$(dirname "$tmx")"
    while IFS= read -r rel_path; do
        [ -n "$rel_path" ] || continue
        png_path="$(resolve_path "$tmx_dir" "$rel_path")"
        upload_file "$png_path"
        t3x_path="${png_path%.png}.t3x"
        upload_file "$t3x_path"
    done < <(grep -o 'source="[^"]*\.png"' "$tmx" | sed -E 's/^source="//; s/"$//')
done

echo ""
echo "Termine : ${uploaded} fichier(s) envoye(s), ${failed} echec(s)."
if [ "$failed" -gt 0 ]; then
    exit 1
fi
