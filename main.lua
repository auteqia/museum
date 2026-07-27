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

-- Ajoute un objet à l'inventaire (sans doublon)
function add_item(item_name)
    for _, existing in ipairs(inventory) do
        if existing == item_name then return end
    end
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
--   - Le blocage de déplacement contre tous les objets (murs, meubles...)
--   - La détection de proximité avec un objet ramassable connu de
--     pickup_registry, pour mettre à jour `nearby_pickup`
-- Retourne true si le joueur est bloqué par une collision (à utiliser pour
-- annuler son déplacement).
function handle_collisions(mapData, p_x, p_y, p_w, p_h)
    local is_colliding = false
    nearby_pickup = nil

    for _, layer in ipairs(mapData.layers) do
        if layer.name == "Collisions" and layer.type == "objectgroup" then
            for _, obj in ipairs(layer.objects) do
                local item_label = pickup_registry[obj.name]
                local key = item_label and (current_scene_name .. "_item_" .. obj.id) or nil
                local already_collected = key ~= nil and collected_items[key]

                -- Un objet déjà ramassé disparaît complètement : il ne
                -- bloque plus le passage et ne peut plus être détecté.
                if not already_collected then
                    local m_x, m_y = obj.x * 2, obj.y * 2
                    local m_w, m_h = obj.width * 2, obj.height * 2

                    if checkCollision(p_x, p_y, p_w, p_h, m_x, m_y, m_w, m_h) then
                        is_colliding = true
                    end

                    if item_label then
                        local r_x, r_y = m_x - PICKUP_RANGE, m_y - PICKUP_RANGE
                        local r_w, r_h = m_w + PICKUP_RANGE * 2, m_h + PICKUP_RANGE * 2
                        if checkCollision(p_x, p_y, p_w, p_h, r_x, r_y, r_w, r_h) then
                            nearby_pickup = { key = key, label = item_label }
                        end
                    end
                end
            end
        end
    end

    return is_colliding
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

-- ==========================================
-- CONTRÔLES : RACCOURCIS POUR TESTER LA SAUVEGARDE
-- ==========================================
function love.keypressed(key)
    -- Sur PC : Touche S pour Sauvegarder, L pour Charger
    if key == "s" then save_game() end
    if key == "l" then load_game() end
    -- Touche Espace : équivalent PC du bouton A (ramasser un objet à portée)
    if key == "space" then try_pickup_interact() end
end

function love.gamepadpressed(joystick, button)
    -- Sur 3DS : Start (bouton "start") pour Sauvegarder, Select (bouton "back") pour Charger
    if button == "start" then
        save_game()
    end
    if button == "back" then
        load_game()
    end
    -- Bouton A : ramasser l'objet actuellement à portée (voir pickup_registry)
    if button == "a" then
        try_pickup_interact()
    end
end

function checkCollision(x1, y1, w1, h1, x2, y2, w2, h2)
    return x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1
end