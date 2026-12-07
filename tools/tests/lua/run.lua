local testFiles = {
    "tools/tests/lua/test_animal_menu_cluster.lua",
    "tools/tests/lua/test_breeding_math.lua",
    "tools/tests/lua/test_pedigree_registry.lua",
    "tools/tests/lua/test_pedigree_serialization.lua",
    "tools/tests/lua/test_animal_id_migration_audit.lua",
    "tools/tests/lua/test_animal_history_registry.lua",
    "tools/tests/lua/test_animal_selection_display.lua",
    "tools/tests/lua/test_cattle_market.lua",
}

for _, path in ipairs(testFiles) do
    io.write("Running " .. path .. "\n")
    assert(loadfile(path))()
end

io.write("Lua domain tests passed\n")
