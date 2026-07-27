local state = {}

-- Variables spécifiques à cette salle
local mapData

-- Une carte Tiled peut référencer PLUSIEURS tilesets (ex: "mini" pour les
-- bâtiments, "water", "voiture", "pnj"...). Chaque tileset a sa propre image
-- et occupe une plage de gid (obj.firstgid à firstgid+tilecount-1). On
-- charge donc une image + une table de quads PAR tileset, indexées comme
-- mapData.tilesets.
local tilesetImages = {}
local tilesetQuads = {}

-- Retrouve l'index (dans mapData.tilesets) du tileset auquel appartient un
-- gid donné. Les tilesets sont toujours triés par firstgid croissant dans
-- l'export Tiled.
local function find_tileset_index(gid)
    local found = 1
    for i, ts in ipairs(mapData.tilesets) do
        if ts.firstgid <= gid then
            found = i
        else
            break
        end
    end
    return found
end

-- ==========================================
-- FONCTION LOCALE DE DESSIN
-- ==========================================
-- love.graphics.newSpriteBatch n'existe pas sur cette version de
-- LÖVEPotion (2.4.0) - on est donc revenu à un love.graphics.draw() par
-- tuile. Mais dessiner TOUTE la carte (~1000 tuiles) à chaque frame plante
-- la 3DS avec une exception ARM (testé et confirmé en conditions réelles),
-- même si ça ne pose aucun souci en LÖVE desktop.
--
-- La vraie solution est le "culling" : la caméra n'affiche jamais qu'une
-- fenêtre d'environ 400x240 pixels à la fois, donc on ne dessine que les
-- tuiles qui tombent dans cette fenêtre (+ une marge d'une tuile), au lieu
-- de la carte entière. Ça réduit les tuiles dessinées par frame de ~1000 à
-- une centaine, quelle que soit la taille de la carte.
local function drawTile(gid, wx, wy, tile_px, cam_x, cam_y)
    if gid <= 0 then return end

    -- Culling : on ignore les tuiles hors du champ de la caméra.
    if wx + tile_px < cam_x - tile_px or wx > cam_x + 400 + tile_px or
       wy + tile_px < cam_y - tile_px or wy > cam_y + 240 + tile_px then
        return
    end

    local ts_index = find_tileset_index(gid)
    local ts = mapData.tilesets[ts_index]
    local local_id = gid - ts.firstgid
    local quad = tilesetQuads[ts_index][local_id]
    if quad then
        love.graphics.draw(tilesetImages[ts_index], quad, wx, wy, 0, 2, 2)
    end
end

local function drawTileLayer(layer, tileW, tileH, cam_x, cam_y)
    -- Les tuiles sont dessinées à l'échelle x2, donc leur taille réelle à
    -- l'écran est tileW*2 x tileH*2 (utilisé pour le culling ci-dessus).
    local tile_px = tileW * 2

    if layer.chunks then
        -- Carte "infinie" : les tuiles sont regroupées en morceaux (chunks)
        -- pouvant démarrer à des coordonnées négatives.
        for _, chunk in ipairs(layer.chunks) do
            for i, gid in ipairs(chunk.data) do
                local tx = chunk.x + ((i - 1) % chunk.width)
                local ty = chunk.y + math.floor((i - 1) / chunk.width)
                drawTile(gid, tx * tileW * 2, ty * tileH * 2, tile_px, cam_x, cam_y)
            end
        end
    else
        -- Carte "classique" (non infinie)
        for i, gid in ipairs(layer.data) do
            local x = ((i - 1) % layer.width) * tileW
            local y = math.floor((i - 1) / layer.width) * tileH
            drawTile(gid, x * 2, y * 2, tile_px, cam_x, cam_y)
        end
    end
end

local function drawMap(cam_x, cam_y)
    local tileW = mapData.tilewidth
    local tileH = mapData.tileheight

    love.graphics.setColor(1, 1, 1)
    for _, layer in ipairs(mapData.layers) do
        if layer.type == "tilelayer" then
            drawTileLayer(layer, tileW, tileH, cam_x, cam_y)
        end
    end
end

-- Résout le chemin d'image d'un tileset (relatif à assets/maps/, comme dans
-- le .tmx) vers un chemin utilisable par love.filesystem, en respectant les
-- éventuels sous-dossiers et remontées ".." plutôt que de ne garder que le
-- nom de fichier.
local function resolve_map_asset_path(relative_path)
    local parts = { "assets", "maps" }
    for segment in relative_path:gmatch("[^/]+") do
        if segment == ".." then
            table.remove(parts)
        elseif segment ~= "." then
            table.insert(parts, segment)
        end
    end
    return table.concat(parts, "/")
end

-- ==========================================
-- CHARGEMENT DE LA SALLE
-- ==========================================
function state.load()
    -- On charge la carte principale et TOUS ses tilesets (une carte Tiled
    -- peut en référencer plusieurs : bâtiments, eau, véhicules, PNJ...)
    mapData = require("assets.lua.main")
    tilesetImages = {}
    tilesetQuads = {}

    for ts_index, ts in ipairs(mapData.tilesets) do
        tilesetImages[ts_index] = love.graphics.newImage(resolve_map_asset_path(ts.image))

        local columns = math.floor(ts.imagewidth / ts.tilewidth)
        local rows = math.floor(ts.imageheight / ts.tileheight)

        local quads = {}
        local local_id = 0
        for y = 0, rows - 1 do
            for x = 0, columns - 1 do
                if local_id >= ts.tilecount then break end
                quads[local_id] = love.graphics.newQuad(x * ts.tilewidth, y * ts.tileheight, ts.tilewidth, ts.tileheight, ts.imagewidth, ts.imageheight)
                local_id = local_id + 1
            end
        end
        tilesetQuads[ts_index] = quads
    end
end

-- ==========================================
-- LOGIQUE DE LA SALLE (60 FPS)
-- ==========================================
function state.update(dt)
    local dx, dy = 0, 0

    -- Le joueur reste immobile tant que sa ligne est à l'eau (fishing_state
    -- vaut "waiting" ou "biting"), le temps de ramener sa prise.
    if fishing_state == nil then
        -- Contrôles PC (Mac)
        if not is_3ds then
            if love.keyboard and love.keyboard.isDown then
                if love.keyboard.isDown("right") then dx = 1 end
                if love.keyboard.isDown("left") then dx = -1 end
                if love.keyboard.isDown("down") then dy = 1 end
                if love.keyboard.isDown("up") then dy = -1 end
            end
        end

        -- Contrôles 3DS (Circle Pad)
        local joysticks = love.joystick.getJoysticks()
        if #joysticks > 0 then
            local joy = joysticks[1]
            if math.abs(joy:getAxis(1)) > 0.2 then dx = joy:getAxis(1) end
            if math.abs(joy:getAxis(2)) > 0.2 then dy = joy:getAxis(2) end
        end
    end

    local next_x = player.x + dx * player.speed * dt
    local next_y = player.y + dy * player.speed * dt

    -- ==========================================
    -- GESTION DES COLLISIONS ET DES OBJETS RAMASSABLES
    -- ==========================================
    -- handle_collisions() (dans main.lua) gère à la fois le blocage contre
    -- les objets du calque "Collisions" et la détection des objets
    -- ramassables (voir pickup_registry dans main.lua). C'est la même
    -- fonction pour toutes les salles : rien à ajouter ici pour un nouvel
    -- objet, tout se configure dans pickup_registry.
    local p_w, p_h = 40, 40 -- Taille réelle du joueur à l'écran
    local p_x = next_x - 20
    local p_y = next_y - 20

    local is_colliding = handle_collisions(mapData, p_x, p_y, p_w, p_h)

    if not is_colliding then
        player.x = next_x
        player.y = next_y
    end

    -- Fait avancer le minuteur de pêche et le message de dialogue en cours
    -- (voir main.lua). Deux lignes à copier dans state.update() de toute
    -- nouvelle salle pour profiter de ces mécaniques.
    update_fishing(dt)
    update_dialog(dt)
