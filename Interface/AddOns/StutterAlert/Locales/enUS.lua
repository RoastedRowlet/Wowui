local _, ns = ...
local L = ns.L

-- Base locale, always loaded; British clients report enUS. Translations keep
-- every placeholder in the same order, never make a word agree with a number,
-- and leave slash commands, event names, ms, FPS and the addon name in English.

-- == General ==
L.ADDON_TITLE                  = "StutterAlert"
L.UNKNOWN_SOURCE               = "Unknown"
-- Versioned title used in the tooltip header and export dialog.
-- Format args: (1) addon title, (2) version string
L.TITLE_VERSION                = "%s v%s"

-- == Context Labels ==
L.CTX_CITY                     = "City"
-- Format arg: (1) one of the context labels below
L.CTX_WITH_COMBAT              = "%s (in combat)"
-- The five-man label has two forms. CTX_DUNGEON is used on retail, where the
-- bucket is mostly Mythic+; CTX_DUNGEON_PLAIN is used on the Classic clients,
-- which have no such mode. Constants.lua picks between them.
L.CTX_DUNGEON                  = "Dungeon / M+"
L.CTX_DUNGEON_PLAIN            = "Dungeon"
L.CTX_PVP                      = "PvP"
L.CTX_RAID                     = "Raid"
L.CTX_SCENARIO                 = "Scenario"
L.CTX_WORLD                    = "Open world"

-- == Cause Definitions ==
L.DEF_ADDON                    = "This addon did too much work while the game was drawing one frame."
L.DEF_ENGINE                   = "A single slow frame from the game itself, often loading a model or spell effect."
L.DEF_GC                       = "The game briefly paused to tidy up temporary memory your addons created (known as garbage collection). Small and occasional is normal."
L.DEF_LOADING                  = "You just zoned or moved somewhere new, and the game was streaming it in."
L.DEF_SUSTAINED                = "Your frames have been slow for a stretch, not just this one. That points at graphics settings or your PC."
L.DEF_UNCLEAR                  = "This frame ran long, but we couldn't pin it on your addons or a clear game cause."

-- == Overlay Headlines ==
-- Each cause has a short label and a _TIP shown under it in the tooltip.
L.HEADLINE_ENGINE              = "Engine spike"
L.HEADLINE_ENGINE_TIP          = "Game engine: usually nothing to do. If it repeats in one spot, the game is streaming assets there."
L.HEADLINE_GC                  = "Memory cleanup"
L.HEADLINE_GC_TIP              = "Memory cleanup: usually nothing. If it keeps happening, an addon may be wasteful - check Top Sources."
L.HEADLINE_LOADING             = "Zone loading"
L.HEADLINE_LOADING_TIP         = "Loading area: this is normal. Running WoW from a fast SSD makes these shorter."
L.HEADLINE_SUSTAINED           = "Sustained slowdown"
L.HEADLINE_SUSTAINED_TIP       = "Sustained slowdown: lower shadows, view distance, or effects, and close background apps."
L.HEADLINE_UNCLEAR             = "Cause unclear"
L.HEADLINE_UNCLEAR_TIP         = "Source unclear: nothing to change yet. Watch Recent and Top for a pattern."

-- == Menu Options ==
L.MENU_BANNERS                 = "Pop-up Banners"
L.MENU_BANNERS_ALL             = "All (live hitches + pull summaries)"
L.MENU_BANNERS_OFF             = "Off (only Lua error banners)"
L.MENU_BANNERS_SUMMARY         = "Pull summaries only"
L.MENU_CLEAR_HIST              = "Clear Hitch History"
L.MENU_COMPARTMENT             = "Show in Addon Compartment"
L.MENU_GROWTH_AUTO             = "Auto (Smart Docking)"
L.MENU_GROWTH_DIR              = "Banner Growth Direction"
L.MENU_GROWTH_LD               = "Grow Left & Down"
L.MENU_GROWTH_LU               = "Grow Left & Up"
L.MENU_GROWTH_RD               = "Grow Right & Down"
L.MENU_GROWTH_RU               = "Grow Right & Up"
L.MENU_LOCK                    = "Lock Position"
L.MENU_MINIMAP                 = "Show Minimap Button"
L.MENU_RESET                   = "Center of Screen"
L.MENU_DOCK                    = "Dock to Menu Bar"
L.MENU_ERROR_FLASH             = "Flash for Lua Errors"
L.MENU_ERRORS_SEEN             = "Mark Lua Errors as Seen"
L.MENU_ERRORS_IGNORE           = "Ignore Lua Errors From"
L.MENU_SIZE                    = "Button Size"
L.MENU_SIZE_DEFAULT            = "Default (Menu Size)"
L.MENU_SIZE_M                  = "Medium (64x64)"
L.MENU_SIZE_S                  = "Small (32x32)"
-- The addon's name. Not translated.
L.MENU_TITLE                   = "StutterAlert"
L.PREVIEW_MODE                 = "Preview Mode"

-- == Severity Levels ==
L.SEV_CALM                     = "Calm"
L.SEV_CRITICAL                 = "Critical"
L.SEV_ELEVATED                 = "Elevated"

-- == Slash Commands ==
L.SLASH_RESET                  = "Overlay moved to the middle of the screen - drag it where you want it."

-- == Post-pull Summary ==
-- Format args: (1) hitch count, (2) of those from addons, (3) from the game
L.SUMMARY_PULL                 = "Last pull  -  hitches: %d (addons %d, game %d)"
L.SUMMARY_PULL_CLEAN           = "Last pull: no stutters. Smooth."

