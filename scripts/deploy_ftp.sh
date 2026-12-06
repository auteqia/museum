#!/usr/bin/env bash
# Envoie le jeu sur la 3DS par FTP (ftpd lancé sur la console).
#
# Ce que fait le script, dans l'ordre :
#   1. Prépare les textures (lance build_textures.sh : .t3x + découpage des
#      images trop grandes).
#   2. Trouve la 3DS : IP passée en argument, sinon la dernière IP qui a
#      marché (fichier .3ds_ip), sinon cherche toute seule sur le réseau
#      local une machine avec le port FTP ouvert.
#   3. N'envoie QUE les fichiers modifiés depuis le dernier envoi réussi
#      (mémorisés dans .deploy_manifest), avec 3 essais par fichier. Un
#      fichier qui a échoué sera renvoyé au prochain lancement.
#   4. N'envoie que ce dont le jeu a besoin : code Lua, cartes exportées,
#      et les images de tilesets réellement utilisées par ces cartes.
#
# Usage : ./scripts/deploy_ftp.sh [--all] [ip] [port] [dossier_distant]
#   --all           renvoie tout, même ce qui n'a pas changé
#   ip              défaut : dernière IP connue, sinon recherche auto
#   port            défaut : 5000 (port par défaut de ftpd)
#   dossier_distant défaut : /3ds/lovepotion/game
#
# Exemple : ./scripts/deploy_ftp.sh
#           ./scripts/deploy_ftp.sh --all 192.168.100.73

set -euo pipefail

GAME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$GAME_DIR"
source scripts/tileset_images.sh

FORCE_ALL=0
if [ "${1:-}" = "--all" ]; then
    FORCE_ALL=1
    shift
fi

IP_CACHE=".3ds_ip"
MANIFEST=".deploy_manifest"
HOST="${1:-}"
PORT="${2:-5000}"
REMOTE_BASE="${3:-/3ds/lovepotion/game}"
REMOTE_BASE="${REMOTE_BASE%/}"

CURL_OPTS=(-sS --connect-timeout 5 --max-time 120 --ftp-skip-pasv-ip --disable-epsv)

# ------------------------------------------------------------------
# 1. Textures
# ------------------------------------------------------------------
echo "== Preparation des textures =="
./scripts/build_textures.sh | tail -1
echo ""

# ------------------------------------------------------------------
# 2. Trouver la 3DS
# ------------------------------------------------------------------
ftp_alive() {
    curl "${CURL_OPTS[@]}" --connect-timeout 3 --max-time 6 -l "ftp://$1:${PORT}/" >/dev/null 2>&1
}

find_3ds_on_network() {
    local my_ip prefix i
    my_ip="$(ipconfig getifaddr en0 2>/dev/null || true)"
    [ -n "$my_ip" ] || my_ip="$(ipconfig getifaddr en1 2>/dev/null || true)"
    [ -n "$my_ip" ] || return 1
    prefix="${my_ip%.*}"
    echo "Recherche de la 3DS sur ${prefix}.0/24 (port ${PORT})..." >&2
    # Plusieurs appareils peuvent avoir le port 5000 ouvert (le Mac lui-même
    # pour AirPlay, certaines box...) : on vérifie que c'est bien du FTP.
    # nc peut bloquer longtemps sur une adresse inexistante : on lance tous
    # les tests en parallèle et on coupe ceux qui traînent après 3 s.
    local found pids="" candidate
    found="$(mktemp)"
    for i in $(seq 1 254); do
        [ "${prefix}.${i}" = "$my_ip" ] && continue
        ( nc -z -G 1 "${prefix}.${i}" "$PORT" >/dev/null 2>&1 && echo "${prefix}.${i}" >> "$found" ) &
        pids="$pids $!"
    done
    sleep 3
    kill $pids 2>/dev/null || true
    wait 2>/dev/null || true
    for candidate in $(cat "$found"); do
        if ftp_alive "$candidate"; then
            rm -f "$found"
            echo "$candidate"
            return 0
        fi
    done
    rm -f "$found"
    return 1
}