end


function state.draw(screen_name)
    if screen_name ~= "bottom" then
        local cam_x = player.x - 200
        local cam_y = player.y - 120

        love.graphics.push()
        love.graphics.translate(-math.floor(cam_x), -math.floor(cam_y))

        -- Dessin de la carte (avec culling, voir drawTile) et du joueur
        drawMap(cam_x, cam_y)

        love.graphics.setColor(0, 1, 0)
        love.graphics.circle("fill", player.x, player.y, 20)
        love.graphics.pop()

        -- Bandeau du bas de l'écran du haut : un seul message à la fois,
        -- par ordre de priorité.
        --   1. dialog_message (texte de panneau/PNJ, résultat de pêche,
        --      "ça mord !", etc.)
        --   2. Objet ramassable à portée
        --   3. Panneau/PNJ à portée
        --   4. Point de pêche à portée (si on a la canne et qu'on ne pêche
        --      pas déjà)
        local banner_text = nil
        if dialog_message then
            banner_text = dialog_message
            if dialog_awaiting_dismiss then
                banner_text = banner_text .. "  (A pour continuer)"
            end
        elseif nearby_pickup then
            banner_text = "Appuyez sur A : Ramasser " .. nearby_pickup.label
        elseif nearby_dialog_spot then
            banner_text = "Appuyez sur A : Parler"
        elseif nearby_fishing_spot and fishing_state == nil and has_item("Canne a peche") then
            banner_text = "Appuyez sur A : Pecher"
        end

        if banner_text then
            -- Boîte assez haute pour laisser de la place au texte de
            -- panneau/PNJ, qui peut faire plusieurs lignes une fois replié.
            love.graphics.setColor(0, 0, 0, 0.6)
            love.graphics.rectangle("fill", 0, 160, 400, 80)
            love.graphics.setColor(1, 1, 1)
            love.graphics.printf(banner_text, 10, 168, 380, "left")
        end

    else
        -- Écran du bas : Interface spécifique
        love.graphics.setColor(0.15, 0.15, 0.2)
        love.graphics.rectangle("fill", 0, 0, 320, 240)

        love.graphics.setColor(1, 1, 1)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", 5, 5, 310, 230)

        love.graphics.print("Lieu : Zone principale", 20, 20)
        love.graphics.print("Inventaire :", 20, 60)
        love.graphics.setColor(0.6, 0.6, 0.6)
        for i, item in ipairs(inventory) do
            love.graphics.print("- " .. item, 40, 60 + i * 18)
        end
        local debug_y = 80 + #inventory * 18

        -- debug
        love.graphics.setColor(1, 1, 0) -- Texte en jaune
        love.graphics.print("--- DEBUG ---", 20, debug_y)
        love.graphics.print("X Joueur : " .. math.floor(player.x), 20, debug_y + 20)
        love.graphics.print("Y Joueur : " .. math.floor(player.y), 20, debug_y + 40)

        -- Gestion du tactile
        if is_touching then
            love.graphics.setColor(0, 0.5, 1)
            love.graphics.circle("fill", touch_x, touch_y, 10)
        end
    end
end

return state