-- == Tooltips ==
L.TT_ACTION_ADDON              = "- Addon hitches: Update, reconfigure, or disable repeat offenders."
L.TT_ACTION_ENGINE             = "- Game/engine hitches: usually a one-off as the game loads a model or effect. If it repeats in one spot, lower your graphics settings."
L.TT_ACTION_HEADER             = "How to improve performance:"
L.TT_CTX_COMBAT                = "in combat"
-- Format arg: (1) enemy nameplates on screen, always 5 or more
L.TT_CTX_ENEMIES               = "%d enemies"
-- Format arg: (1) world latency in ms
L.TT_CTX_LATENCY               = "world %d ms"
-- Format arg: (1) the conditions above, joined with LIST_SEP
L.TT_CTX_PREFIX                = "While this happened: %s"
L.TT_HINT_BANNERS_OFF          = "Pop-up banners are turned down. Monitoring is still running - right-click to change it."
L.TT_HINT_CLEAR                = "Shift Left-Click to clear history"
L.TT_HINT_LOCKED               = "Right-click to unlock it and move it."
L.TT_HINT_MENU                 = "Right-Click for menu"
L.TT_HINT_UNLOCKED             = "Drag it wherever you like. Right-click to lock it."
L.TT_HITCH_EXPLAIN             = "A 'hitch' is a single frame that took too long to render, causing a visible stutter."
-- Format arg: (1) number of Lua errors this session
L.TT_ERRORS_HEADER             = "Lua errors this session: %d"
-- Format arg: (1) one addon's error count
L.TT_ERRORS_COUNT              = "x%d"
-- Format arg: (1) addons with errors not named above
L.TT_ERRORS_MORE               = "Other addons with errors: %d"
L.TT_ERRORS_FLASHING           = "This is why the button is flashing red and green. To stop the flashing, right-click the button."
L.TT_ERRORS_HINT               = "To fix it, update the addon or turn it off in the AddOns list on the character screen, then log out and back in. Left-click and open the Addons tab to see which addon it is."
L.TT_ERRORS_BUGSACK            = "Clearing BugSack's list also stops the flashing."
L.TT_RECENT_HEADER             = "Recent hitches"
L.TT_RECENT_NONE               = "No hitches recorded yet."
-- Format args: (1) ms, (2) context label, (3) time ago string
L.TT_RECENT_RIGHT              = "%d ms  -  %s  -  %s"
-- Format args: (1) ms, (2) multiple of the addon's usual cost, (3) time ago string
L.TT_RECENT_RIGHT_MULT         = "%d ms  -  %dx usual  -  %s"
-- Format arg: (1) one of the SEV_* labels
L.TT_SEVERITY                  = "Severity: %s"
L.TT_THROTTLED                 = "Monitoring paused - frame rate is capped"
-- Format args: (1) the readable name of the setting that confirmed the cap
L.TT_THROTTLED_CVAR            = "Every frame is landing exactly on your %s limit, so nothing here is a stutter. Detection resumes on its own."
L.TT_THROTTLED_WHY             = "Every frame is the same length, which is a frame rate limit rather than a stutter. Detection resumes on its own."
-- Format arg: (1) hours / minutes / seconds. Abbreviated: the tooltip is narrow.
L.TT_TIME_HOUR                 = "%dh ago"
L.TT_TIME_MIN                  = "%dm ago"
L.TT_TIME_SEC                  = "%ds ago"
-- The addon's name. Not translated.
L.TT_TITLE                     = "StutterAlert"
L.TT_TOP_HEADER                = "Top stutter sources (since last cleared)"
-- Format args: (1) hitch count, (2) peak ms, (3) time ago string
L.TT_TOP_RIGHT                 = "hitches: %d  -  peak %d ms  -  %s"

-- == Granular Game Causes ==
L.HEADLINE_SCENE               = "Busy scene"
L.HEADLINE_SCENE_TIP           = "Busy scene: normal on big pulls or crowded hubs as the game loads unit models and effects. Lower view distance and effect density to ease it."
L.DEF_SCENE                    = "Lots of units appeared at once and the game loaded their models and effects in one frame. Common on big pulls or zoning into a crowd."

L.HEADLINE_COMBAT_FX           = "Combat effects"
L.HEADLINE_COMBAT_FX_TIP       = "Combat effects: spell visuals and particles loading mid-fight. Lower Spell Density, Particle Density, and Projected Textures to ease it."
L.DEF_COMBAT_FX                = "A spell effect, particle burst, or projected texture loaded during combat. Common on bosses and small packs."
L.HEADLINE_STREAMING           = "World streaming"
L.HEADLINE_STREAMING_TIP       = "World streaming: the game is loading terrain as you travel. A fast SSD helps most; lower View Distance to ease it."
L.DEF_STREAMING                = "The game streamed in terrain and textures as you moved into new ground. Common while flying or riding."

L.HEADLINE_GFX_CHANGE          = "Graphics restart"
L.HEADLINE_GFX_CHANGE_TIP      = "Graphics restart: changing a graphics or window setting makes the game rebuild its display. Expected, and it stops when the settings stop changing."
L.DEF_GFX_CHANGE               = "A graphics or window setting changed (graphics API, resolution, window size or mode), so the game rebuilt its display. Expected. Not your addons."

L.HEADLINE_WINDOW_LOAD         = "Window loading"
L.HEADLINE_WINDOW_LOAD_TIP     = "Window loading: the first time a window opens, the game loads its code. Later opens are quicker."
L.DEF_WINDOW_LOAD              = "Interface code loaded for the first time this session, usually because a window opened. Later opens are quicker."

