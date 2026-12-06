-- ==========================================
-- USINE À SALLES (fabrique un "state" complet à partir d'une seule carte)
-- ==========================================
-- Toute la mécanique partagée entre les salles (tilesets, dessin avec
-- culling, collisions, pêche, panneaux/PNJ, mots fléchés, transports,
-- interface de l'écran du bas...) vit ICI, UNE SEULE FOIS. Chaque fichier
-- states/<nom>.lua n'a plus qu'à dire quelle carte charger.
--
-- >>> POUR AJOUTER UNE NOUVELLE SALLE <<<
--   1. Dans Tiled, exporte la carte en Lua vers assets/lua/<nom>.lua
--      (comme d'habitude - le champ "export" dans les propriétés de la
--      carte doit pointer dessus).
--   2. Crée states/<nom>.lua avec seulement ce qui suit :
--
--        return require("states.room").create({
--            map = "assets.lua.<nom>",
--            label = "Nom affiché sur l'écran du bas",
--        })
--
--   3. Si on doit pouvoir rejoindre cette salle depuis une autre : ajoute
--      un objet nommé (ex: "transport") sur le calque "Collisions" de la
--      salle de départ, et une entrée dans transport_registry (voir
--      main.lua). Rien d'autre à faire ici.
--
--   C'est tout : la nouvelle salle a immédiatement les tilesets, les
--   collisions, la pêche, les panneaux/PNJ, les mots fléchés et les
--   transports qui fonctionnent.

local room = {}

function room.create(config)
    local state = {}

    -- Variables spécifiques à CETTE salle (une fermeture par appel à
    -- room.create, donc chaque salle a bien ses propres mapData/tilesets).
    local mapData
    local loadedImages = {}  -- toutes les textures de la salle (pour unload)
    local tileImages = {}    -- [gid] = texture contenant cette tuile
    local tileQuads = {}     -- [gid] = quad de la tuile dans cette texture

    -- ==========================================
    -- DESSIN DE LA CARTE
    -- ==========================================
    -- love.graphics.newSpriteBatch n'existe pas sur cette version de
    -- LÖVEPotion (2.4.0) - on dessine donc chaque tuile individuellement.
    -- Dessiner TOUTE la carte à chaque frame plante la 3DS avec une
    -- exception ARM (testé et confirmé en conditions réelles).
    --
    -- On calcule donc directement la plage de lignes/colonnes visibles
    -- dans la caméra (+ une tuile de marge) et on ne parcourt QUE celles-là :
    -- le coût ne dépend plus de la taille de la carte, seulement de ce qui
    -- est à l'écran.
    --
    -- `data` est une grille grid_w x grid_h (un chunk de carte infinie ou un
    -- calque classique entier), dont la case (0,0) est à la tuile
    -- (origin_tx, origin_ty) du monde.
    local function drawTileGrid(data, grid_w, grid_h, origin_tx, origin_ty, tile_px, view_x, view_y, view_w, view_h)
        local first_col = math.max(0, math.floor(view_x / tile_px) - 1 - origin_tx)
        local last_col = math.min(grid_w - 1, math.floor((view_x + view_w) / tile_px) + 1 - origin_tx)
        local first_row = math.max(0, math.floor(view_y / tile_px) - 1 - origin_ty)
        local last_row = math.min(grid_h - 1, math.floor((view_y + view_h) / tile_px) + 1 - origin_ty)

        for row = first_row, last_row do
            local index_base = row * grid_w + 1
            local wy = (origin_ty + row) * tile_px
            for col = first_col, last_col do
                local gid = data[index_base + col]
                local quad = gid and tileQuads[gid]
                if quad then
                    love.graphics.draw(tileImages[gid], quad, (origin_tx + col) * tile_px, wy, 0, 2, 2)
                end
            end
        end
    end

    local function drawMap(view_x, view_y, view_w, view_h)
        -- Les tuiles sont dessinées à l'échelle x2 (coordonnées "monde").
        local tile_px = mapData.tilewidth * 2

        love.graphics.setColor(1, 1, 1)
        for _, layer in ipairs(mapData.layers) do
            if layer.type == "tilelayer" and layer.visible ~= false then
                if layer.chunks then
                    -- Carte "infinie" : tuiles regroupées en morceaux
                    -- (chunks) pouvant démarrer à des coordonnées négatives.
                    for _, chunk in ipairs(layer.chunks) do
                        drawTileGrid(chunk.data, chunk.width, chunk.height, chunk.x, chunk.y, tile_px, view_x, view_y, view_w, view_h)
                    end
                else
                    drawTileGrid(layer.data, layer.width, layer.height, 0, 0, tile_px, view_x, view_y, view_w, view_h)
                end
            end
        end
    end

    -- Résout le chemin d'image d'un tileset (relatif à assets/maps/, comme
    -- dans le .tmx) vers un chemin utilisable par love.filesystem, en
    -- respectant les éventuels sous-dossiers et remontées ".." plutôt que
    -- de ne garder que le nom de fichier.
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

    -- Taille max d'une texture 3DS. Les images plus grandes sont découpées
    -- par scripts/build_textures.sh en <nom>_part_<ligne>_<colonne>.png ;
    -- ici on charge ces morceaux et on associe chaque tuile au bon morceau,
    -- sans que la carte Tiled ait besoin de le savoir.
    local MAX_TEXTURE_SIZE = 1024

    local function load_tileset(ts)
        local path = resolve_map_asset_path(ts.image)
        local base = path:gsub("%.png$", "")
        local part_rows = math.ceil(ts.imageheight / MAX_TEXTURE_SIZE)
        local part_cols = math.ceil(ts.imagewidth / MAX_TEXTURE_SIZE)
        local is_split = part_rows > 1 or part_cols > 1

        local parts = {}
        for pr = 1, part_rows do
            parts[pr] = {}
            for pc = 1, part_cols do
                local part_path = is_split and (base .. "_part_" .. pr .. "_" .. pc .. ".png") or path
                local img = love.graphics.newImage(part_path)
                parts[pr][pc] = img
                table.insert(loadedImages, img)
            end
        end

        local margin = ts.margin or 0
        local spacing = ts.spacing or 0
        local columns = ts.columns or math.floor(ts.imagewidth / ts.tilewidth)
        for local_id = 0, ts.tilecount - 1 do
            local px = margin + (local_id % columns) * (ts.tilewidth + spacing)
            local py = margin + math.floor(local_id / columns) * (ts.tileheight + spacing)
            local pr = math.floor(py / MAX_TEXTURE_SIZE) + 1
            local pc = math.floor(px / MAX_TEXTURE_SIZE) + 1
            local part_x = (pc - 1) * MAX_TEXTURE_SIZE
            local part_y = (pr - 1) * MAX_TEXTURE_SIZE
            local part_w = math.min(MAX_TEXTURE_SIZE, ts.imagewidth - part_x)
            local part_h = math.min(MAX_TEXTURE_SIZE, ts.imageheight - part_y)

            local gid = ts.firstgid + local_id
            tileImages[gid] = parts[pr][pc]
            tileQuads[gid] = love.graphics.newQuad(px - part_x, py - part_y, ts.tilewidth, ts.tileheight, part_w, part_h)
        end
    end

    -- ==========================================
    -- MINI-JEU : MOTS FLÉCHÉS (voir puzzle_registry dans main.lua)
    -- ==========================================
    local function drawPuzzleGrid()
        local def = puzzle_registry[puzzle_active]
        local CELL = 24
        local ox, oy = 10, 30

        love.graphics.setColor(0.1, 0.1, 0.15)
        love.graphics.rectangle("fill", 0, 0, 400, 240)

        love.graphics.setColor(1, 1, 1)
        love.graphics.print(def.title, 10, 6)

        for r, row in ipairs(def.grid) do
            for c, raw in ipairs(row) do
                local x = ox + (c - 1) * CELL
                local y = oy + (r - 1) * CELL
                local kind, dir = classify_cell(raw)

                if kind == "blocked" then
                    love.graphics.setColor(0.05, 0.05, 0.05)
                    love.graphics.rectangle("fill", x, y, CELL, CELL)
                elseif kind == "clue" then
                    love.graphics.setColor(0.3, 0.3, 0.45)
                    love.graphics.rectangle("fill", x, y, CELL, CELL)
                    love.graphics.setColor(1, 1, 0)
                    love.graphics.print(dir == "right" and ">" or "v", x + 7, y + 4)
                else -- "answer"
                    local is_cursor = puzzle_cursor and puzzle_cursor.row == r and puzzle_cursor.col == c
                    if is_cursor then
                        love.graphics.setColor(1, 0.9, 0.3)
                    else
                        love.graphics.setColor(1, 1, 1)
                    end
                    love.graphics.rectangle("fill", x + 1, y + 1, CELL - 2, CELL - 2)

                    local letter = puzzle_player_letters[r][c]
                    if letter and letter ~= "" then
                        love.graphics.setColor(0, 0, 0)
                        love.graphics.print(letter, x + 7, y + 4)
                    end
                end

                love.graphics.setColor(0.5, 0.5, 0.5)
                love.graphics.rectangle("line", x, y, CELL, CELL)
            end
        end

        -- Liste des indices, à droite de la grille
        local list_x = ox + #def.grid[1] * CELL + 20
        love.graphics.setColor(1, 1, 1)
        love.graphics.print("Indices :", list_x, oy)
        for i, clue in ipairs(puzzle_clue_list) do
            local arrow = clue.dir == "right" and "-> " or "v "
            love.graphics.printf(arrow .. clue.text, list_x, oy + 20 + (i - 1) * 40, 400 - list_x - 10, "left")
        end

        if is_puzzle_complete() then
            love.graphics.setColor(0, 0, 0, 0.75)
            love.graphics.rectangle("fill", 0, 200, 400, 40)
            love.graphics.setColor(0, 1, 0)
            love.graphics.printf("Bravo, grille complete ! (B pour quitter)", 0, 210, 400, "center")
        end
    end

    local function drawPuzzleKeyboard()
        love.graphics.setColor(0.15, 0.15, 0.2)
        love.graphics.rectangle("fill", 0, 0, 320, 240)

        love.graphics.setColor(1, 1, 1)
        love.graphics.print("Touchez une lettre. Fleches : deplacer.", 8, 8)
        love.graphics.print("L/R : autre mot. B : quitter.", 8, 20)

        for _, key in ipairs(get_keyboard_layout()) do
            love.graphics.setColor(0.3, 0.3, 0.45)
            love.graphics.rectangle("fill", key.x, key.y, key.w, key.h)
            love.graphics.setColor(1, 1, 1)
            love.graphics.rectangle("line", key.x, key.y, key.w, key.h)
            love.graphics.print(key.letter, key.x + key.w / 2 - 4, key.y + key.h / 2 - 8)
        end

        if is_touching then
            love.graphics.setColor(0, 0.5, 1, 0.6)
            love.graphics.circle("fill", touch_x, touch_y, 10)
        end
    end

    -- ==========================================
    -- ÉCRAN "SAUVEGARDER AVANT DE QUITTER ?" (voir main.lua)
    -- ==========================================
    local function drawExitConfirm(w, h)
        love.graphics.setColor(0.1, 0.1, 0.15)
        love.graphics.rectangle("fill", 0, 0, w, h)

        love.graphics.setColor(1, 1, 1)
        love.graphics.printf("Sauvegarder avant de quitter ?", 0, h / 2 - 40, w, "center")

        love.graphics.setColor(0.6, 1, 0.6)
        love.graphics.printf("A : Sauvegarder et quitter", 0, h / 2 - 10, w, "center")
        love.graphics.setColor(1, 0.6, 0.6)
        love.graphics.printf("B : Quitter sans sauvegarder", 0, h / 2 + 10, w, "center")
        love.graphics.setColor(0.8, 0.8, 0.8)
        love.graphics.printf("X : Annuler", 0, h / 2 + 30, w, "center")
    end

    -- ==========================================
    -- CHARGEMENT DE LA SALLE
    -- ==========================================
    function state.load()
        -- Musique de fond de la salle (voir music_registry dans main.lua).
        play_music(config.music or "main")

        -- On charge la carte et TOUS ses tilesets (une carte Tiled peut en
        -- référencer plusieurs : bâtiments, eau, véhicules, PNJ...)
        mapData = require(config.map)
        loadedImages = {}
        tileImages = {}
        tileQuads = {}

        for _, ts in ipairs(mapData.tilesets) do
            if ts.image then
                load_tileset(ts)
            end
        end
    end

    -- Libère les textures et la carte de la salle quand on la quitte
    -- (appelée par change_scene dans main.lua). Sans ça, chaque salle
    -- visitée resterait en mémoire jusqu'à la fin du jeu, et les ~64 Mo de
    -- la 3DS finiraient par saturer.
    function state.unload()
        for _, img in ipairs(loadedImages) do
            if img.release then img:release() end
        end
        loadedImages = {}
        tileImages = {}
        tileQuads = {}
        mapData = nil
        package.loaded[config.map] = nil
        collectgarbage("collect")
    end

    -- ==========================================
    -- LOGIQUE DE LA SALLE (60 FPS)
    -- ==========================================
    function state.update(dt)
        local dx, dy = 0, 0

        -- Le joueur reste immobile tant que sa ligne est à l'eau
        -- (fishing_state vaut "waiting" ou "biting"), pendant un mini-jeu
        -- (mots fléchés...), ou pendant l'écran "Sauvegarder avant de
        -- quitter ?".
        if fishing_state == nil and puzzle_active == nil and not exit_confirm_active then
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

        -- handle_collisions() (dans main.lua) gère le blocage contre les
        -- objets du calque "Collisions", ainsi que la détection des objets
        -- ramassables, panneaux/PNJ, mini-jeux et transports à portée.
        -- C'est la même fonction pour toutes les salles : rien à ajouter
        -- ici pour un nouvel objet, tout se configure dans les registres
        -- (pickup_registry, dialog_registry, puzzle_registry,
        -- transport_registry) dans main.lua.
        local p_w, p_h = 40, 40 -- Taille réelle du joueur à l'écran
        local p_x = next_x - 20
        local p_y = next_y - 20

        local is_colliding = handle_collisions(mapData, p_x, p_y, p_w, p_h)

        if not is_colliding then
            player.x = next_x
            player.y = next_y
        end

        -- Fait avancer le minuteur de pêche et le message de dialogue en
        -- cours (voir main.lua).
        update_fishing(dt)
        update_dialog(dt)
    end

    function state.draw(screen_name)
        -- "Sauvegarder avant de quitter ?" passe devant tout le reste, y
        -- compris un mini-jeu en cours.
        if exit_confirm_active then
            if screen_name ~= "bottom" then
                drawExitConfirm(400, 240)
            else
                drawExitConfirm(320, 240)
            end
            return
        end

        -- Pendant un mini-jeu (mots fléchés...), les deux écrans sont
        -- entièrement remplacés par la grille et le clavier tactile.
        if puzzle_active then
            if screen_name ~= "bottom" then
                drawPuzzleGrid()
            else
                drawPuzzleKeyboard()
            end
            return
        end

        if screen_name ~= "bottom" then
            -- Caméra centrée sur le joueur. Avec camera_zoom < 1 (voir
            -- main.lua), on voit une zone du monde plus grande que l'écran.
            -- La position est arrondie au pixel ÉCRAN pour éviter les
            -- lignes parasites entre les tuiles.
            local zoom = camera_zoom
            local view_w, view_h = 400 / zoom, 240 / zoom
            local cam_x = math.floor((player.x - view_w / 2) * zoom) / zoom
            local cam_y = math.floor((player.y - view_h / 2) * zoom) / zoom

            love.graphics.push()
            love.graphics.scale(zoom, zoom)
            love.graphics.translate(-cam_x, -cam_y)

            -- Dessin de la carte (seulement la partie visible) et du joueur
            drawMap(cam_x, cam_y, view_w, view_h)

            love.graphics.setColor(0, 1, 0)
            love.graphics.circle("fill", player.x, player.y, 20)
            love.graphics.pop()

            -- Bandeau du bas de l'écran du haut : un seul message à la
            -- fois, par ordre de priorité.
            --   1. dialog_message (texte de panneau/PNJ, résultat de
            --      pêche, "ça mord !", etc.)
            --   2. Objet ramassable à portée
            --   3. Panneau/PNJ à portée
            --   4. Mini-jeu (mots fléchés...) à portée
            --   5. Transport vers une autre salle à portée
            --   6. Point de pêche à portée (si on a la canne et qu'on ne
            --      pêche pas déjà)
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
            elseif nearby_puzzle_spot then
                banner_text = "Appuyez sur A : Jouer"
            elseif nearby_transport_spot then
                local dest = transport_registry[current_scene_name] and transport_registry[current_scene_name][nearby_transport_spot]
                banner_text = "Appuyez sur A : " .. (dest and dest.label or "Voyager")
            elseif nearby_fishing_spot and fishing_state == nil and has_item("Canne a peche") then
                banner_text = "Appuyez sur A : Pecher"
            end

            if banner_text then
                -- Boîte assez haute pour laisser de la place au texte de
                -- panneau/PNJ, qui peut faire plusieurs lignes une fois
                -- replié.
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

            love.graphics.print("Lieu : " .. config.label, 20, 20)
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
end

return room
