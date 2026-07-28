-- Salle "Plage de Cherbourg". Voir states/room.lua pour toute la logique
-- partagée entre les salles.
return require("states.room").create({
    map = "assets.lua.plagecherbourg",
    label = "Plage de Cherbourg",
})