L.HEADLINE_CLICK_UI            = "After a click"
L.HEADLINE_CLICK_UI_TIP        = "After a click: a window or the map did a lot of work when you clicked. The game could not name an addon, but addons that change that window can add to it."
L.DEF_CLICK_UI                 = "You clicked something just before, often the map or a window, and the interface did a lot of work in one frame. The game could not name an addon for it, but addons that change that window can still be part of it."
L.HEADLINE_PERF_TOOLTIP        = "Performance tooltip"
L.HEADLINE_PERF_TOOLTIP_TIP    = "Performance tooltip: the game's tooltip with your frame rate and latency checks every addon's memory about once a second while it is open."
L.DEF_PERF_TOOLTIP             = "You were hovering the menu bar button whose tooltip shows your frame rate and latency. While it is open, the game checks every addon's memory about once a second, and the more addons you have, the longer each check takes. It is the game's own check, not an addon."

-- == Toast Banners ==
-- Single banner. Format args: (1) source name, (2) milliseconds
L.TOAST_ONE                    = "%s  -  %d ms"
-- Coalesced banner (repeats of one source). Format args: (1) name, (2) count, (3) peak ms
L.TOAST_MANY                   = "%s  x%d  -  peak %d ms"
L.TOAST_LUA_ERROR              = "%s has a Lua error. Hover over the button for help."
L.TOAST_LUA_ERROR_UNKNOWN      = "Lua error: an addon is broken. Hover over the button for help."
L.TOAST_LUA_ERROR_GAME         = "Lua error in the game's own interface. Hover over the button for help."

-- == Last Pulls (tooltip) ==
L.TT_PULLS_HEADER              = "Last 5 pulls (this session)"
L.TT_PULLS_NONE                = "No pulls completed yet this session."
L.TT_PULL_CLEAN                = "Clean - no stutters"
-- Format args: (1) total hitches, (2) game-caused, (3) addon-caused, (4) worst frame ms
L.TT_PULL_LINE                 = "hitches: %d (game %d, addons %d)  -  worst %d ms"

-- == Post-pull Summary (additional) ==
-- Format args: (1) total hitches, (2) worst source title, (3) worst ms, (4) game-caused count
L.SUMMARY_PULL_WORST           = "Last pull  -  hitches: %d, worst %s %d ms (game: %d)"

-- == Tooltip hint (additional) ==
L.TT_HINT_EXPORT               = "Left-Click for the full report and advice"

-- == Export Report ==
-- Addon names, versions, event names and numbers pass through untranslated.
L.EXPORT_SCOPE                 = "Figures below cover everything since history was last cleared."
L.EXPORT_SECTION               = "== %s =="
-- Format args: (1) total hitches, (2) from addons, (3) from the game
L.EXPORT_TLDR                  = "Hitches recorded: %d  -  from addons: %d, from the game: %d."
L.EXPORT_GFX_LEFT_OUT          = "Of these, from changing graphics or window settings: %d. They are left out of the rate below and the advice."
L.EXPORT_TLDR_CLEAN            = "No hitches recorded. Smooth so far."
-- Format args: (1) addon title, (2) ms, (3) multiple of its usual cost
L.EXPORT_WORST                 = "%s was the worst addon  -  %d ms (%dx its usual cost)"
-- Format args: (1) addon title, (2) ms
L.EXPORT_WORST_NOMULT          = "%s was the worst addon  -  %d ms"
L.EXPORT_TOP_HEADER            = "Top addon sources:"
-- Format args: (1) addon title, (2) hitch count, (3) peak ms
L.EXPORT_TOP_LINE              = "  - %s  -  hitches: %d, peak %d ms"
L.EXPORT_CAUSES_HEADER         = "Game causes (no addon named):"
-- Format args: (1) cause label, (2) count
L.EXPORT_CAUSE_LINE            = "  - %s: %d"
-- Format arg: (1) ms
L.EXPORT_BASELINE              = "Typical frame time: %d ms"
L.EXPORT_SLOW_RATE             = "Slow frames: %.1f a minute (over twice your usual frame time but too short to count as stutters, so they are not listed)."
L.EXPORT_BASELINE_WARMING      = "Typical frame time: still measuring."
-- A single space: a blank closing line. Leave it untranslated.
L.EXPORT_FOOTER                = " "

