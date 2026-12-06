-- ==========================================
-- VARIABLES GLOBALES DU JEU
-- ==========================================
player = { x = 0, y = 0, speed = 200 }
touch_x, touch_y = 0, 0
is_touching = false
is_3ds = false

-- Zoom de la caméra sur l'écran du haut :
--   1   = vue rapprochée (tuiles 16px affichées en 32px)
--   0.5 = vue large (tuiles à leur taille d'origine, 4x plus de carte visible)
-- Bouton Y (3DS) / touche Z (PC) pour passer d'un niveau à l'autre.
ZOOM_LEVELS = { 0.5, 1 }
camera_zoom_index = 1
camera_zoom = ZOOM_LEVELS[camera_zoom_index]

function cycle_camera_zoom()
    camera_zoom_index = (camera_zoom_index % #ZOOM_LEVELS) + 1
    camera_zoom = ZOOM_LEVELS[camera_zoom_index]
end

-- Système d'Inventaire
inventory = { "Billet d'entree" }

-- Objets déjà ramassés (clé = "scene_item_<id>"), pour ne pas les faire réapparaître
collected_items = {}

-- Système de progression (Lore, dialogues, quêtes)
game_flags = {
    has_talked_to_guide = false,
    museum_door_unlocked = true,
    boss_defeated = false
}

-- État actuel de la scène
current_scene_name = nil
current_state = nil

-- ==========================================
-- FONCTIONS DU MOTEUR (SCÈNES)
-- ==========================================
function change_scene(scene_name, spawn_x, spawn_y)
    -- Libère d'abord la salle qu'on quitte (textures, carte), pour ne pas
    -- avoir deux salles en mémoire en même temps sur la 3DS.
    if current_state and current_state.unload then
        current_state.unload()
    end

    current_scene_name = scene_name
    local new_state = require("states." .. scene_name)

    if new_state.load then
        new_state.load()
    end
    
    if spawn_x and spawn_y then
        player.x = spawn_x
        player.y = spawn_y
    end
    
    current_state = new_state
end

-- ==========================================
-- SONS (mécanique générique, réutilisable partout)
-- ==========================================
-- >>> POUR AJOUTER/CHANGER UN SON <<<
--   1. Mets le fichier .ogg ou .wav dans assets/sfx/ (bruitages courts) ou
--      assets/music/ (musique de fond, généralement plus long). OGG/WAV
--      seulement - le support MP3 est peu fiable sur les portages LÖVE
--      minimalistes comme LÖVEPotion.
--   2. Ajoute une ligne dans sound_registry (bruitage) ou music_registry
--      (musique) ci-dessous : la clé est le nom utilisé dans le code
--      (play_sound("pickup")), la valeur le chemin du fichier.
--   3. C'est tout. play_sound("pickup")/play_music("main") jouera le
--      fichier dès qu'il existera. Tant qu'il n'existe pas (ou si le
--      module audio n'est pas disponible sur cette version de
--      LÖVEPotion), l'appel ne fait rien et ne plante jamais - pratique
--      pour câbler tous les déclencheurs de sons AVANT d'avoir les
--      vrais fichiers.
sound_registry = {
    pickup = "assets/sfx/pickup.ogg",
    fishing_cast = "assets/sfx/fishing_cast.ogg",
    fishing_bite = "assets/sfx/fishing_bite.ogg",
    fishing_catch = "assets/sfx/fishing_catch.ogg",
    dialog_open = "assets/sfx/dialog_open.ogg",
    dialog_close = "assets/sfx/dialog_close.ogg",
    puzzle_key = "assets/sfx/puzzle_key.ogg",
    puzzle_complete = "assets/sfx/puzzle_complete.ogg",
}

music_registry = {
    main = "assets/music/main_theme.ogg",
}

-- Sources déjà chargées, en cache : [clé] = Source, ou false si le fichier
-- n'existe pas (ou a échoué à charger), pour ne réessayer qu'une fois.
local sound_cache = {}

-- Joue un bruitage une fois (voir sound_registry ci-dessus pour en
-- ajouter). Silencieux et sans erreur si le fichier n'existe pas encore
-- ou si love.audio n'est pas disponible.
function play_sound(key)
    if not love.audio then return end
    local path = sound_registry[key]
    if not path then return end

    if sound_cache[key] == nil then
        if love.filesystem.getInfo(path) then
            local ok, source = pcall(love.audio.newSource, path, "static")
            sound_cache[key] = ok and source or false
        else
            sound_cache[key] = false
        end
    end

    local source = sound_cache[key]
    if source then
        -- On clone la source pour pouvoir rejouer le même son plusieurs
        -- fois d'affilée sans couper la lecture précédente (utile par
        -- exemple quand on tape des lettres rapidement).
        source:clone():play()
    end
end

-- Musique de fond actuellement en cours (une seule à la fois).
local current_music_source = nil
local current_music_key = nil

-- Lance la musique de fond `key` en boucle (voir music_registry). Ne fait
-- rien si elle est déjà en train de jouer. Silencieux si le fichier
-- n'existe pas encore ou si love.audio n'est pas disponible.
function play_music(key)
    if not love.audio then return end
    if current_music_key == key and current_music_source and current_music_source:isPlaying() then
        return
    end

    local path = music_registry[key]
    if not path or not love.filesystem.getInfo(path) then return end

    if current_music_source then
        current_music_source:stop()
    end

    local ok, source = pcall(love.audio.newSource, path, "stream")
    if ok then
        source:setLooping(true)
        source:play()
        current_music_source = source
        current_music_key = key
    end