if [ -z "$HOST" ] && [ -f "$IP_CACHE" ]; then
    cached="$(cat "$IP_CACHE")"
    if ftp_alive "$cached"; then
        HOST="$cached"
    fi
fi
if [ -z "$HOST" ]; then
    HOST="$(find_3ds_on_network || true)"
fi
if [ -z "$HOST" ] || ! ftp_alive "$HOST"; then
    echo "3DS introuvable${HOST:+ ($HOST:$PORT)}." >&2
    echo "Verifie : 3DS allumee, Wi-Fi actif, ftpd lance (il affiche son IP et son port)," >&2
    echo "et que le Mac est sur le meme reseau. Tu peux aussi donner l'IP : $0 <ip>" >&2
    exit 1
fi
echo "$HOST" > "$IP_CACHE"

FTP_BASE="ftp://${HOST}:${PORT}"
echo "Cible : ${FTP_BASE}${REMOTE_BASE}"
echo ""

# ------------------------------------------------------------------
# 3. Liste des fichiers à envoyer
# ------------------------------------------------------------------
list_game_files() {
    echo "main.lua"
    echo "conf.lua"
    find states libs assets/lua -type f -name "*.lua" | sort
    [ -d assets/sfx ] && find assets/sfx -type f \( -name "*.ogg" -o -name "*.wav" \) | sort
    [ -d assets/music ] && find assets/music -type f \( -name "*.ogg" -o -name "*.wav" \) | sort
    local png part
    while IFS= read -r png; do
        if [ -f "$png" ] && is_oversized "$png"; then
            while IFS= read -r part; do
                echo "$part"
                echo "${part%.png}.t3x"
            done < <(list_parts "$png")
        else
            echo "$png"
            echo "${png%.png}.t3x"
        fi
    done < <(list_runtime_images)
}

file_hash() {
    md5 -q "$1"
}

# Le manifeste contient une ligne "<md5> <chemin>" par fichier envoyé
# avec succès.
touch "$MANIFEST"
already_sent() {
    [ "$FORCE_ALL" -eq 0 ] && grep -qxF "$(file_hash "$1") $1" "$MANIFEST"
}

record_sent() {
    local tmp
    tmp="$(mktemp)"
    awk -v p="$1" 'substr($0, index($0, " ") + 1) != p' "$MANIFEST" > "$tmp"
    echo "$(file_hash "$1") $1" >> "$tmp"
    mv "$tmp" "$MANIFEST"
}

# ------------------------------------------------------------------
# 4. Envoi
# ------------------------------------------------------------------
uploaded=0
unchanged=0
failed=0
missing=0

upload_file() {
    local local_path="$1"
    if [ ! -f "$local_path" ]; then
        echo "  MANQUANT : $local_path"
        missing=$((missing + 1))
        return
    fi
    if already_sent "$local_path"; then
        unchanged=$((unchanged + 1))
        return
    fi

    local remote_url="${FTP_BASE}${REMOTE_BASE}/${local_path// /%20}"
    local attempt curl_error=""
    echo "-> ${local_path}"
    for attempt in 1 2 3; do
        if curl_error="$(curl "${CURL_OPTS[@]}" --ftp-create-dirs -T "$local_path" "$remote_url" 2>&1 >/dev/null)"; then
            record_sent "$local_path"
            uploaded=$((uploaded + 1))
            return
        fi
        sleep 1
    done
    echo "  ECHEC apres 3 essais : ${local_path} -- ${curl_error}" >&2
    failed=$((failed + 1))
}

while IFS= read -r f; do
    [ -n "$f" ] && upload_file "$f"
done < <(list_game_files)

echo ""
echo "Termine : ${uploaded} envoye(s), ${unchanged} inchange(s), ${failed} echec(s), ${missing} manquant(s)."
if [ "$failed" -gt 0 ]; then
    echo "Relance le script : seuls les fichiers en echec seront renvoyes." >&2
    exit 1
fi
if [ "$missing" -gt 0 ]; then
    exit 1
fi