-- == Advice Panel ==
-- Use the key names printed on this language's keyboards (German: Strg+C).
L.PANEL_REPORT_HEADER          = "Shareable report (Ctrl+C to copy)"
L.TAB_OVERVIEW                 = "Overview"
L.TAB_ADDONS                   = "Addons"
L.TAB_GAME                     = "Game & PC"
L.TAB_REPORT                   = "Share Report"
L.TAB_RECENT                   = "Recent"
L.ADVISE_WHY_HEADER            = "Why am I stuttering?"
L.ADVISE_WHAT_IS               = "A stutter (or 'hitch') is a moment where the game freezes for a split second because one frame took too long to draw. Times are in milliseconds (ms): 1000 ms is one second, and anything over 50 ms is a pause you can see."
L.ADVISE_VERDICT_NONE          = "No stutters recorded yet. Play for a bit, then check back here."
-- Format args: (1) game hitch count, (2) total
L.ADVISE_VERDICT_GAME          = "StutterAlert: for %d of the %d stutters it recorded, the game did not name any addon. That points at the game itself, but the game cannot see everything addons do, so they are not ruled out."
-- Format args: (1) addon hitch count, (2) total
L.ADVISE_VERDICT_ADDON         = "StutterAlert: %d of the %d stutters it recorded came from your addons. The Addons tab shows which ones."
-- Format arg: (1) patterns joined with LIST_SEP, e.g. "in combat, while travelling"
L.ADVISE_WHERE                = "They mostly happen: %s."
L.ADVISE_PAT_COMBAT            = "in combat"
L.ADVISE_PAT_TRAVEL            = "while travelling"
-- Format args: (1) zone and/or context joined with LIST_SEP, (2) its game stutters, (3) all game stutters
L.ADVISE_PLACE                 = "Where stutters not from addons happen most: %s (%d of %d)."
L.ADVISE_GFX_LEFT_OUT          = "Not counted above, from changing graphics or window settings: %d. The game rebuilds its display each time, which is expected."
L.ADVISE_PC_HEADROOM           = "Right now most frames wait on your %d FPS limit, so your PC has power to spare. The stutters are separate pauses, not a slow PC."
L.ADVISE_CAUSE_HEADER          = "What's causing them"
L.ADVISE_TRY_HEADER            = "What you can try"
L.ADVISE_RAID_NOTE             = "Your spikes cluster in raids, so the values below are your raid graphics settings."
L.ADVISE_SETTINGS_OK           = "Your graphics settings already look modest. Remaining spikes are likely hardware, drivers, or asset streaming - not settings you can change here."
L.ADVISE_TOO_FEW               = "Too few stutters of one kind to point at a setting yet. Keep playing: StutterAlert suggests settings once a pattern shows."
L.ADVISE_API_HEADER             = "Graphics API"
-- Panel only.
L.ADVISE_API_EXPLAIN            = "Stutters not caused by addons, and slow frames, counted for each graphics API you play on. A slow frame takes over twice your usual frame time but is too short to count as a stutter."
-- Format args: (1) API, (2) stutters per hour, (3) slow frames per minute, (4) minutes played
L.ADVISE_API_LINE               = "%s  -  stutters not from addons per hour: %.1f, slow frames per minute: %.1f, minutes: %d"
-- As ADVISE_API_LINE, for the API in use now.
L.ADVISE_API_LINE_NOW           = "%s (in use)  -  stutters not from addons per hour: %.1f, slow frames per minute: %.1f, minutes: %d"
-- Format args: (1) API, (2) minutes played. Before the comparison minimum.
L.ADVISE_API_SHORT              = "%s  -  minutes: %d, not enough yet to compare"
-- As ADVISE_API_SHORT, for the API in use now.
L.ADVISE_API_SHORT_NOW          = "%s (in use)  -  minutes: %d, not enough yet to compare"
L.ADVISE_SLOW_NOTE             = "That is %.1f slow frames a minute: frames over twice your usual frame time, too short to count as stutters. Many of them can make the game feel uneven even with few stutters."
-- Format arg: (1) the other API
L.ADVISE_API_TRY                = "To see whether the graphics API matters on this PC, play a session on %s: change Graphics API in the game's System options, under Advanced. StutterAlert will compare the two."
-- Format args: (1) API, (2) minutes still needed
L.ADVISE_API_NEED               = "Play more on %s to compare. Minutes still needed: %d"
-- Format arg: (1) the API with fewer stutters
L.ADVISE_API_BETTER             = "Fewer stutters on %s on this PC. Keep it if the game also feels smoother."
-- Format arg: (1) the API with fewer slow frames
L.ADVISE_API_BETTER_SLOW        = "Fewer slow frames on %s on this PC. Keep it if the game also feels smoother."
L.ADVISE_API_SAME               = "No clear difference between them on this PC."
L.ADVISE_API_LIMIT              = "StutterAlert times how long the game takes to make each frame, not how evenly frames reach your screen. If one feels worse with no difference here, go by what you see."
-- Format args: (1) setting name, (2) its value as the game menu words it
L.ADVISE_SLIDER                = "Lower %s - currently %s"
-- Format arg: (1) setting name
L.ADVISE_TOGGLE                = "Turn off %s (currently on)"
L.ADVISE_CHANGE_WHERE          = "Change these in the game menu: System > Graphics (and Advanced)."
L.ADVISE_AIO                   = "%s also lists every game setting."
L.ADVISE_ERRORS_HEADER         = "An addon is broken"
L.ADVISE_ERRORS_GAME_HEADER    = "The game's own interface has errors"
L.ADVISE_ERROR_LINE            = "%s  -  Lua errors: %d"
L.ADVISE_ERRORS_FIX            = "Update it, or turn it off in the AddOns list on the character screen, then log out and back in. The Addons tab shows the error itself."

-- Per-cause plain-language tips (shown above the setting suggestions)
L.ADVISE_TIP_COMBAT_FX         = "Combat loads spell and particle effects. The settings below cut that clutter the most."
L.ADVISE_TIP_SCENE             = "Big pulls and crowds load many models at once. Particle Density and View Distance ease it most."
L.ADVISE_TIP_STREAMING         = "Travelling streams the world from disk. An SSD helps most; lower View Distance so the game streams less at once."
L.ADVISE_TIP_SUSTAINED         = "Your frames are broadly slow, not just spiking. Lower the heaviest settings and close background apps (browsers, Discord overlay)."
L.ADVISE_TIP_ENGINE            = "These are isolated one-off frames as the game loads a model or effect. Often normal; the settings below reduce how often they happen."
L.ADVISE_TIP_GC                = "Frequent memory cleanups usually mean a wasteful addon. Check Top addon sources on the Addons tab."
L.ADVISE_TIP_LOADING           = "Loading spikes are normal. A fast SSD shortens them; nothing else to change."
L.ADVISE_TIP_GFX_CHANGE        = "Most of these came from changing graphics or window settings, which makes the game rebuild its display. Nothing to fix: they stop when the settings stop changing."
L.ADVISE_TIP_WINDOW_LOAD       = "Most of these came from windows opening for the first time, when the game loads their code. Later opens are quicker, so there is nothing to change."
L.ADVISE_TIP_CLICK_UI          = "Most of these came right after a click, when a window or the map did a lot of work at once. The game could not name an addon, but addons that change those windows can add to it. To find out, play one session with them turned off and compare. The windows are listed above."
L.ADVISE_TIP_PERF_TOOLTIP      = "Most of these came while the game's frame rate and latency tooltip was open on the menu bar. It checks every addon's memory about once a second, and each check can stutter. Move the mouse off that button when you are done reading it."
L.ADVISE_CLOCK_HEADER          = "Stutters on a timer"
L.ADVISE_CLOCK_LINE            = "Stutters and slow frames with no addon or known cause behind them came about every %.1f s (%d of the last %d gaps matched, last seen %s)."
L.ADVISE_CLOCK_TIP             = "A steady timer like this often comes from outside the game: an overlay or recording feature (Discord, NVIDIA, Steam, Xbox Game Bar), RGB or mouse software, or a second monitor or TV the graphics card keeps checking. Close or unplug them one at a time and see whether the pattern stops."