end

function stop_music()
    if current_music_source then
        current_music_source:stop()
    end
    current_music_source = nil
    current_music_key = nil
end

-- ==========================================
-- OBJETS À RAMASSER (mécanique générique, réutilisable dans toutes les salles)
-- ==========================================
-- >>> POUR AJOUTER UN NOUVEL OBJET RAMASSABLE (ex: un poisson, une clé...) <<<
--   1. Dans Tiled, sur le calque "Collisions" de la carte, donne un nom à
--      l'objet (ex: "cle_rouillee"). Ce nom sert uniquement d'identifiant
--      technique, pas besoin d'accents ni d'espaces.
--   2. Ajoute une ligne ci-dessous : ["cle_rouillee"] = "Clé rouillée".
--      La valeur est le texte qui apparaîtra dans l'inventaire.
--   3. C'est tout ! Aucune autre modification de code n'est nécessaire :
--      la détection de proximité et la touche A fonctionnent automatiquement
--      pour n'importe quelle salle qui appelle handle_collisions().
pickup_registry = {
    canneapeche = "Canne a peche",
}

-- Distance (en pixels, à l'échelle x2 déjà appliquée) au-delà de la boîte de
-- l'objet à partir de laquelle on considère que le joueur est "à portée"
-- pour ramasser avec la touche A.
local PICKUP_RANGE = 16

-- Objet ramassable actuellement à portée du joueur (mis à jour à chaque
-- frame par handle_collisions). Contient { key = ..., label = ... } ou nil
-- si aucun objet n'est à portée. Utilisé par le prompt à l'écran et par
-- try_pickup_interact().
nearby_pickup = nil

-- Vrai si le joueur est à portée d'un point de pêche (objet nommé
-- "phishing" sur le calque "Collisions"), mis à jour par handle_collisions.
-- Contrairement aux objets de pickup_registry, un point de pêche n'est pas
-- solide (on peut se tenir dessus) et n'est jamais "consommé".
nearby_fishing_spot = false

-- Objet "à dialogue" (panneau, PNJ...) actuellement à portée, mis à jour
-- par handle_collisions. Contient { name = ..., text = ... } ou nil.
-- Voir dialog_registry plus bas.
nearby_dialog_spot = nil

-- Vrai si l'inventaire contient déjà cet objet
function has_item(item_name)
    for _, existing in ipairs(inventory) do
        if existing == item_name then return true end
    end
    return false
end

-- Ajoute un objet à l'inventaire (sans doublon)
function add_item(item_name)
    if has_item(item_name) then return end
    table.insert(inventory, item_name)
    print("Objet récupéré : " .. item_name)
end

-- Ramasse l'objet actuellement pointé par `nearby_pickup`, s'il y en a un.
-- Appelé quand le joueur appuie sur A (voir love.gamepadpressed /
-- love.keypressed plus bas). Un objet ramassé est mémorisé dans
-- collected_items et ne réapparaît plus (même après un changement de salle
-- ou un rechargement de partie), et ne bloque plus le déplacement.
function try_pickup_interact()
    if nearby_pickup then
        collected_items[nearby_pickup.key] = true
        add_item(nearby_pickup.label)
        nearby_pickup = nil
        play_sound("pickup")
    end
end

-- À appeler depuis state.update() de CHAQUE salle, avec la position du
-- joueur après déplacement (p_x, p_y, p_w, p_h = boîte du joueur).
-- Parcourt le calque d'objets "Collisions" de la carte et gère en une seule
-- passe :
--   - Le blocage de déplacement contre tous les objets solides (murs,
--     meubles...)
--   - La détection de proximité avec un objet ramassable connu de
--     pickup_registry, pour mettre à jour `nearby_pickup`
--   - La détection de proximité avec un point de pêche (objet nommé
--     "phishing"), pour mettre à jour `nearby_fishing_spot`
--   - La détection de proximité avec un panneau/PNJ connu de
--     dialog_registry, pour mettre à jour `nearby_dialog_spot`
--   - La détection de proximité avec un mini-jeu connu de puzzle_registry
--     (ex: "motfleches"), pour mettre à jour `nearby_puzzle_spot`
--   - La détection de proximité avec un transport vers une autre salle
--     connu de transport_registry, pour mettre à jour `nearby_transport_spot`
-- Retourne true si le joueur est bloqué par une collision (à utiliser pour
-- annuler son déplacement).
function handle_collisions(mapData, p_x, p_y, p_w, p_h)
    local is_colliding = false
    nearby_pickup = nil
    nearby_fishing_spot = false
    nearby_dialog_spot = nil
    nearby_puzzle_spot = nil
    nearby_transport_spot = nil

    -- Les transports de LA SALLE ACTUELLE (voir transport_registry) :
    -- chaque salle a sa propre liste, ce qui permet de réutiliser le même
    -- nom d'objet (ex: "transport") dans plusieurs cartes sans conflit.
    local transports_here = transport_registry[current_scene_name] or {}

    for _, layer in ipairs(mapData.layers) do
        if layer.name == "Collisions" and layer.type == "objectgroup" then
            for _, obj in ipairs(layer.objects) do
                local item_label = pickup_registry[obj.name]
                local key = item_label and (current_scene_name .. "_item_" .. obj.id) or nil
                local already_collected = key ~= nil and collected_items[key]
                local is_fishing_spot = obj.name == "phishing"
                local dialog_text = dialog_registry[obj.name]
                local is_puzzle_spot = puzzle_registry[obj.name] ~= nil
                local is_transport_spot = transports_here[obj.name] ~= nil

                -- Un objet déjà ramassé disparaît complètement : il ne
                -- bloque plus le passage et ne peut plus être détecté.
                if not already_collected then
                    local m_x, m_y = obj.x * 2, obj.y * 2
                    local m_w, m_h = obj.width * 2, obj.height * 2

                    -- Un point de pêche n'est pas solide : on doit pouvoir
                    -- se tenir dessus pour lancer sa ligne. Tout le reste
                    -- (objets à ramasser, panneaux/PNJ, mini-jeux,
                    -- transports, obstacles) l'est.
                    if not is_fishing_spot then
                        if checkCollision(p_x, p_y, p_w, p_h, m_x, m_y, m_w, m_h) then
                            is_colliding = true
                        end
                    end

                    if item_label or is_fishing_spot or dialog_text or is_puzzle_spot or is_transport_spot then
                        local r_x, r_y = m_x - PICKUP_RANGE, m_y - PICKUP_RANGE
                        local r_w, r_h = m_w + PICKUP_RANGE * 2, m_h + PICKUP_RANGE * 2
                        if checkCollision(p_x, p_y, p_w, p_h, r_x, r_y, r_w, r_h) then
                            if item_label then
                                nearby_pickup = { key = key, label = item_label }
                            elseif is_fishing_spot then
                                nearby_fishing_spot = true
                            elseif dialog_text then
                                nearby_dialog_spot = { name = obj.name, text = dialog_text }
                            elseif is_puzzle_spot then
                                nearby_puzzle_spot = obj.name
                            else
                                nearby_transport_spot = obj.name
                            end
                        end
                    end
                end
            end
        end
    end

    return is_colliding
