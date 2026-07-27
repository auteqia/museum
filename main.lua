-- ==========================================
-- VARIABLES GLOBALES DU JEU
-- ==========================================
player = { x = 0, y = 0, speed = 200 }
touch_x, touch_y = 0, 0
is_touching = false
is_3ds = false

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
-- Retourne true si le joueur est bloqué par une collision (à utiliser pour
-- annuler son déplacement).
function handle_collisions(mapData, p_x, p_y, p_w, p_h)
    local is_colliding = false
    nearby_pickup = nil
    nearby_fishing_spot = false
    nearby_dialog_spot = nil

    for _, layer in ipairs(mapData.layers) do
        if layer.name == "Collisions" and layer.type == "objectgroup" then
            for _, obj in ipairs(layer.objects) do
                local item_label = pickup_registry[obj.name]
                local key = item_label and (current_scene_name .. "_item_" .. obj.id) or nil
                local already_collected = key ~= nil and collected_items[key]
                local is_fishing_spot = obj.name == "phishing"
                local dialog_text = dialog_registry[obj.name]

                -- Un objet déjà ramassé disparaît complètement : il ne
                -- bloque plus le passage et ne peut plus être détecté.
                if not already_collected then
                    local m_x, m_y = obj.x * 2, obj.y * 2
                    local m_w, m_h = obj.width * 2, obj.height * 2

                    -- Un point de pêche n'est pas solide : on doit pouvoir
                    -- se tenir dessus pour lancer sa ligne. Tout le reste
                    -- (objets à ramasser, panneaux/PNJ, obstacles) l'est.
                    if not is_fishing_spot then
                        if checkCollision(p_x, p_y, p_w, p_h, m_x, m_y, m_w, m_h) then
                            is_colliding = true
                        end
                    end

                    if item_label or is_fishing_spot or dialog_text then
                        local r_x, r_y = m_x - PICKUP_RANGE, m_y - PICKUP_RANGE
                        local r_w, r_h = m_w + PICKUP_RANGE * 2, m_h + PICKUP_RANGE * 2
                        if checkCollision(p_x, p_y, p_w, p_h, r_x, r_y, r_w, r_h) then
                            if item_label then
                                nearby_pickup = { key = key, label = item_label }
                            elseif is_fishing_spot then
                                nearby_fishing_spot = true
                            else
                                nearby_dialog_spot = { name = obj.name, text = dialog_text }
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
    elseif nearby_dialog_spot then
        show_dialog(nearby_dialog_spot.text)
        dialog_awaiting_dismiss = true
    end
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
--   5. Sinon si on est sur un point de pêche (avec la canne en poche), on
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
    elseif nearby_fishing_spot then
        start_fishing()
    end
end

-- ==========================================
-- CONTRÔLES : RACCOURCIS POUR TESTER LA SAUVEGARDE
-- ==========================================
function love.keypressed(key)
    -- Sur PC : Touche S pour Sauvegarder, L pour Charger
    if key == "s" then save_game() end
    if key == "l" then load_game() end
    -- Touche Espace : équivalent PC du bouton A
    if key == "space" then on_action_button_pressed() end
end

function love.gamepadpressed(joystick, button)
    -- Sur 3DS : Start (bouton "start") pour Sauvegarder, Select (bouton "back") pour Charger
    if button == "start" then
        save_game()
    end
    if button == "back" then
        load_game()
    end
    -- Bouton A : ramasser un objet à portée, ramener sa ligne, ou pêcher
    if button == "a" then
        on_action_button_pressed()
    end
end

function checkCollision(x1, y1, w1, h1, x2, y2, w2, h2)
    return x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1
end