-- == Units and shared fragments ==
-- Format arg: (1) kilobytes
L.UNIT_KB                      = "%d KB"
-- Format arg: (1) megabytes
L.UNIT_MB                      = "%.1f MB"
-- Separator used when joining short phrases into one list.
L.LIST_SEP                     = ", "
-- Durations. Format args: (1) hours, (2) minutes / (1) minutes / (1) seconds
L.DUR_HM                       = "%dh %dm"
L.DUR_M                        = "%dm"
L.DUR_S                        = "%ds"

-- == Allocation buckets ==
-- How much Lua memory a hitching frame allocated. Large means the addon was
-- computing (building tables, serializing); none means it was waiting on the game.
L.ALLOC_NONE                   = "allocating almost nothing"
L.ALLOC_SMALL                  = "allocating a little memory"
L.ALLOC_MEDIUM                 = "allocating a few MB"
L.ALLOC_LARGE                  = "allocating a lot of memory"

-- == Export Report: detail ==
-- Used only on a client whose project we have no name for.
-- Format args: (1) client version, (2) build number
L.EXPORT_CLIENT                = "Client %s (build %s)"
-- The normal client line, naming the game so a pasted report is unambiguous.
-- Format args: (1) game name, (2) client version, (3) build number
L.EXPORT_CLIENT_FLAVOR         = "Client %s %s (build %s)"
-- Format args: (1) build date, (2) interface number, (3) locale code, (4) region code
L.EXPORT_CLIENT_MORE           = "Build date: %s  -  interface: %s  -  game language: %s  -  region: %s"
-- Format args: (1) local date and time, (2) UTC offset such as +13:00
L.EXPORT_CREATED               = "Report created: %s (UTC%s)"
-- Turns a raw hitch count into a rate. Format args: (1) duration, (2) per minute
L.EXPORT_SPAN                  = "Measured across %s of play  -  about %.1f a minute."
-- Format args: (1) duration string
L.EXPORT_THROTTLED             = "A further %s is not counted above: the frame rate was capped (window in the background, or a set FPS limit), so nothing was measured."
-- Format args: (1) the capped frame rate, (2) the readable name of the setting
L.EXPORT_BASELINE_CAP          = "Note: your frame rate is limited to %d (%s). That sets the floor here, and no graphics setting below can raise it - change the limit itself."
L.EXPORT_CHRONIC_HEADER        = "Constant addon cost (spent every frame, stutter or not):"
-- Format arg: (1) milliseconds per frame
L.EXPORT_CHRONIC_TOTAL         = "  All addons together: about %.2f ms of every frame."
L.COST_EXPLAIN                 = "Every frame and In combat: the milliseconds each addon used per frame, on average, this session. Stutters and Worst come from StutterAlert's history. Memory was measured at the last loading screen. Click a column to sort. An addon built on a shared library can have its time counted under another addon."
L.COST_COL_ADDON               = "Addon"
L.COST_COL_FRAME               = "Every frame"
L.COST_COL_COMBAT              = "In combat"
L.COST_COL_STUTTERS            = "Stutters"
L.COST_COL_WORST               = "Worst"
L.COST_COL_MEMORY              = "Memory"
L.COST_COL_VERSION             = "Version"
L.COST_COL_INTERFACE           = "Interface"
L.COST_NAME_FULL               = "%s (%s)"
L.COST_OUTDATED_NOTE           = "Red rows are out of date: made for an older version of the game. They may still work, but check for an update."
L.ATTN_TOGGLE                   = "Only addons that need attention (%d of %d)"
L.ATTN_CHIP                     = "Out of date"
L.ATTN_HIDDEN                   = "Hidden addons: %d. They have no stutters, no Lua errors and are up to date. Untick the box above to see every addon."
L.ATTN_NONE                     = "No addon needs attention: none have stuttered, had Lua errors or are out of date. Untick the box above to see every addon."
L.ATTN_TIP_TITLE                = "Only addons that need attention"
L.ATTN_TIP                      = "Shows only the addons worth a look: ones that stuttered, had Lua errors or blocked actions, or are out of date. Untick it to see every loaded addon. The Share Report lists only these addons, ticked or not."
L.CLEAR_BUTTON                  = "Clear History"
L.CLEAR_TIP                     = "Deletes every stutter StutterAlert has saved, so counting starts fresh. Useful after you remove or update an addon. Memory figures come back at the next loading screen. Lua errors are not cleared: they come from the game's own list."
L.CLEAR_TIP_SHIFT               = "Same as Shift Left-Click on the StutterAlert button."
L.COPY_BUTTON                   = "Copy Page"
L.COPY_TIP                      = "Shows this tab as plain text, to paste into Discord or a forum. Much shorter than the Share Report, which has every tab."
L.COPY_HEADER                   = "%s as plain text (Ctrl+C to copy)"
L.COST_OUTDATED_TAG            = "out of date"
L.COST_ACE_NOTE                = "Ace3 addons can show little or no every-frame time even when busy: the game often charges their work to no addon, or to another Ace3 addon. A 0.00 ms there does not mean the addon costs nothing."
L.COST_NAMED_TAG               = "named in stutter details: %d"
L.COST_MS                      = "%s ms"
L.COST_LINE                    = "  - %s: every frame %s, in combat %s, stutters: %s, worst: %s, memory: %s, version: %s, interface: %s"
L.LUAMEM_HEADER                = "Lua memory (all addons and the game's interface, this session):"
L.LUAMEM_EXPLAIN               = "Addons keep their data in Lua memory. Making a lot of new data makes the game clean up more often, and a cleanup can cause a stutter. Memory that keeps climbing can mean an addon is leaking."
L.LUAMEM_NOW                   = "  In use now: %s"
L.LUAMEM_RATE                  = "  New data made: about %s a minute (last minute: %s)"
L.LUAMEM_KEPT                  = "  Lowest point in a minute: %s at the start, %s now (%s)"
-- Format args: (1) addon title, (2) version, (3) hitch count, (4) peak ms
L.EXPORT_TOP_LINE_VER          = "  - %s (%s)  -  hitches: %d, peak %d ms"
-- The detail lines below are indented six spaces, under their EXPORT_TOP_LINE.
-- Keep the indent.
-- Format arg: (1) "Context xN" items joined with LIST_SEP
L.EXPORT_D_WHERE               = "      Where: %s"
-- Format args: (1) context label, (2) count
L.EXPORT_D_CTX                 = "%s x%d"
-- Format arg: (1) percent of the frame taken by this addon. %% is a literal %.
L.EXPORT_D_SHARE               = "      At its worst it was %d%% of the whole frame"
-- Used when the addon's measured time meets or exceeds the measured frame length.
L.EXPORT_D_SHARE_ALL           = "      At its worst it accounted for essentially the whole frame"
-- Shown when a shared library package is the named culprit.
L.EXPORT_D_LIBRARY             = "      This is a shared library package - the cost belongs to whichever addon called into it, which the game does not let us identify"
-- Format arg: (1) host addon title
L.EXPORT_D_LIBRARY_HOST        = "      %s ships this shared library package - the cost belongs to whichever addon called into it"
L.EXPORT_TOTALS_HEADER         = "Stutter totals:"
L.EXPORT_D_ACE_HOST            = "      Ace3 addons loaded (any of them can be counted there): %s"
L.RECENT_SHARED_NOTE            = "Unknown addon (shared library): the game could not tell which addon caused this, because many addons share one library. Hover over the row for what is known."
L.ACE_MORE                     = "+%d"
L.CAUSE_SHARED_GROUP           = "Unknown addon (shared library)"
L.EXPORT_D_CLICKED             = "      Clicked just before (frame name): %s"
L.RECENT_CLICKED               = "Clicked just before: %s"
L.RECENT_CLICK_CELL             = "Click: %s"
L.TIP_CLICKED_HEAD              = "Clicked just before"
L.CAUSE_BY_CLICK                = "%s (by click)"
L.CLICK_NAMED_NOTE              = "The game could not name an addon for this stutter. The window's name starts with %s, a loaded addon, so StutterAlert named it."
L.EXPORT_D_BY_CLICK             = "      Named by the window clicked just before: %s"
L.ADVISE_CLICK_LINE_ADDON       = "%s: window %s  -  stutters: %d, worst: %d ms"
L.RECENT_CLICK_NOTE             = "(by click): the game could not name an addon, so StutterAlert named the addon whose window you clicked just before. Hover over the row to see the window."
L.CLICKED_HINT                  = "A window's name usually starts with the name of the addon that made it, so that addon is the first place to look."
L.TIP_ACE_HEAD                  = "Listening to %s through Ace3"
L.TIP_LUA_HEAD                 = "Lua data made on that frame"
L.TIP_LUA_NOTE                 = "Interface code (addons or the game's own windows) made this much new Lua data. The game engine makes almost none, so a large amount points at interface work."
L.ADVISE_CLICK_HEADER           = "Stutters right after a click"
L.ADVISE_CLICK_EXPLAIN          = "The game could not name an addon for these stutters, but each came right after you clicked the window shown. When a window's name starts with a loaded addon's name, StutterAlert names that addon (by click). Otherwise the window is listed so you know where to look."
L.ADVISE_CLICK_LINE             = "%s  -  stutters: %d, worst: %d ms"
L.ACE_LISTENING                = "Ace3 listeners for %s: %s"
L.ACE_SHORT                    = "%s (Ace3: %s)"
L.ACE_UNNAMED                  = "%d unnamed"
L.ACE_COUNT                    = "%s x%d"
L.EXPORT_D_ACE_LISTENERS       = "      Listening through Ace3 to the events on these stutters: %s"
L.RECENT_ACE_NOTE              = "Ace3: the addons that were listening to that event through the shared Ace3 library. It shows who could have done the work, not proof on its own. Hover over a row to see everything."
-- Format arg: (1) multiple of its normal cost
L.EXPORT_D_MULT                = "      Peak was %dx its normal cost"
-- Format arg: (1) formatted size
L.EXPORT_D_ALLOC               = "      Allocated %s on that frame"
-- Format arg: (1) seconds
L.EXPORT_D_PERIOD              = "      Regular rhythm: roughly every %d s (suggests a timer)"
-- The client's own counter, so it can exceed StutterAlert's peak.
-- Format args: (1) times over 100 ms, (2) over 500 ms
L.EXPORT_D_OVER                = "      Game's own session counter  -  frames over 100 ms: %d, over 500 ms: %d"
-- Shown when that counter is far above our own hitch count.
L.EXPORT_D_OVER_NOTE           = "      (the client counts the whole session including loading screens, which StutterAlert excludes)"
-- Format args: (1) other addon title, (2) count
L.EXPORT_D_CO                  = "      %s often spiked at the same moment (x%d) - likely one shared trigger"
-- Format args: (1) first version seen, (2) last version seen
L.EXPORT_D_VER_SPAN            = "      Recorded across versions %s to %s"
-- Format args: (1) version at the time, (2) version installed now
L.EXPORT_D_VER_NOW             = "      Recorded on %s; you now run %s"
-- Format arg: (1) list of EXPORT_D_VER_ENTRY joined with LIST_SEP
L.EXPORT_D_VER_COUNTS          = "      Stutters by version: %s"
-- Format args: (1) version, (2) count
L.EXPORT_D_VER_ENTRY           = "%s x%d"
-- Format args: (1) version installed now, (2) count, often 0
L.EXPORT_D_VER_ENTRY_LIVE      = "%s x%d (installed now)"
-- Stutters recorded before versions were counted, or on versions dropped from the list.
L.EXPORT_D_VER_OTHER           = "      Older stutters with no version count: %d"
-- Format arg: (1) formatted size
L.EXPORT_D_MEM                 = "      Memory in use: %s"
-- Format args: (1) formatted size, (2) formatted growth
L.EXPORT_D_MEM_GROW            = "      Memory in use: %s (grew %s since the last check)"
-- Format args: (1) matching hitches, (2) total hitches, (3) joined pattern
L.EXPORT_D_SIG                 = "      %d of %d shared one pattern: %s"
-- Used when every hitch matched, which can be a single one, so no count.
-- Format arg: (1) joined pattern
L.EXPORT_D_SIG_ALL             = "      Every hitch shared one pattern: %s"
L.EXPORT_SIG_COMBAT            = "in combat"
L.EXPORT_SIG_CALM              = "out of combat"
-- Event names are technical identifiers and stay untranslated on purpose:
-- they are what an addon author greps for. Format arg: (1) event name
L.EXPORT_SIG_EVENT             = "triggered by %s"