end

-- ==========================================
-- BOÎTE DE DIALOGUE (mini système générique de messages à l'écran)
-- ==========================================
-- Message actuellement affiché (ou nil). dialog_timer est soit un nombre de
-- secondes avant disparition automatique, soit nil pour un message qui
-- reste affiché tant qu'on ne le remplace/efface pas explicitement.
dialog_message = nil
dialog_timer = nil

-- Affiche un message à l'écran. `duration` (optionnel) : nombre de secondes
-- avant que le message ne disparaisse tout seul ; si omis, le message reste
-- affiché jusqu'au prochain show_dialog()/clear_dialog().
function show_dialog(text, duration)
    dialog_message = text
    dialog_timer = duration
end

function clear_dialog()
    dialog_message = nil
    dialog_timer = nil
end

-- À appeler depuis state.update(dt) de chaque salle.
function update_dialog(dt)
    if dialog_message and dialog_timer then
        dialog_timer = dialog_timer - dt
        if dialog_timer <= 0 then
            clear_dialog()
        end
    end
end

-- ==========================================
-- PANNEAUX / PNJ : DIALOGUES (mécanique générique, réutilisable partout)
-- ==========================================
-- >>> POUR AJOUTER UN NOUVEAU PANNEAU OU PNJ AVEC DIALOGUE <<<
--   1. Dans Tiled, sur le calque "Collisions" de la carte, donne un nom à
--      l'objet (ex: "panneau_histoire" ou "pnj_gardien").
--   2. Ajoute une ligne ci-dessous : ["panneau_histoire"] = "Le texte a afficher.".
--   3. C'est tout ! Approche-toi et appuie sur A (ou Espace) pour lire, et
--      encore une fois pour fermer. Ces objets restent solides (comme un
--      meuble ou un PNJ), contrairement aux objets de pickup_registry.
dialog_registry = {
    panneau = "Bienvenue au musee ! Suivez le chemin pour decouvrir les expositions.",
    pnj = "Salut, voyageur ! Il parait qu'on peut pecher juste a cote.",
}

-- Vrai tant qu'un dialogue de panneau/PNJ est affiché à l'écran : le
-- prochain appui sur A le referme au lieu d'en rouvrir un autre aussitôt.
dialog_awaiting_dismiss = false

-- Ouvre le dialogue du panneau/PNJ actuellement à portée (nearby_dialog_spot),
-- ou referme le dialogue en cours s'il y en a déjà un d'ouvert. Appelée par
-- on_action_button_pressed (voir plus bas).
function try_dialog_interact()
    if dialog_awaiting_dismiss then
        clear_dialog()
        dialog_awaiting_dismiss = false
        play_sound("dialog_close")
    elseif nearby_dialog_spot then
        show_dialog(nearby_dialog_spot.text)
        dialog_awaiting_dismiss = true
        play_sound("dialog_open")
    end
end

-- ==========================================
-- TRANSPORTS ENTRE SALLES (mécanique générique, réutilisable partout)
-- ==========================================
-- >>> POUR AJOUTER UN NOUVEAU TRANSPORT VERS UNE AUTRE SALLE <<<
--   1. Dans Tiled, sur le calque "Collisions" DE LA SALLE DE DÉPART, donne
--      un nom à l'objet (ex: "transport"). Le même nom peut être réutilisé
--      dans plusieurs cartes sans conflit : le registre est organisé par
--      salle de départ (voir ci-dessous), donc "transport" partout est
--      très bien.
--   2. Ajoute une entrée ci-dessous :
--        transport_registry["nom_de_la_salle_de_depart"] = {
--            nom_de_l_objet = {
--                scene = "nom_de_la_salle_d_arrivee",
--                spawn_x = ..., spawn_y = ...,  -- point d'arrivée (coordonnées réelles)
--                label = "Texte affiché (ex: Aller a la plage)",
--            },
--        }
--   3. C'est tout : approche-toi et appuie sur A pour y aller directement.
--      Ces objets restent solides (comme un panneau ou un PNJ).
transport_registry = {
    main = {
        transport = {
            scene = "plagecherbourg",
            spawn_x = -1978, spawn_y = -208,
            label = "Aller a la plage de Cherbourg",
        },
        transport_cimetierechisinau = {
            scene = "cimetierechisinau",
            spawn_x = 370, spawn_y = 430,
            label = "Aller au cimetiere de Chisinau",
        },
    },
    plagecherbourg = {
        transport = {
            scene = "main",
            spawn_x = -300, spawn_y = -432,
            label = "Retour a la zone principale",
        },
    },
    cimetierechisinau = {
        Transport = {
            scene = "main",
            spawn_x = -300, spawn_y = -432,
            label = "Retour a la zone principale",
        },
    },
}

-- Nom de l'objet de transport actuellement à portée (nearby_transport_spot
-- est mis à jour par handle_collisions), ou nil.
nearby_transport_spot = nil

