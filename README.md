# Museum Game — Nintendo 3DS Homebrew (LÖVE Potion)

A 2D RPG/museum exploration game developed in Lua with LÖVE2D and LÖVE Potion (2.4.0), targeting the Nintendo 3DS.

Work in progress — core features are tested in the "main" map before being rolled out to every room.

## Tools

- LibreSprite (sprite creation)
- LÖVE2D framework + LÖVE Potion 2.4.0 (3DS port)
- Tiled (map editor)
- tex3ds (texture conversion for 3DS)
- VSCode

## 3DS Specifications & Constraints

### Screens

| Screen | Resolution | Usage |
|--------|-----------|-------|
| Top | 400x240 px | Main gameplay, camera follows player |
| Bottom | 320x240 px | UI, inventory, debug info, touch keyboard |

### Textures & Tilesets

- **Tile size:** 16x16 px (rendered at x2 scaling = 32x32 on screen)
- **Max texture size:** 1024x1024 px — `tex3ds` will fail on anything larger
- **Format:** PNG for source files. The 3DS needs a `.t3x` file next to each PNG — `./scripts/build_textures.sh` generates them (run automatically by `deploy_ftp.sh`)
- **In Tiled:** create one tileset per .png file. You can use multiple tilesets on a single map — the engine loads all of them automatically
- **Tileset pack:** Modern Exteriors 16x16 (LimeZu), stored in `assets/tileset/ME_Theme_Sorter_16x16/`
- Images larger than 1024x1024 are split automatically by `build_textures.sh` into `<name>_part_<row>_<col>.png`, and the engine stitches them back — nothing to change in Tiled
- Each tileset image = one texture loaded on the console: prefer large sheets over hundreds of single-object images when possible

## Deploying to the 3DS

1. On the 3DS: Wi-Fi on, launch **ftpd** (Homebrew Launcher), leave it open
2. On the Mac: `./scripts/deploy_ftp.sh`
   - builds textures, finds the 3DS automatically (or `./scripts/deploy_ftp.sh <ip>`), sends only changed files, retries failures
   - `--all` to resend everything

### Performance & Memory

- ~64 MB RAM available for homebrew
- Load assets (images, fonts, audio) once in `load()` — never in `update` or `draw` loops
- No shaders (`love.graphics.newShader` crashes on 3DS)
- Tile culling is built into `states/room.lua` — only visible tiles are drawn. Without this, large maps cause ARM exceptions

### Controls

- **3DS:** Circle Pad (movement), A (action), Y (zoom wide/close), D-pad, L/R, Start (save), Select (load), touch screen
- **PC fallback:** Arrow keys (movement), Space (A), Z (zoom), Escape (quit), S (save), L (load), mouse (touch)

## Adding a New Room

1. Design the map in Tiled with a "Collisions" object layer
2. Export as Lua to `assets/lua/<name>.lua`
3. Create `states/<name>.lua`:
   ```lua
   return require("states.room").create({
       map = "assets.lua.<name>",
       label = "Display Name",
   })
   ```
4. Add a `transport_registry` entry in `main.lua` to link it to other rooms
5. Run `./scripts/build_textures.sh` to generate `.t3x` files

### Tiled "Collisions" Layer — Object Names

Objects on the "Collisions" layer are detected automatically by `handle_collisions()`. Give them a name matching a registry in `main.lua`:

| Object name | Registry | Effect |
|-------------|----------|--------|
| (any wall/furniture) | — | Solid obstacle, blocks player |
| Key from `pickup_registry` | `pickup_registry` | Item the player can pick up with A |
| `phishing` | — | Fishing spot (not solid, player stands on it) |
| Key from `dialog_registry` | `dialog_registry` | NPC/panel, opens dialogue with A |
| Key from `puzzle_registry` | `puzzle_registry` | Mini-game (crossword), launches with A |
| Key from `transport_registry` | `transport_registry` | Door/path to another room, travel with A |

## Done

- Dual-screen rendering with camera + culling
- Scene/room system (generic room factory)
- Player movement (circle pad + keyboard)
- Collision engine (single-pass)
- Inventory + item pickups
- Fishing mini-game (probability-based, 10 fish species)
- NPC/panel dialogues
- Crossword mini-game with touch keyboard
- Room-to-room transport
- Sound system (SFX + music registries, graceful fallback)
- Save/load system
- Exit confirmation screen

## TODO

- Real player sprite (currently a green circle)
- Grid-based movement (Pokémon-style)
- Room transitions / animations
- Artifact exhibit room (items picked up from every room)
- Insect exhibit room
- Cinematics with animated assets
- Sound/music files (system is wired, files are placeholders)
- More mini-games (Undertale-style combat)
- Better bottom screen UI