-- == Export Report: events ==
-- Format arg: (1) "EVENT xN" items joined with LIST_SEP
L.EXPORT_D_EV_PEAK             = "      Events on that frame: %s"
-- Format args: (1) event name, (2) count
L.EXPORT_D_EV_ITEM             = "%s x%d"
-- Format args: (1) hitches it fired on, (2) total hitches, (3) event name
L.EXPORT_D_EV_COMMON           = "      Most common event (%d of %d): %s"
-- Format args: (1) addon message prefix, (2) count
L.EXPORT_D_EV_PREFIX           = "      Addon traffic: messages tagged %s (x%d)"
-- Format arg: (1) how many further events fired past the per-frame cap
L.EXPORT_D_EV_BURST            = "      Further events on that frame: %d  -  an event burst"
-- No events at all means the work was not a reaction to one.
L.EXPORT_D_EV_NONE             = "      No events fired on that frame - the work came from an OnUpdate or a timer"

-- == Export Report: system ==
-- Format arg: (1) graphics card names, joined with LIST_SEP
L.EXPORT_SYS_GPU               = "Graphics card: %s"
-- A card the client reports as low-power. Format arg: (1) card name
L.EXPORT_SYS_INTEGRATED        = "%s (integrated)"
-- Format args: (1) width, (2) height, (3) render scale percent. %% is a literal %.
L.EXPORT_SYS_DISPLAY           = "Game window: %dx%d, render scale %d%%"
-- Format args: (1) width, (2) height
L.EXPORT_SYS_DISPLAY_NOSCALE   = "Game window: %dx%d"
L.EXPORT_SYS_MODE              = "Display mode: %s"
L.EXPORT_SYS_MODE_ON           = "Display mode: %s, on a %s monitor"
L.DISPLAY_WINDOWED             = "Windowed"
L.DISPLAY_FULLSCREEN           = "Fullscreen"
L.EXPORT_SYS_MONITORS          = "Monitors connected: %d"
L.SYS_MONITORS_NOTE            = "More than one monitor is connected. For some players a second screen, especially one with a different refresh rate, causes stutter. To check, play one session with only the game's monitor connected."
L.SYS_DRIVER_NOTE              = "G-Sync, FreeSync and the settings in the NVIDIA or AMD app cannot be seen by addons. If you use them, mention it when you share this report."
-- Shown only when the player forced one. Format arg: (1) API name, e.g. D3D11
L.EXPORT_SYS_API               = "Graphics API: %s"
L.API_D3D11                     = "DirectX 11"
L.API_D3D12                     = "DirectX 12"
-- Format arg: (1) the API running, e.g. DirectX 12, when the setting is Auto
L.EXPORT_SYS_API_AUTO           = "Graphics API: Auto (%s)"
-- Format args: (1) API running now, (2) API chosen, used after a restart
L.EXPORT_SYS_API_PENDING        = "Graphics API: %s (changes to %s after a restart)"
L.EXPORT_GFX_HEADER            = "Graphics settings:"
-- Format args: (1) the game's setting name, (2) its value as the menu shows it
L.EXPORT_GFX_LINE              = "  %s: %s"
L.EXPORT_GFX_MARK              = "%s  (lowering this may help, see Overview)"
-- Format args: (1) setting name, (2) world value, (3) raid value
L.EXPORT_GFX_LINE_RAID         = "  %s: %s (raid: %s)"
-- Format arg: (1) EXPORT_SYS_LIMIT items joined with LIST_SEP
L.EXPORT_SYS_LIMITS            = "Frame limits: %s"
L.EXPORT_SYS_LIMITS_NONE       = "Frame limits: none"
-- Format args: (1) setting name, (2) FPS
L.EXPORT_SYS_LIMIT             = "%s %d"
L.EXPORT_SYS_MAC               = "Running on macOS"
-- Format args: (1) home latency ms, (2) world latency ms
L.EXPORT_SYS_LATENCY           = "Latency: home %d ms, world %d ms"
-- Format args: (1) usual world latency ms, (2) hitches with high latency, (3) hitches checked
L.EXPORT_LATENCY_HIGH          = "Network: world latency was well above your usual %d ms on most hitches (%d of %d). After a lag spike the game can process the backlog in a single frame."
-- Format args: (1) hitches while logging, (2) hitches checked
L.EXPORT_COMBATLOG             = "The combat log was being written to disk during hitches (%d of %d)."
-- Same, when Advanced Combat Logging is on. Format args as EXPORT_COMBATLOG.
L.EXPORT_COMBATLOG_ADV         = "The combat log was being written to disk during hitches (%d of %d), with Advanced Combat Logging on."
-- The game folder is named differently per client, so name the Logs folder by
-- what sits beside it.
L.EXPORT_GXLOG                 = "For CPU, memory and driver details, also attach gx.log from the Logs folder in your game folder (next to Interface)."
-- Format arg: (1) number of loaded addons
L.EXPORT_ADDONS_HEADER         = "Loaded addons (%d):"
L.EXPORT_ATTN_ONLY              = "Listed: %d that need attention (stutters, Lua errors, blocked actions or out of date). Left out: %d."
L.EXPORT_ATTN_NAMED            = "Also listed: addons named as Ace3 listeners in stutter details. That shows who could have done the work, not proof on its own."
L.EXPORT_OUTDATED_ON           = "'Load out of date AddOns' is on. The game loads addons built for an older version; they are marked out of date below."
L.ADDONS_LIST_EXPLAIN          = "Every addon running right now. Developers ask for this list first, because two addons can clash."
L.EXPORT_RECENT_HEADER         = "Recent stutters:"
L.RECENT_EXPLAIN               = "Each row is one stutter: when it happened, how long the game froze, what caused it, where you were, and the game event on that frame. Click a column to sort."
-- Format args: (1) date and time, (2) stutter ms, (3) addon or game cause, (4) where and event, joined with LIST_SEP
L.RECENT_LINE                  = "  %s  -  %s  -  %s  -  %s"
L.RECENT_COL_WHEN              = "When"
L.RECENT_COL_STUTTER           = "Stutter"
L.RECENT_COL_CAUSE             = "Cause"
L.RECENT_COL_WHERE             = "Where"
L.RECENT_COL_EVENT             = "Event"
-- Format arg: (1) nameplates on screen
L.EXPORT_RECENT_PLATES         = "nameplates: %d"
-- Format arg: (1) game event name, left in English
L.EXPORT_RECENT_EVENT          = "event %s"
L.RECENT_LUA                   = "Lua data made: %s"
L.EXPORT_RECENT_NONE           = "  None yet."
L.EXPORT_ERRORS_HEADER         = "Lua errors this session (an addon's code broke):"
L.ERRORS_EXPLAIN               = "A Lua error means part of an addon stopped working. Errors can freeze the game for a moment, and usually mean the addon needs an update."
L.ERRORS_FLASHING_NOTE         = "While there are new errors, the StutterAlert button flashes red and green. To fix them, update the addon below or turn it off in the AddOns list on the character screen, then log out and back in. To only stop the flashing, hover over the button."
-- Format args: (1) addon, (2) count, (3) month-day time of the last one, (4) its first error text
L.EXPORT_ERROR_LINE            = "  %s  -  x%d, last at %s: %s"
L.EXPORT_ERRORS_BUGGRABBER     = "  Taken from BugGrabber's list for this session."
L.EXPORT_ERRORS_GAMELIST       = "  Taken from the game's own error list for this session."
L.EXPORT_BLOCKED_HEADER        = "Blocked actions (an addon tried something the game does not allow):"
-- Format args: (1) addon, (2) count, (3) the blocked function
L.EXPORT_BLOCKED_LINE          = "  %s  -  x%d: %s"
L.ERRORS_UNKNOWN               = "Unknown source"
L.ERRORS_GAME_UI               = "The game's own interface"
L.ERRORS_IGNORED_TAG           = "%s (ignored)"
L.ERRORS_GAME_HINT             = "These errors are in the game's own interface and name no addon. An addon usually sets them off: the file name in the error shows which window broke, so try turning off the addons that change that window, then log out and back in."