-- Change de salle vers la destination du transport actuellement à portée.
-- Appelée par on_action_button_pressed (voir plus bas).
function try_transport_interact()
    if not nearby_transport_spot then return end
    local dest = transport_registry[current_scene_name] and transport_registry[current_scene_name][nearby_transport_spot]
    if not dest then return end
    change_scene(dest.scene, dest.spawn_x, dest.spawn_y)
end

-- ==========================================
-- SYSTÈME DE PÊCHE (mécanique générique, réutilisable dans toutes les salles)
-- ==========================================
-- >>> POUR AJOUTER UN NOUVEAU POISSON <<<
--   Ajoute simplement une ligne dans fish_list ci-dessous, avec son nom et
--   sa probabilité en %. La somme de toutes les probabilités doit faire 100.
fish_list = {
    { name = "Saumon",           chance = 8 },
    { name = "Poisson-globe",    chance = 2 },
    { name = "Truite",           chance = 15 },
    { name = "Carpe",            chance = 15 },
    { name = "Anguille",         chance = 10 },
    { name = "Maquereau",        chance = 15 },
    { name = "Thon",             chance = 5 },
    { name = "Sardine",          chance = 20 },
    { name = "Espadon",          chance = 3 },
    { name = "Vieille botte",    chance = 7 },
}

