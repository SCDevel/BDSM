-- The mod's page in the menu. Settings that do nothing right now are left out.

return function(options)
    return function(page)
        if page:tab("Difficulty") then
            page:heading("Presets")
            page:text("EASY, NORMAL and HARD change ammo, boxes and special ammo. NORMAL is how the mod comes.", true)
            page:presets()
        end
        if page:tab("Ammo") then
            page:heading("Ammo")
            page:option("limit_ammo")
            if options.limit_ammo then
                page:option("starting_magazines")
                page:option("min_magazines")
                page:option("max_magazines")
                page:heading("Ammo from zombies")
                page:text("Walk over a dead zombie to search it.", true)
                page:option("loot_ammo")
                if options.loot_ammo then
                    page:option("loot_chance")
                    page:option("loot_mode")
                end
            else
                page:text("Ammo is endless, as in the normal game.", true)
            end
        end
        if page:tab("Boxes") then
            page:heading("Mystery boxes")
            page:options("Mystery boxes")
            page:heading("Red boxes")
            page:option("red_boxes")
            if options.red_boxes then
                for _, key in ipairs({ "red_ammo", "red_first", "red_every", "red_guns" }) do page:option(key) end
            else
                page:text("Red boxes work like all the others.", true)
            end
        end
        if page:tab("Special ammo") then
            page:heading("Kinds in red boxes")
            page:options("Special ammo")
            page:heading("Strength")
            page:options("Special ammo strength")
        end
        if page:tab("Health") then
            page:heading("Only for you")
            page:option("zombie_health")
            if options.zombie_health then page:option("zombie_health_style") end
            page:option("mag_check_health")
        end
        if page:tab("Testing") then
            page:text("For trying things out. These count for all players in your game.", true)
            page:options("Testing")
        end
    end
end
