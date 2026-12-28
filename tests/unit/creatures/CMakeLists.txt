target_sources(crystalserver_ut PRIVATE
    npc_calculate_bag_cost_test.cpp
    combat/pvp_mode_test.cpp
    combat/bot_expert_pvp_test.cpp
    combat/bot_runaway_test.cpp
    combat/bot_partyloot_test.cpp
    combat/bot_flee_test.cpp
    combat/bot_fish_test.cpp
    combat/bot_resident_test.cpp
)

# Each of these brings its own short names into scope: not in one file with the others.
set_source_files_properties(
    combat/bot_expert_pvp_test.cpp
    combat/bot_runaway_test.cpp
    combat/bot_partyloot_test.cpp
    combat/bot_flee_test.cpp
    combat/bot_fish_test.cpp
    combat/bot_resident_test.cpp
    TARGET_DIRECTORY crystalserver_ut
    PROPERTIES SKIP_UNITY_BUILD_INCLUSION ON
)