-- Tire un poisson au hasard en respectant les probabilités de fish_list.
local function roll_fish()
    local roll = math.random() * 100
    local cumulative = 0
    for _, fish in ipairs(fish_list) do
        cumulative = cumulative + fish.chance
        if roll <= cumulative then
            return fish.name
        end
    end
    return fish_list[#fish_list].name -- filet de sécurité (arrondis)
end

-- État de la partie de pêche en cours :
--   nil      -> pas en train de pêcher
--   "waiting" -> ligne à l'eau, on attend une durée aléatoire
--   "biting"  -> ça mord ! en attente d'appui sur A pour ramener
fishing_state = nil
fishing_timer = 0

-- Lance une partie de pêche. Appelée quand le joueur appuie sur A alors
-- qu'il est à portée d'un point de pêche (nearby_fishing_spot) et qu'il a
-- une canne à pêche dans son inventaire.
function start_fishing()
    if fishing_state ~= nil then return end
    if not has_item("Canne a peche") then
        show_dialog("Il vous faut une canne a peche !", 2)
        return
    end

    fishing_state = "waiting"
    fishing_timer = 4 + math.random() * 6 -- entre 4 et 10 secondes
    show_dialog("Vous lancez votre ligne a l'eau...", 2)
    play_sound("fishing_cast")
end

-- À appeler depuis state.update(dt) de chaque salle. Fait avancer le
-- minuteur de pêche et passe de "waiting" à "biting" une fois le délai
-- aléatoire écoulé, en affichant le message qui invite à ramener la ligne.
function update_fishing(dt)
    if fishing_state == "waiting" then
        fishing_timer = fishing_timer - dt
        if fishing_timer <= 0 then
            fishing_state = "biting"
            show_dialog("Ca mord ! Appuyez sur A pour ramener votre ligne !")
            play_sound("fishing_bite")
        end
    end
end

-- Ramène la ligne. Appelée quand le joueur appuie sur A pendant que
-- fishing_state == "biting". Tire un poisson au hasard (voir fish_list),
-- l'ajoute à l'inventaire, et termine la partie de pêche.
--
-- Note : contrairement à add_item() (utilisé pour les objets clés comme la
-- canne à pêche, qui ne doivent exister qu'en un seul exemplaire), les
-- poissons s'empilent : attraper deux fois un saumon doit donner deux
-- saumons dans l'inventaire, donc on les ajoute directement sans
-- déduplication.
function reel_in_fish()
    if fishing_state ~= "biting" then return end
    local fish_name = roll_fish()
    table.insert(inventory, fish_name)
    show_dialog("Vous avez attrape : " .. fish_name .. " !", 3)
    fishing_state = nil
    play_sound("fishing_catch")
end

-- ==========================================
-- MOTS FLÉCHÉS (mini-jeu générique, réutilisable dans toutes les salles)
-- ==========================================
-- >>> POUR AJOUTER/MODIFIER UNE GRILLE <<<
--   1. Dans Tiled, sur le calque "Collisions", donne un nom à l'objet
--      (ex: "motfleches"). Ce nom doit correspondre à une clé ci-dessous.
--   2. La grille est un tableau de lignes, chaque ligne un tableau de
--      cases (chaînes de caractères) :
--        "#"              -> case noire (décor)
--        ">Texte indice"  -> case-indice, flèche DROITE : le mot à
--                            trouver commence juste à droite et se lit
--                            horizontalement
--        "vTexte indice"  -> case-indice, flèche BAS : le mot à trouver
--                            commence juste en dessous et se lit
--                            verticalement
--        "X" (une lettre) -> case à remplir ; X est la bonne réponse
--   3. Toutes les lignes doivent avoir la même longueur (complète avec "#").
puzzle_registry = {
    motfleches = {
        title = "Mots fleches : la peche",
        grid = {
            { ">Poisson attrape a la canne", "S", "A", "U", "M", "O", "N" },
            { "#",                           "#", "#", "#", "#", "#", "#" },
            { "vObjet du pecheur",           "#", "#", "#", "#", "#", "#" },
            { "C",                           "#", "#", "#", "#", "#", "#" },
            { "A",                           "#", "#", "#", "#", "#", "#" },
            { "N",                           "#", "#", "#", "#", "#", "#" },
            { "N",                           "#", "#", "#", "#", "#", "#" },
            { "E",                           "#", "#", "#", "#", "#", "#" },
        },
    },
}

-- Détermine le type d'une case de grille à partir de sa représentation
-- texte (voir le format décrit ci-dessus). Retourne :
--   "blocked"                -> case noire
--   "clue", direction, texte -> case-indice ("right" ou "down")
--   "answer", nil, lettre    -> case à remplir, avec la bonne lettre
function classify_cell(raw)
    if raw == "#" then
        return "blocked"
    elseif raw:sub(1, 1) == ">" then
        return "clue", "right", raw:sub(2)
    elseif raw:sub(1, 1) == "v" then
        return "clue", "down", raw:sub(2)
    else
        return "answer", nil, raw
    end
end

-- Objet "mots fléchés" actuellement à portée (nom de l'objet, mis à jour
-- par handle_collisions), ou nil. Comme les panneaux/PNJ, ces objets
-- restent solides.
nearby_puzzle_spot = nil

-- État du mini-jeu en cours : nil (pas en train de jouer) ou la clé du
-- puzzle actif dans puzzle_registry.
puzzle_active = nil
puzzle_cursor = nil          -- { row = ..., col = ... } case sélectionnée
puzzle_player_letters = {}   -- lettres tapées par le joueur : [row][col]
puzzle_cell_dir = {}         -- sens du mot pour chaque case-réponse
puzzle_clue_list = {}        -- liste des indices affichés à côté de la grille
puzzle_word_starts = {}      -- { row, col } de la première case de chaque mot
puzzle_word_index = 1        -- index du mot actuel dans puzzle_word_starts
puzzle_complete_sound_played = false -- pour ne jouer le son de victoire qu'une fois

-- Repère, pour chaque case à remplir, dans quel sens se lit son mot (en
-- suivant la case-indice qui la précède), pour savoir où avancer le
-- curseur automatiquement après une lettre tapée. Repère aussi la
-- première case de chaque mot (voir puzzle_next_word/puzzle_prev_word) :
-- dans une grille de mots fléchés, deux mots ne se touchent pas forcément
-- (ex: SAUMON et CANNE ci-dessus), donc on ne peut pas toujours y aller en
-- déplaçant le curseur case par case - il faut pouvoir y sauter directement.
local function compute_puzzle_directions(def)
    local dirs = {}
    local starts = {}
    for r, row in ipairs(def.grid) do
        for c, raw in ipairs(row) do
            local kind, dir = classify_cell(raw)
            if kind == "clue" then
                local rr, cc = r, c
                local is_first_cell = true
                while true do
                    if dir == "right" then cc = cc + 1 else rr = rr + 1 end
                    local next_raw = def.grid[rr] and def.grid[rr][cc]
                    if not next_raw or classify_cell(next_raw) ~= "answer" then break end
                    dirs[rr] = dirs[rr] or {}
                    dirs[rr][cc] = dir
                    if is_first_cell then
                        table.insert(starts, { row = rr, col = cc })
                        is_first_cell = false
                    end
                end
            end
        end
    end
    return dirs, starts
end

-- Lance un mini-jeu de mots fléchés. Appelé quand le joueur appuie sur A
-- à portée d'un objet dont le nom correspond à une clé de puzzle_registry.
function start_puzzle(key)
    if puzzle_active ~= nil then return end
    local def = puzzle_registry[key]
    if not def then return end

    puzzle_active = key
    puzzle_player_letters = {}
    puzzle_clue_list = {}
    puzzle_cell_dir, puzzle_word_starts = compute_puzzle_directions(def)
    puzzle_word_index = 1
    puzzle_cursor = puzzle_word_starts[1]
    puzzle_complete_sound_played = false

    for r, row in ipairs(def.grid) do
        puzzle_player_letters[r] = {}
        for c, raw in ipairs(row) do
            local kind, dir, text = classify_cell(raw)
            if kind == "answer" then
                puzzle_player_letters[r][c] = ""
            elseif kind == "clue" then
                table.insert(puzzle_clue_list, { dir = dir, text = text })
            end
        end
    end
end

-- Quitte le mini-jeu en cours et revient à l'écran normal, sans valider
-- ni réinitialiser la grille (on pourra relancer le même puzzle plus tard,
-- ses cases à moitié remplies auront simplement disparu - comportement
-- volontairement simple pour cette première version).
function exit_puzzle()
    puzzle_active = nil
    puzzle_cursor = nil
    puzzle_player_letters = {}
    puzzle_clue_list = {}
    puzzle_word_starts = {}
end

-- Déplace le curseur d'une case (dr, dc valent -1/0/1). Ignoré si la
-- case visée n'est pas une case à remplir (mur, case-indice, hors grille).
function puzzle_move_cursor(dr, dc)
    if not puzzle_active or not puzzle_cursor then return end
    local def = puzzle_registry[puzzle_active]
    local r, c = puzzle_cursor.row + dr, puzzle_cursor.col + dc
    local raw = def.grid[r] and def.grid[r][c]
    if raw and classify_cell(raw) == "answer" then
        puzzle_cursor = { row = r, col = c }
    end
end

-- Saute directement à la première case du mot suivant/précédent (boutons
-- L/R sur 3DS, touches [ et ] sur PC). Indispensable quand deux mots de la
-- grille ne sont pas adjacents : le déplacement case par case ne peut
-- jamais les relier.
function puzzle_next_word()
    if not puzzle_active or #puzzle_word_starts == 0 then return end
    puzzle_word_index = (puzzle_word_index % #puzzle_word_starts) + 1
    puzzle_cursor = puzzle_word_starts[puzzle_word_index]
end

function puzzle_prev_word()
    if not puzzle_active or #puzzle_word_starts == 0 then return end
    puzzle_word_index = puzzle_word_index - 1
    if puzzle_word_index < 1 then puzzle_word_index = #puzzle_word_starts end
    puzzle_cursor = puzzle_word_starts[puzzle_word_index]
end

-- Tape une lettre dans la case actuellement sélectionnée, puis avance
-- automatiquement le curseur dans le sens du mot en cours (voir
-- puzzle_cell_dir), pour ne pas avoir à se déplacer manuellement après
-- chaque lettre.
function puzzle_type_letter(letter)
    if not puzzle_active or not puzzle_cursor then return end
    local r, c = puzzle_cursor.row, puzzle_cursor.col
    puzzle_player_letters[r][c] = letter:upper()
    play_sound("puzzle_key")

    local dir = puzzle_cell_dir[r] and puzzle_cell_dir[r][c]
    if dir == "right" then
        puzzle_move_cursor(0, 1)
    elseif dir == "down" then
        puzzle_move_cursor(1, 0)
    end

    -- Le son de victoire ne doit jouer qu'une fois : is_puzzle_complete()
    -- est aussi appelée en boucle par l'affichage (drawPuzzleGrid), donc
    -- on ne peut pas s'y fier seule sans spammer le son à chaque frame.
    if not puzzle_complete_sound_played and is_puzzle_complete() then
        puzzle_complete_sound_played = true
        play_sound("puzzle_complete")
    end
end

-- Vrai si toutes les cases à remplir contiennent la bonne lettre.
function is_puzzle_complete()
    if not puzzle_active then return false end
    local def = puzzle_registry[puzzle_active]
    for r, row in ipairs(def.grid) do
        for c, raw in ipairs(row) do
            if classify_cell(raw) == "answer" then
                if (puzzle_player_letters[r][c] or "") ~= raw then
                    return false
                end
            end
        end
    end
    return true
end

-- ==========================================
-- CLAVIER TACTILE (écran du bas, pour taper les lettres des mots fléchés)
-- ==========================================
-- Disposition partagée entre le dessin (states/*.lua) et la détection du
-- toucher juste en dessous, pour qu'ils restent toujours synchronisés.
local KEYBOARD_LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
local KB_COLS = 7
local KB_KEY_W, KB_KEY_H = 40, 32
local KB_GAP = 4
local KB_START_X, KB_START_Y = 8, 70

function get_keyboard_layout()
    local layout = {}
    for i = 1, #KEYBOARD_LETTERS do
        local letter = KEYBOARD_LETTERS:sub(i, i)
        local col = (i - 1) % KB_COLS
        local row = math.floor((i - 1) / KB_COLS)
        table.insert(layout, {
            letter = letter,
            x = KB_START_X + col * (KB_KEY_W + KB_GAP),
            y = KB_START_Y + row * (KB_KEY_H + KB_GAP),
            w = KB_KEY_W,
            h = KB_KEY_H,
        })
    end
    return layout
end

-- Regarde si un point tactile (coordonnées locales de l'écran du bas,
-- 0-320 x 0-240) touche une touche du clavier, et tape la lettre
-- correspondante dans la grille si oui.
function try_puzzle_keyboard_touch(x, y)
    if not puzzle_active then return end
    for _, key in ipairs(get_keyboard_layout()) do
        if x >= key.x and x <= key.x + key.w and y >= key.y and y <= key.y + key.h then
            puzzle_type_letter(key.letter)
            return
        end
    end
end

-- ==========================================
-- SYSTÈME DE SAUVEGARDE ET CHARGEMENT
-- ==========================================
-- Transforme une valeur Lua (string, number, boolean, table) en code Lua
-- valide, en échappant correctement les chaînes (gère les guillemets,
-- retours à la ligne, etc. contrairement à une simple concaténation).
local function serialize_value(value)
    local value_type = type(value)

    if value_type == "string" then
        return string.format("%q", value)
    elseif value_type == "number" or value_type == "boolean" then
        return tostring(value)
    elseif value_type == "table" then
        local parts = {}

        -- Partie "liste" (inventory, etc.)
        for _, item in ipairs(value) do
            table.insert(parts, serialize_value(item))
        end

        -- Partie "dictionnaire" (flags, collected_items, etc.)
        for k, v in pairs(value) do
            local is_array_index = type(k) == "number" and k >= 1 and k <= #value and math.floor(k) == k
            if not is_array_index then
                local key_str
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                    key_str = k
                else
                    key_str = "[" .. serialize_value(k) .. "]"
                end
                table.insert(parts, key_str .. " = " .. serialize_value(v))
            end
        end

        return "{" .. table.concat(parts, ", ") .. "}"
    else
        error("Type non supporté pour la sauvegarde : " .. value_type)
    end
end

-- save the game inside a conf file called savegame.lua, which will be loaded when the game starts
function save_game()
    local save_data = {
        scene = current_scene_name,
        player_x = player.x,
        player_y = player.y,
        inventory = inventory,
        flags = game_flags,
        collected_items = collected_items
    }

    local save_data_string = "return " .. serialize_value(save_data)

    local success, message = love.filesystem.write("savegame.lua", save_data_string)
    if success then
        print("Partie sauvegardée avec succès !")
    else
        print("Erreur lors de la sauvegarde : " .. tostring(message))
    end
end

function load_game()
    -- On vérifie d'abord si le fichier existe
    if love.filesystem.getInfo("savegame.lua") then
        -- On charge le fichier sauvegardé
        local chunk, load_error = love.filesystem.load("savegame.lua")
        if chunk then
            -- On exécute le code du fichier pour récupérer nos données
            local saved_data = chunk()

            -- On restaure nos variables globales
            inventory = saved_data.inventory or { "Billet d'entree" }
            game_flags = saved_data.flags or game_flags
            collected_items = saved_data.collected_items or {}

            -- On téléporte le joueur là où il était
            change_scene(saved_data.scene, saved_data.player_x, saved_data.player_y)
            print("Partie chargée avec succès !")
        else
            print("Erreur lors du chargement : " .. tostring(load_error))
        end
    else
        print("Aucune sauvegarde trouvée.")
    end
end

-- ==========================================
-- CONFIRMATION AVANT DE QUITTER
-- ==========================================
-- Vrai pendant que l'écran "Sauvegarder avant de quitter ?" est affiché.
-- Le jeu est en pause (comme pendant une partie de pêche ou un mini-jeu)
-- en attendant que le joueur choisisse.
exit_confirm_active = false

-- Passe à true juste avant d'appeler love.event.quit() pour de vrai, pour
-- que love.quit() (voir plus bas) laisse alors passer la fermeture au lieu
-- de la bloquer une seconde fois.
local quit_confirmed = false

-- Annule la fermeture et revient au jeu (appelée par la touche d'annulation
-- de l'écran de confirmation - voir love.keypressed / love.gamepadpressed).
function cancel_exit()
    exit_confirm_active = false
end

-- Sauvegarde puis quitte pour de vrai.
function confirm_exit_and_save()
    save_game()
    quit_confirmed = true
    love.event.quit()
end

-- Quitte pour de vrai sans sauvegarder.
function confirm_exit_without_saving()
    quit_confirmed = true
    love.event.quit()
end

-- Appelée automatiquement par LÖVE juste avant de fermer le jeu (bouton
-- HOME > "Fermer le logiciel" sur 3DS, ou fermeture de la fenêtre sur PC).
-- Si elle retourne true, LÖVE annule la fermeture - on en profite pour
-- afficher l'écran de confirmation au lieu de fermer directement. La
-- deuxième fois (une fois que le joueur a choisi via confirm_exit_*), on
-- laisse vraiment passer.
function love.quit()
    if quit_confirmed then
        return false
    end
    exit_confirm_active = true
    return true
end

-- ==========================================
-- BOUCLE PRINCIPALE LÖVE
-- ==========================================
function love.load()
    -- Définit le dossier où le jeu s'enregistre sur la 3DS/PC
    love.filesystem.setIdentity("mon_jeu_musee")

    is_3ds = (love.system.getOS() == "Horizon")
    if not is_3ds then
        love.window.setMode(400, 500)
    end

    -- Sans ça, math.random() donnerait toujours la même suite de poissons
    -- à chaque lancement du jeu.
    math.randomseed(love.timer.getTime() * 1000)

    change_scene("main", 300, 200)
end

function love.update(dt)
    if current_state and current_state.update then
        current_state.update(dt)
    end
end

function draw_content(screen_name)
    if current_state and current_state.draw then
        current_state.draw(screen_name)
    end
end

function love.draw(screen)
    if is_3ds then
        draw_content(screen)
    else
        love.graphics.push()
            draw_content("top")
        love.graphics.pop()
        
        love.graphics.push()
            love.graphics.translate(0, 240)
            draw_content("bottom")
        love.graphics.pop()
    end
end

-- Action déclenchée par le bouton A (ou Espace sur PC). Une seule chose à
-- la fois, par ordre de priorité :
--   1. Si un dialogue de panneau/PNJ est ouvert, on le referme.
--   2. Sinon si un poisson mord, on ramène la ligne.
--   3. Sinon si un objet ramassable est à portée, on le ramasse.
--   4. Sinon si un panneau/PNJ est à portée, on ouvre son dialogue.
--   5. Sinon si un mini-jeu (mots fléchés...) est à portée, on le lance.
--   6. Sinon si un transport vers une autre salle est à portée, on y va.
--   7. Sinon si on est sur un point de pêche (avec la canne en poche), on
--      lance une partie de pêche.
function on_action_button_pressed()
    if dialog_awaiting_dismiss then
        try_dialog_interact()
    elseif fishing_state == "biting" then
        reel_in_fish()
    elseif nearby_pickup then
        try_pickup_interact()
    elseif nearby_dialog_spot then
        try_dialog_interact()
    elseif nearby_puzzle_spot then
        start_puzzle(nearby_puzzle_spot)
    elseif nearby_transport_spot then
        try_transport_interact()
    elseif nearby_fishing_spot then
        start_fishing()
    end
end

-- ==========================================
-- CONTRÔLES
-- ==========================================
function love.keypressed(key)
    -- Écran "Sauvegarder avant de quitter ?" : prioritaire sur tout le
    -- reste (y compris un mini-jeu en cours). Entree/Espace = sauvegarder
    -- et quitter, Retour arrière = quitter sans sauvegarder, Echap = annuler.
    if exit_confirm_active then
        if key == "return" or key == "space" then confirm_exit_and_save() end
        if key == "backspace" then confirm_exit_without_saving() end
        if key == "escape" then cancel_exit() end
        return
    end

    -- Pendant un mini-jeu (mots fléchés...) : les flèches déplacent le
    -- curseur dans la grille, [ et ] sautent au mot précédent/suivant
    -- (indispensable si deux mots ne se touchent pas), Echap/Retour
    -- arrière quitte. Les lettres se tapent avec le clavier tactile de
    -- l'écran du bas (voir love.mousepressed plus bas pour l'équivalent
    -- souris sur PC).
    if puzzle_active then
        if key == "up" then puzzle_move_cursor(-1, 0) end
        if key == "down" then puzzle_move_cursor(1, 0) end
        if key == "left" then puzzle_move_cursor(0, -1) end
        if key == "right" then puzzle_move_cursor(0, 1) end
        if key == "[" then puzzle_prev_word() end
        if key == "]" then puzzle_next_word() end
        if key == "escape" or key == "backspace" then exit_puzzle() end
        return
    end

    -- Sur PC : Touche S pour Sauvegarder, L pour Charger
    if key == "s" then save_game() end
    if key == "l" then load_game() end
    -- Touche Espace : équivalent PC du bouton A
    if key == "space" then on_action_button_pressed() end
    if key == "z" then cycle_camera_zoom() end
    -- Touche Echap : simule une tentative de fermeture (comme cliquer sur
    -- la croix de la fenêtre), pour tester l'écran de confirmation sans
    -- avoir à fermer la fenêtre pour de vrai.
    if key == "escape" then love.event.quit() end
end

function love.gamepadpressed(joystick, button)
    -- Écran "Sauvegarder avant de quitter ?" : prioritaire sur tout le
    -- reste (y compris un mini-jeu en cours).
    --   A : sauvegarder et quitter
    --   B : quitter sans sauvegarder
    --   X : annuler, revenir au jeu
    if exit_confirm_active then
        if button == "a" then confirm_exit_and_save() end
        if button == "b" then confirm_exit_without_saving() end
        if button == "x" then cancel_exit() end
        return
    end

    -- Pendant un mini-jeu : la croix directionnelle déplace le curseur,
    -- L/R sautent au mot précédent/suivant (indispensable si deux mots ne
    -- se touchent pas dans la grille), B quitte.
    if puzzle_active then
        if button == "dpup" then puzzle_move_cursor(-1, 0) end
        if button == "dpdown" then puzzle_move_cursor(1, 0) end
        if button == "dpleft" then puzzle_move_cursor(0, -1) end
        if button == "dpright" then puzzle_move_cursor(0, 1) end
        if button == "leftshoulder" then puzzle_prev_word() end
        if button == "rightshoulder" then puzzle_next_word() end
        if button == "b" then exit_puzzle() end
        return
    end

    -- Sur 3DS : Start (bouton "start") pour Sauvegarder, Select (bouton "back") pour Charger
    if button == "start" then
        save_game()
    end
    if button == "back" then
        load_game()
    end
    -- Bouton A : ramasser un objet à portée, ramener sa ligne, pêcher, ou
    -- lancer un mini-jeu à portée
    if button == "a" then
        on_action_button_pressed()
    end
    if button == "y" then
        cycle_camera_zoom()
    end
end

-- ==========================================
-- TACTILE (écran du bas de la 3DS)
-- ==========================================
function love.touchpressed(id, x, y, dx, dy, pressure)
    is_touching = true
    touch_x, touch_y = x, y
    try_puzzle_keyboard_touch(x, y)
end

function love.touchmoved(id, x, y, dx, dy, pressure)
    touch_x, touch_y = x, y
end

function love.touchreleased(id, x, y, dx, dy, pressure)
    is_touching = false
end

-- Sur PC (pas d'écran tactile) : la souris simule le tactile de l'écran
-- du bas, qui est dessiné décalé de 240px vers le bas dans la fenêtre
-- 400x500 (voir love.draw). On ne garde que les clics dans cette zone et
-- on les remet en coordonnées locales (0-320 x 0-240).
function love.mousepressed(x, y, button)
    if is_3ds then return end
    local local_y = y - 240
    if local_y < 0 or local_y > 240 then return end
    is_touching = true
    touch_x, touch_y = x, local_y
    try_puzzle_keyboard_touch(x, local_y)
end

function love.mousereleased(x, y, button)
    if is_3ds then return end
    is_touching = false
end

function checkCollision(x1, y1, w1, h1, x2, y2, w2, h2)
    return x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1
end