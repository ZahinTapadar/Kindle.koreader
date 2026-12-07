-- ./settings/bookends.lua
return {
    ["active_preset_filename"] = "cat_cozy.lua",
    ["bar_colors_promoted_to_per_bar"] = true,
    ["detached_state_recovery_done"] = true,
    ["dev_branch"] = "",
    ["enabled"] = true,
    ["font_face"] = "NotoSans-Regular.ttf",
    ["font_scale"] = 100,
    ["font_size"] = 14,
    ["last_install_source"] = "release",
    ["margin_bottom"] = 14,
    ["margin_left"] = 20,
    ["margin_right"] = 20,
    ["margin_top"] = 12,
    ["migrated"] = true,
    ["overlap_gap"] = 40,
    ["pos_bc"] = {
        ["line_bar_chapter_ticks"] = {
            [2] = "level1",
        },
        ["line_bar_height"] = {
            [2] = 12,
        },
        ["line_bar_style"] = {
            [2] = "rounded",
        },
        ["line_bar_type"] = {
            [2] = "book",
        },
        ["line_font_size"] = {
            [1] = 13,
            [2] = 12,
        },
        ["line_style"] = {
            [1] = "italic",
            [2] = "regular",
        },
        ["lines"] = {
            [1] = "— \xEE\xAB\xA8 Page %page_num of %page_count \xEE\xAB\xA8 —",
            [2] = "%bar{340}",
        },
    },
    ["pos_bl"] = {
        ["line_font_size"] = {
            [1] = 12,
            [2] = 12,
        },
        ["lines"] = {
            [1] = "\xEE\xAF\x84 %speed pg/hr",
            [2] = "\xEE\xAB\xA8 %session_time · %session_pages pg",
        },
    },
    ["pos_br"] = {
        ["line_font_size"] = {
            [1] = 12,
            [2] = 12,
        },
        ["lines"] = {
            [1] = "%chap_time_left in ch \xEE\x9E\xBD",
            [2] = "%book_time_left left \xEE\xA0\x9A",
        },
    },
    ["pos_tc"] = {
        ["line_font_size"] = {
            [1] = 16,
        },
        ["line_style"] = {
            [1] = "bold",
        },
        ["lines"] = {
            [1] = "[if:connected=yes]%wifi [/if]%time_12h",
        },
    },
    ["pos_tl"] = {
        ["line_font_size"] = {
            [1] = 13,
        },
        ["lines"] = {
            [1] = "\xEE\xA0\x9A %chap_title{300}",
        },
    },
    ["pos_tr"] = {
        ["line_bar_height"] = {
            [1] = 26,
        },
        ["line_bar_style"] = {
            [1] = "radial_hollow",
        },
        ["line_bar_type"] = {
            [1] = "book",
        },
        ["line_font_size"] = {
            [1] = 13,
        },
        ["lines"] = {
            [1] = "%book_pct  %bar{26}",
        },
    },
    ["preset_cycle"] = {
        [1] = "cat_cozy.lua",
        [2] = "basic_bookends.lua",
    },
    ["preset_manager_migration_done"] = true,
    ["progress_bar_1"] = {
        ["chapter_ticks"] = "off",
        ["enabled"] = false,
        ["height"] = 5,
        ["margin_left"] = 0,
        ["margin_right"] = 0,
        ["margin_v"] = 0,
        ["style"] = "solid",
        ["type"] = "book",
        ["v_anchor"] = "bottom",
    },
    ["schema_version"] = 5,
    ["skim_on_hold"] = true,
    ["stock_bar_disabled"] = true,
    ["truncation_priority"] = "center",
}
