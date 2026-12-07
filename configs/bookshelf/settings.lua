-- ./settings/bookshelf/settings.lua
return {
    ["author_format"] = "first_last",
    ["aux_data_relocated_v3"] = true,
    ["bookshelf_fonts_seeded"] = true,
    ["bookshelf_rows"] = 1,
    ["bookshelf_ui_font"] = "RobotoCondensed-Regular.ttf",
    ["chip_flex_widths"] = true,
    ["fullscreen_module_items"] = {
        [1] = {
            ["at"] = {
                ["col"] = 5,
                ["h"] = 3,
                ["page"] = 1,
                ["row"] = 1,
                ["w"] = 2,
            },
            ["id"] = "hm_streak",
            ["module"] = "reading_streak",
            ["type"] = "module",
        },
        [2] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 2,
                ["page"] = 1,
                ["row"] = 6,
                ["w"] = 6,
            },
            ["id"] = "hm_goal",
            ["module"] = "reading_goal",
            ["type"] = "module",
        },
        [3] = {
            ["at"] = {
                ["col"] = 6,
                ["h"] = 2,
                ["page"] = 1,
                ["row"] = 4,
                ["w"] = 1,
            },
            ["id"] = "fsm1",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_05.png",
            ["type"] = "module",
        },
        [4] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 3,
                ["page"] = 1,
                ["row"] = 1,
                ["w"] = 1,
            },
            ["id"] = "fsm2",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_03.png",
            ["type"] = "module",
        },
        [5] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 2,
                ["page"] = 1,
                ["row"] = 4,
                ["w"] = 5,
            },
            ["id"] = "fsm6",
            ["module"] = "shelf",
            ["tab_id"] = "custom_1",
            ["type"] = "module",
        },
        [6] = {
            ["at"] = {
                ["col"] = 2,
                ["h"] = 2,
                ["page"] = 1,
                ["row"] = 1,
                ["w"] = 2,
            },
            ["id"] = "fsm8",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_04.png",
            ["type"] = "module",
        },
        [7] = {
            ["at"] = {
                ["col"] = 4,
                ["h"] = 3,
                ["page"] = 1,
                ["row"] = 1,
                ["w"] = 1,
            },
            ["id"] = "fsm9",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_02.png",
            ["type"] = "module",
        },
        [8] = {
            ["at"] = {
                ["col"] = 2,
                ["h"] = 1,
                ["page"] = 1,
                ["row"] = 3,
                ["w"] = 2,
            },
            ["id"] = "fsm10",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_01.png",
            ["type"] = "module",
        },
        [9] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 2,
                ["page"] = 2,
                ["row"] = 1,
                ["w"] = 2,
            },
            ["id"] = "fsm11",
            ["module"] = "roman_clock",
            ["type"] = "module",
        },
        [10] = {
            ["at"] = {
                ["col"] = 3,
                ["h"] = 2,
                ["page"] = 2,
                ["row"] = 1,
                ["w"] = 3,
            },
            ["id"] = "fsm12",
            ["module"] = "hourly_rhythm",
            ["type"] = "module",
        },
        [11] = {
            ["at"] = {
                ["col"] = 6,
                ["h"] = 2,
                ["page"] = 2,
                ["row"] = 1,
                ["w"] = 1,
            },
            ["id"] = "fsm13",
            ["module"] = "ornament",
            ["ornament"] = "Cats/cat_06.png",
            ["type"] = "module",
        },
        [12] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 2,
                ["page"] = 2,
                ["row"] = 3,
                ["w"] = 6,
            },
            ["id"] = "fsm14",
            ["module"] = "weekly_chart",
            ["type"] = "module",
        },
        [13] = {
            ["at"] = {
                ["col"] = 1,
                ["h"] = 3,
                ["page"] = 2,
                ["row"] = 5,
                ["w"] = 4,
            },
            ["id"] = "fsm15",
            ["module"] = "reading_heatmap",
            ["type"] = "module",
        },
        [14] = {
            ["at"] = {
                ["col"] = 5,
                ["h"] = 3,
                ["page"] = 2,
                ["row"] = 5,
                ["w"] = 2,
            },
            ["id"] = "fsm16",
            ["module"] = "artistic_clock",
            ["type"] = "module",
        },
    },
    ["fullscreen_module_next_id"] = 20,
    ["fullscreen_modules_seeded"] = true,
    ["group_label"] = "none",
    ["hero_module_items"] = {
        [1] = {
            ["id"] = "hm_clock",
            ["module"] = "analogue_clock",
            ["type"] = "module",
        },
    },
    ["hero_modules_seeded"] = true,
    ["hero_regions"] = {
        ["author"] = {
            ["alignment"] = "left",
            ["bold"] = false,
            ["font_face"] = "Caveat-Regular.ttf",
            ["font_size"] = 26,
            ["template"] = "%authors_short",
            ["uppercase"] = false,
        },
        ["description"] = {
            ["alignment"] = "left",
            ["bold"] = false,
            ["font_size"] = 16,
            ["template"] = "[if:rating]%rating · [/if]%description",
        },
        ["metadata"] = {
            ["alignment"] = "right",
            ["bold"] = true,
            ["font_size"] = 14,
            ["template"] = "[if:series]%series_name[if:series_num] / #%series_num[/if][/if]",
            ["uppercase"] = false,
        },
        ["progress"] = {
            ["alignment"] = "left",
            ["bar_style"] = "rounded",
            ["bold"] = true,
            ["font_size"] = 14,
            ["template"] = "%book_pct  %bar  [if:book_time_left]%book_time_left[/if]",
            ["uppercase"] = false,
        },
        ["status"] = {
            ["alignment"] = "right",
            ["bold"] = true,
            ["font_size"] = 14,
            ["template"] = "%time_12h %spacer  %disk[if:batt]  %batt_icon%batt[/if][if:light]  %light_icon%light_pct[/if]  %wifi_icon",
            ["uppercase"] = false,
        },
        ["tags"] = {
            ["disabled"] = false,
        },
        ["title"] = {
            ["alignment"] = "left",
            ["bold"] = false,
            ["font_face"] = "Inter-ExtraBold.ttf",
            ["font_size"] = 32,
            ["line_height"] = 0.05,
            ["template"] = "%title",
            ["uppercase"] = false,
        },
    },
    ["last_run_version"] = "6.7.0",
    ["library_theme"] = "plain",
    ["micro_fullscreen_button"] = true,
    ["micro_in_hero"] = false,
    ["micro_in_start_menu"] = true,
    ["migrated"] = true,
    ["module_grid_migrated_fullscreen"] = true,
    ["progress_page_count_enabled"] = true,
    ["pubdate_reader_version"] = 2,
    ["reader_footer_reserve"] = 34,
    ["reader_keys_moved"] = true,
    ["reader_status_h"] = 0,
    ["start_menu_items"] = {
        [1] = {
            ["id"] = "sm_quote",
            ["module"] = "quote_of_day",
            ["type"] = "module",
        },
        [2] = {
            ["action"] = {
                ["stats_calendar_view"] = true,
            },
            ["icon"] = "",
            ["id"] = "sm_cal",
            ["label"] = "Reading calendar",
            ["type"] = "action",
        },
        [3] = {
            ["action"] = {
                ["toggle_wifi"] = true,
            },
            ["icon"] = "",
            ["id"] = "sm_wifi",
            ["label"] = "Toggle Wi-Fi",
            ["type"] = "action",
        },
        [4] = {
            ["action"] = {
                ["night_mode"] = true,
            },
            ["icon"] = "",
            ["id"] = "sm_night",
            ["label"] = "Toggle night mode",
            ["type"] = "action",
        },
        [5] = {
            ["icon"] = "⚙",
            ["id"] = "sm_settings",
            ["internal"] = "settings",
            ["label"] = "Bookshelf menu",
            ["type"] = "action",
        },
        [6] = {
            ["icon"] = "",
            ["id"] = "sm_close",
            ["internal"] = "close",
            ["label"] = "Exit bookshelf",
            ["scope"] = "library",
            ["type"] = "action",
        },
        [7] = {
            ["icon"] = "",
            ["id"] = "sm_reader_home",
            ["label"] = "Close book",
            ["menu_path"] = {
                [1] = {
                    ["id"] = "filemanager",
                },
            },
            ["scope"] = "reader",
            ["type"] = "action",
        },
        [8] = {
            ["action"] = {
                ["suspend"] = true,
            },
            ["icon"] = "",
            ["id"] = "sm_sleep",
            ["label"] = "Sleep",
            ["type"] = "action",
        },
    },
    ["start_menu_seeded"] = true,
    ["tabs"] = {
        [1] = {
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "all",
            ["label"] = "Home",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "filename",
                    ["reverse"] = false,
                },
            },
            ["source"] = {
                ["kind"] = "all",
            },
            ["theme"] = "plain",
            ["view_mode"] = "covers",
        },
        [2] = {
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "recent",
            ["label"] = "Recent",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "last_opened",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "recent",
            },
            ["theme"] = "plain",
            ["view_mode"] = "covers",
        },
        [3] = {
            ["enabled"] = false,
            ["filter"] = {},
            ["id"] = "latest",
            ["label"] = "Latest",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "date_added",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "latest",
            },
        },
        [4] = {
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "series",
            ["label"] = "Series",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "series_name",
                    ["reverse"] = false,
                },
            },
            ["source"] = {
                ["kind"] = "series",
            },
            ["theme"] = "plain",
        },
        [5] = {
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "authors",
            ["label"] = "Authors",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "author_surname",
                    ["reverse"] = false,
                },
            },
            ["source"] = {
                ["kind"] = "authors",
            },
            ["theme"] = "plain",
        },
        [6] = {
            ["enabled"] = false,
            ["filter"] = {},
            ["id"] = "genres",
            ["label"] = "Genres",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "book_count",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "genres",
            },
        },
        [7] = {
            ["enabled"] = false,
            ["filter"] = {},
            ["id"] = "tags",
            ["label"] = "Tags",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "book_count",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "tags",
            },
        },
        [8] = {
            ["enabled"] = false,
            ["filter"] = {},
            ["id"] = "languages",
            ["label"] = "Languages",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "book_count",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "languages",
            },
        },
        [9] = {
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "favorites",
            ["label"] = "Favourites",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "date_added",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "favorites",
            },
            ["theme"] = "plain",
        },
        [10] = {
            ["card_only"] = true,
            ["enabled"] = true,
            ["filter"] = {},
            ["id"] = "custom_1",
            ["label"] = "Module shelf",
            ["sort_priority"] = {
                [1] = {
                    ["key"] = "last_opened",
                    ["reverse"] = true,
                },
            },
            ["source"] = {
                ["kind"] = "recent",
            },
        },
    },
    ["theme_edits"] = {
        ["plain"] = {
            ["keys"] = {},
            ["pieces"] = {
                ["Cats/cat_01.png"] = true,
                ["Cats/cat_02.png"] = true,
                ["Cats/cat_03.png"] = true,
                ["Cats/cat_04.png"] = true,
                ["Cats/cat_05.png"] = true,
                ["Cats/cat_06.png"] = true,
            },
            ["rev"] = 6,
        },
    },
    ["theme_model"] = 3,
    ["theme_used"] = {
        ["Cats"] = 1796576617,
        ["plain"] = 1796576896,
    },
    ["top_panel_rows_taken"] = 1,
    ["wallpaper_seeded"] = {
        [1] = "Leafy wallpaper.png",
    },
}
