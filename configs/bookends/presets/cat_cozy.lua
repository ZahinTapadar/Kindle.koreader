-- Bookends preset: Cat Cozy
return {
    author = "kindle-koreader-setup",
    defaults = {
        font_face = "NotoSans-Regular.ttf",
        font_scale = 100,
        font_size = 14,
        margin_bottom = 14,
        margin_left = 20,
        margin_right = 20,
        margin_top = 12,
        overlap_gap = 40,
        truncation_priority = "center",
    },
    description = "Cat-themed editorial header & footer: chapter left, bold 12h clock center, radial progress right; speed, paw session, rounded bar & time left below",
    name = "Cat Cozy",
    positions = {
        bc = {
            line_font_size = {
                13,
                12,
            },
            line_style = {
                "italic",
                "regular",
            },
            line_bar_chapter_ticks = {
                [2] = "level1",
            },
            line_bar_height = {
                [2] = 12,
            },
            line_bar_style = {
                [2] = "rounded",
            },
            line_bar_type = {
                [2] = "book",
            },
            lines = {
                "— \xEE\xAB\xA8 Page %page_num of %page_count \xEE\xAB\xA8 —",
                "%bar{340}",
            },
        },
        bl = {
            line_font_size = {
                12,
                12,
            },
            lines = {
                "\xEE\xAF\x84 %speed pg/hr",
                "\xEE\xAB\xA8 %session_time · %session_pages pg",
            },
        },
        br = {
            line_font_size = {
                12,
                12,
            },
            lines = {
                "%chap_time_left in ch \xEE\x9E\xBD",
                "%book_time_left left \xEE\xA0\x9A",
            },
        },
        tc = {
            line_font_size = {
                16,
            },
            line_style = {
                "bold",
            },
            lines = {
                "[if:connected=yes]%wifi [/if]%time_12h",
            },
        },
        tl = {
            line_font_size = {
                13,
            },
            lines = {
                "\xEE\xA0\x9A %chap_title{300}",
            },
        },
        tr = {
            line_font_size = {
                13,
            },
            line_bar_height = {
                [1] = 26,
            },
            line_bar_style = {
                [1] = "radial_hollow",
            },
            line_bar_type = {
                [1] = "book",
            },
            lines = {
                "%book_pct  %bar{26}",
            },
        },
    },
    progress_bars = {
        {
            chapter_ticks = "off",
            enabled = false,
            height = 5,
            margin_left = 0,
            margin_right = 0,
            margin_v = 0,
            style = "solid",
            type = "book",
            v_anchor = "bottom",
        },
    },
}
