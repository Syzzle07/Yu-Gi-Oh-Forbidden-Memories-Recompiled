-- The disc's names for what a card's numbers mean, as mod.json and the FM Editor write them.
local names = {
    types = {
        [0] = "Dragon", "Spellcaster", "Zombie", "Warrior", "Beast-Warrior", "Beast", "Winged Beast", "Fiend",
        "Fairy", "Insect", "Dinosaur", "Reptile", "Fish", "Sea Serpent", "Machine", "Thunder", "Aqua", "Pyro",
        "Rock", "Plant", "Magic", "Trap", "Ritual", "Equip",
    },
    attributes = {[0] = "Light", "Dark", "Earth", "Water", "Fire", "Wind"},
    stars = {
        [0] = "None", "Mars", "Jupiter", "Saturn", "Uranus", "Pluto", "Neptune", "Mercury", "Sun", "Moon", "Venus",
    },
    first_magic = 20, -- the types from here on are no monster's
    equip_type = 23,  -- the type of an equip card
}
return names
