local state = {}

-- Variables spécifiques à cette salle
local mapData
local tilesetImage
local quads = {}

-- ==========================================
-- FONCTION LOCALE DE DESSIN
-- ==========================================
local function drawTileLayer(layer, tileW, tileH)
    if layer.chunks then
        -- Carte "infinie" : les tuiles sont regroupées en morceaux (chunks)
        -- pouvant démarrer à des coordonnées négatives.
        for _, chunk in ipairs(layer.chunks) do
            for i, gid in ipairs(chunk.data) do
                if gid > 0 and quads[gid] then
                    local tx = chunk.x + ((i - 1) % chunk.width)
                    local ty = chunk.y + math.floor((i - 1) / chunk.width)
                    love.graphics.draw(tilesetImage, quads[gid], tx * tileW * 2, ty * tileH * 2, 0, 2, 2)
                end
            end
        end
    else
        -- Carte "classique" (non infinie)
        for i, gid in ipairs(layer.data) do
            if gid > 0 and quads[gid] then
                local x = ((i - 1) % layer.width) * tileW
                local y = math.floor((i - 1) / layer.width) * tileH
                love.graphics.draw(tilesetImage, quads[gid], x * 2, y * 2, 0, 2, 2)
            end
        end
    end
end

local function drawMap()
    local tileW = mapData.tilesets[1].tilewidth
    local tileH = mapData.tilesets[1].tileheight

    for _, layer in ipairs(mapData.layers) do
        if layer.type == "tilelayer" then
            drawTileLayer(layer, tileW, tileH)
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
    -- 1. On charge la carte principale et son tileset
    mapData = require("assets.lua.main")
    tilesetImage = love.graphics.newImage(resolve_map_asset_path(mapData.tilesets[1].image))

    local tileW = mapData.tilesets[1].tilewidth
    local tileH = mapData.tilesets[1].tileheight
    local imgW = mapData.tilesets[1].imagewidth
    local imgH = mapData.tilesets[1].imageheight

    local columns = math.floor(imgW / tileW)
    local rows = math.floor(imgH / tileH)

    local id = 1
    for y = 0, rows - 1 do
        for x = 0, columns - 1 do
            quads[id] = love.graphics.newQuad(x * tileW, y * tileH, tileW, tileH, imgW, imgH)
            id = id + 1
        end
    end
end

-- ==========================================
-- LOGIQUE DE LA SALLE (60 FPS)
-- ==========================================
function state.update(dt)
    local dx, dy = 0, 0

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
end


function state.draw(screen_name)
    if screen_name ~= "bottom" then
        local cam_x = player.x - 200
        local cam_y = player.y - 120

        love.graphics.push()
        love.graphics.translate(-math.floor(cam_x), -math.floor(cam_y))

        -- Dessin de la carte et du joueur
        love.graphics.setColor(1, 1, 1)
        drawMap()

        love.graphics.setColor(0, 1, 0)
        love.graphics.circle("fill", player.x, player.y, 20)
        love.graphics.pop()

        -- Prompt "Appuyez sur A" quand un objet ramassable est à portée
        -- (nearby_pickup est mis à jour par handle_collisions dans main.lua)
        if nearby_pickup then
            love.graphics.setColor(0, 0, 0, 0.6)
            love.graphics.rectangle("fill", 0, 210, 400, 30)
            love.graphics.setColor(1, 1, 1)
            love.graphics.print("Appuyez sur A : Ramasser " .. nearby_pickup.label, 10, 217)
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
