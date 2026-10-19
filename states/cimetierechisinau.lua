-- Salle "Cimetière de Chisinau". Voir states/room.lua pour toute la logique
-- partagée entre les salles.
return require("states.room").create({
    map = "assets.lua.cimetierechisinau",
    label = "Cimetiere de Chisinau",
})
