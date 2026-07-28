-- Salle "Zone principale" (carte de test pour les mécaniques du jeu).
-- Voir states/room.lua pour toute la logique partagée entre les salles.
return require("states.room").create({
    map = "assets.lua.main",
    label = "Zone principale",
})
