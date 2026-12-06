# CLAUDE.md — Museum Game (3DS, LÖVE Potion 2.4.0)

Lis aussi [README.md](README.md) (specs 3DS, ajout de salle) et [assets/INSTRUCTIONS.md](assets/INSTRUCTIONS.md) (contraintes techniques 3DS).

## Répartition du travail

- **L'utilisateur fait les cartes** dans Tiled : `.tmx` dans `assets/maps/`, export Lua dans `assets/lua/<nom>.lua`, tilesets `.tsx`. Il lance `./scripts/build_textures.sh` (PNG → `.t3x`) et `./scripts/deploy_ftp.sh` (envoi sur la 3DS).
- **Claude fait les mécaniques** (code Lua). Objectif : que l'utilisateur passe un maximum de temps dans Tiled et un minimum dans le code. Toute nouvelle mécanique doit pouvoir se configurer depuis Tiled (noms d'objets, propriétés personnalisées) plutôt qu'en éditant du Lua.
- Quand l'utilisateur ajoute des cartes, Claude peut brancher les states et transports correspondants.

## Architecture (résumé)

- `main.lua` : globales, registres (`pickup_registry`, `dialog_registry`, `puzzle_registry`, `transport_registry`, `sound_registry`, `music_registry`), pêche, mots fléchés, sauvegarde, contrôles, écran de sortie.
- `states/room.lua` : fabrique `room.create({ map, label, music })` — tilesets, dessin avec culling, collisions, UI écran du bas.
- `states/<nom>.lua` : une salle = 5 lignes appelant la fabrique.
- Calque d'objets Tiled **"Collisions"** : chaque objet est solide ; son `name` le relie à un registre.
- Échelle x2 partout (tuile 16px → 32px, coordonnées objets ×2).

## Contraintes à respecter

- Pas de `newSpriteBatch` (absent en 2.4.0), pas de shaders, culling obligatoire.
- Textures ≤ 1024×1024. Charger les assets uniquement dans `load()`.
- Code commenté en français, dans le style existant. Tester aussi le fallback PC (clavier/souris, fenêtre 400×500).

## Journal d'avancement

À mettre à jour par Claude à la fin de chaque session de travail significative (date, ce qui a été fait, ce qui reste).

- **2026-12-06** — Prise de connaissance du projet. Salles branchées : `main`, `plagecherbourg`, `cimetierechisinau`. ~20 autres `.tmx` existent dans `assets/maps/` sans export Lua ni state (dinan, potagerduroi non suivis par git). Joueur = cercle vert. `conf.lua` vide. Remarque : le calque `TopLayer` de `main` est dessiné sous le joueur (toutes les tile layers sont dessinées avant lui).
  - Zoom caméra : `camera_zoom` (main.lua), 0.5 par défaut (vue large), bouton Y / touche Z bascule vers 1. Coordonnées monde inchangées (toujours x2).
  - Rendu : seules les lignes/colonnes visibles sont parcourues ; lookup gid→texture/quad précalculé ; `state.unload()` libère textures + carte au changement de salle.
  - Textures : seulement 4/383 `.t3x` existaient (cause probable des plantages). Toutes générées. `21_Beach_16x16.png` (512×2000, plage) découpé automatiquement en `_part_r_c` par `scripts/split_texture.swift`, recollé par `load_tileset` dans room.lua.
  - `deploy_ftp.sh` réécrit : build textures auto, découverte IP (cache `.3ds_ip`, scan /24 vérifié FTP), envoi incrémental (`.deploy_manifest`), 3 essais/fichier, n'envoie que les images des cartes exportées. 3DS : 192.168.100.73:5000 (ftpd).
  - À surveiller : performance sur vraie 3DS en zoom 0.5 (4× plus de tuiles dessinées) ; la plage charge 317 textures (beaucoup d'images "Singles").
  - Premier déploiement complet réussi (782 fichiers, ~12 min).
  - Pack payant LimeZu : `assets/tileset/` et `*.t3x` dans .gitignore, retirés de l'index (non commité). Le dépôt GitHub auteqia/museum est PUBLIC et l'historique contient encore les PNG : conseillé de le passer en privé ; purge d'historique seulement sur demande explicite.
  - Vision du jeu : ~40 cartes de lieux visités avec la personne à qui le jeu est offert. Dans chaque carte, un artefact à ramener au hall du musée central (affiché au mur et/ou remis au gardien qui dit une phrase). Pour l'instant seulement des extérieurs (Modern Exteriors).
  - Proposé (en attente) : musée = hub ; objets Tiled `spawn` / `sortie` / `artefact` (propriétés `nom`, `phrase`) ; apparence de l'artefact = sa tuile Tiled, réaffichée au musée ; carte ajoutée au jeu par simple export (plus de states/) ; carte modèle + script de vérification des cartes.
  - Proposé aussi : déplacer la configuration des registres vers les propriétés personnalisées Tiled (transports, dialogues, pickups, points de spawn) pour que l'ajout de contenu se fasse entièrement dans Tiled. En attente de validation.
