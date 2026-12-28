-- The special ammo that guns from red boxes can have.
local kinds = {}

-- A gun carries its place in this list, so keep the order. Each kind has a
-- switch in mod.toml, `ammo_` and its id.
kinds.list = {
    { id = "hollow", name = "Hollow point" },
    { id = "piercing", name = "Armor piercing" },
    { id = "incendiary", name = "Incendiary" },
    { id = "tracer", name = "Tracer" },
    { id = "cryogenic", name = "Cryogenic" },
}

-- The place of a random kind that is switched on, or nil if none is.
function kinds.choose(options)
    local on = {}
    for place, kind in ipairs(kinds.list) do
        if options["ammo_" .. kind.id] then on[#on + 1] = place end
    end
    if #on > 0 then return on[math.random(#on)] end
end

-- The place of the kind with this name, or nil. The first letters are enough.
function kinds.find(name)
    for place, kind in ipairs(kinds.list) do
        if name ~= "" and kind.id:sub(1, #name) == name:lower() then return place end
    end
end

return kinds