-- CVar display names, a fallback: GraphicsInfo.lua uses the game's own strings
-- where the client has them. Match the options-menu wording in each language.
L.CVAR_MAX_FPS                 = "Max Foreground FPS"
L.CVAR_MAX_FPS_BK              = "Max Background FPS"
L.CVAR_VIEW_DISTANCE           = "View Distance"
L.CVAR_ENV_DETAIL              = "Environment Detail"
L.CVAR_GROUND_CLUTTER          = "Ground Clutter"
L.CVAR_SHADOW                  = "Shadow Quality"
L.CVAR_LIQUID                  = "Liquid Detail"
L.CVAR_SUNSHAFTS               = "Sunshafts"
L.CVAR_PARTICLE                = "Particle Density"
L.CVAR_SSAO                    = "SSAO"
L.CVAR_DEPTH                   = "Depth Effects"
L.CVAR_TEXTURE_RES             = "Texture Resolution"
L.CVAR_PROJECTED               = "Projected Textures"
L.CVAR_SPELL_DENSITY           = "Spell Density"
L.CVAR_TARGET_FPS              = "Target FPS"
L.CVAR_VSYNC                   = "Vertical Sync"

-- == Client / Flavor Names ==
-- The game named in the report's client line, in Blizzard's own words for this
-- language. Flavor.lua picks one by WOW_PROJECT_ID.
L.FLAVOR_RETAIL                = "Retail"
L.FLAVOR_MISTS                 = "Mists of Pandaria Classic"
L.FLAVOR_CATA                  = "Cataclysm Classic"
L.FLAVOR_WRATH                 = "Wrath of the Lich King Classic"
L.FLAVOR_TBC                   = "Burning Crusade Classic"
L.FLAVOR_CLASSIC_ERA           = "Classic Era"
L.FLAVOR_FOREVER              = "WoW Forever"
