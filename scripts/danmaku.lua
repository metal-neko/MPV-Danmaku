local mp = require("mp")
local msg = require("mp.msg")
local utils = require("mp.utils")
local options = require("mp.options")

local opts = {
    auto_load = true,
    delay_step = 0.5,
    font = "Microsoft YaHei UI",
    font_size = 36,
    font_scale = 1.0,
    opacity = 255,
    outline = 2,
    scroll_duration = 8,
    scroll_speed = 180,
    fixed_duration = 4,
    display_area = 0.75,
    playres_x = 1920,
    playres_y = 1080,
}
options.read_options(opts, "danmaku")

local script_name = mp.get_script_name()
local menu_type = "danmaku-menu"
local temp_counter = 0
local state = {
    source_path = nil,
    rendered_path = nil,
    track_id = nil,
    delay = 0,
    font = opts.font,
    font_scale = opts.font_scale,
    scroll_speed = opts.scroll_speed,
    visible = true,
    uosc = false,
    previous_hinting = nil,
}

local function osd(text)
    mp.osd_message(text, 2)
end

local function trim(value)
    return (value or ""):match("^%s*(.-)%s*$")
end

local function normalize_path(path)
    return (path or ""):gsub("\\", "/"):lower()
end

local function file_exists(path)
    local info = utils.file_info(path)
    return info and info.is_file
end

local function basename(path)
    return (path or ""):match("([^/\\]+)$") or path
end

local function extension(path)
    return ((path or ""):match("%.([^./\\]+)$") or ""):lower()
end

local function strip_extension(path)
    return (path or ""):gsub("%.[^./\\]+$", "")
end

local function read_file(path)
    local file, err = io.open(path, "rb")
    if not file then
        return nil, err
    end
    local data = file:read("*a")
    file:close()
    return data
end

local function write_file(path, data)
    local file, err = io.open(path, "wb")
    if not file then
        return nil, err
    end
    file:write(data)
    file:close()
    return true
end

local function ass_time(seconds)
    seconds = math.max(0, seconds)
    local centiseconds = math.floor(seconds * 100 + 0.5)
    local hours = math.floor(centiseconds / 360000)
    local minutes = math.floor(centiseconds / 6000) % 60
    local secs = math.floor(centiseconds / 100) % 60
    local cs = centiseconds % 100
    return string.format("%d:%02d:%02d.%02d", hours, minutes, secs, cs)
end

local function parse_ass_time(value)
    local hours, minutes, seconds, fraction =
        trim(value):match("^(%d+):(%d%d):(%d%d)[%.:](%d+)$")
    if not hours then
        return nil
    end
    local divisor = 10 ^ #fraction
    return tonumber(hours) * 3600 + tonumber(minutes) * 60 +
        tonumber(seconds) + tonumber(fraction) / divisor
end

local function temp_ass_path()
    local temp = os.getenv("TEMP") or os.getenv("TMP") or
        mp.command_native({"expand-path", "~~/"})
    temp_counter = temp_counter + 1
    local id = tostring(mp.get_time()):gsub("%D", "") .. "-" .. temp_counter
    return utils.join_path(temp, "mpv-danmaku-" .. id .. ".ass")
end

local function shift_ass(data, delay)
    local bom = ""
    if data:sub(1, 3) == "\239\187\191" then
        bom = data:sub(1, 3)
        data = data:sub(4)
    end

    local output = {}
    local in_styles = false
    for line in (data .. "\n"):gmatch("(.-)\r?\n") do
        if line == "[V4+ Styles]" or line == "[V4 Styles]" then
            in_styles = true
        elseif line:match("^%[") then
            in_styles = false
        end
        if in_styles and line:match("^Style:") then
            local prefix, name, _, size, suffix =
                line:match("^(Style:%s*)([^,]+),([^,]+),([^,]+)(,.*)$")
            local numeric_size = tonumber(size)
            if prefix and numeric_size then
                suffix = suffix:gsub("^(,&H)%x%x", function(start)
                    return start .. "00"
                end, 1)
                line = prefix .. name .. "," .. state.font .. "," ..
                    string.format("%.2f", numeric_size * state.font_scale) ..
                    suffix
            end
        end
        local prefix, start_value, end_value, suffix =
            line:match("^(Dialogue:%s*[^,]*,)([^,]+),([^,]+)(,.*)$")
        if prefix then
            local start_time = parse_ass_time(start_value)
            local end_time = parse_ass_time(end_value)
            suffix = suffix:gsub("\\alpha&H%x%x&", "\\alpha&H00&")
                :gsub("\\1a&H%x%x&", "\\1a&H00&")
            if start_time and end_time and end_time + delay > 0 then
                line = prefix .. ass_time(start_time + delay) .. "," ..
                    ass_time(end_time + delay) .. suffix
            elseif start_time and end_time then
                line = ""
            end
        end
        if line ~= "" then
            output[#output + 1] = line
        end
    end
    return bom .. table.concat(output, "\n") .. "\n"
end

local function xml_decode(text)
    local entities = {
        amp = "&", lt = "<", gt = ">", quot = '"', apos = "'",
    }
    local function utf8_char(code)
        if not code or code < 0 or code > 0x10ffff then return "?" end
        if code < 0x80 then
            return string.char(code)
        elseif code < 0x800 then
            return string.char(0xc0 + math.floor(code / 0x40),
                0x80 + code % 0x40)
        elseif code < 0x10000 then
            return string.char(0xe0 + math.floor(code / 0x1000),
                0x80 + math.floor(code / 0x40) % 0x40,
                0x80 + code % 0x40)
        end
        return string.char(0xf0 + math.floor(code / 0x40000),
            0x80 + math.floor(code / 0x1000) % 0x40,
            0x80 + math.floor(code / 0x40) % 0x40,
            0x80 + code % 0x40)
    end
    text = text:gsub("&#x([%da-fA-F]+);", function(value)
        return utf8_char(tonumber(value, 16))
    end)
    text = text:gsub("&#(%d+);", function(value)
        return utf8_char(tonumber(value))
    end)
    return (text:gsub("&([%a]+);", function(name)
        return entities[name] or "&" .. name .. ";"
    end))
end

local function ass_escape(text)
    return text:gsub("\r\n", "\\N")
        :gsub("[\r\n]", "\\N")
        :gsub("{", "｛")
        :gsub("}", "｝")
end

local function utf8_length(text)
    local _, count = text:gsub("[^\128-\191]", "")
    return count
end

local function ass_color(rgb)
    rgb = math.max(0, math.min(0xffffff, tonumber(rgb) or 0xffffff))
    local red = math.floor(rgb / 0x10000) % 0x100
    local green = math.floor(rgb / 0x100) % 0x100
    local blue = rgb % 0x100
    return string.format("&H%02X%02X%02X&", blue, green, red)
end

local function parse_xml(data)
    local comments = {}
    for attributes, text in data:gmatch("<d%s+[^>]-p=[\"']([^\"']+)[\"'][^>]*>(.-)</d>") do
        local fields = {}
        for field in attributes:gmatch("([^,]+)") do
            fields[#fields + 1] = field
        end
        local time = tonumber(fields[1])
        if time then
            comments[#comments + 1] = {
                time = time,
                mode = tonumber(fields[2]) or 1,
                size = tonumber(fields[3]) or opts.font_size,
                color = tonumber(fields[4]) or 0xffffff,
                text = xml_decode(text),
            }
        end
    end
    table.sort(comments, function(a, b) return a.time < b.time end)
    return comments
end

local function xml_to_ass(data, delay)
    local comments = parse_xml(data)
    local video = mp.get_property_native("video-params", {})
    local playres_x = tonumber(video.dw or video.w) or opts.playres_x
    local playres_y = tonumber(video.dh or video.h) or opts.playres_y
    local resolution_scale = playres_y / 1080
    local base_size = opts.font_size * resolution_scale * state.font_scale
    local line_height = math.max(16, base_size + 8 * resolution_scale)
    local lane_count = math.max(1, math.floor(
        playres_y * math.max(0.1, math.min(1, opts.display_area)) /
        line_height
    ))
    local scroll_lanes, reverse_lanes = {}, {}
    local top_lanes, bottom_lanes = {}, {}
    local events = {}
    local alpha = 255 - math.max(0, math.min(255, opts.opacity))

    local function choose_lane(lanes, start_time, duration)
        local selected, earliest = nil, math.huge
        for lane = 1, lane_count do
            local available = lanes[lane] or 0
            if available <= start_time then
                selected = lane
                break
            elseif available < earliest then
                earliest, selected = available, lane
            end
        end
        lanes[selected] = start_time + duration * 0.7
        return selected
    end

    for _, comment in ipairs(comments) do
        local start_time = comment.time + delay
        local source_scale = comment.size / 25
        local size = math.max(10, math.min(160,
            base_size * source_scale))
        local width = math.max(size, utf8_length(comment.text) * size)
        local duration
        if comment.mode == 4 or comment.mode == 5 or
            comment.mode == 7 or comment.mode == 8 then
            duration = opts.fixed_duration
        else
            local speed = state.scroll_speed * resolution_scale
            duration = speed > 0 and
                (playres_x + width + 40) / speed or opts.scroll_duration
            duration = math.max(5, math.min(24, duration))
        end
        local end_time = start_time + duration
        if end_time > 0 then
            start_time = math.max(0, start_time)
            local color = ass_color(comment.color)
            local tags = string.format("\\fs%d\\c%s\\alpha&H%02X&", size, color, alpha)
            local style = "Scroll"

            if comment.mode == 4 then
                local lane = choose_lane(bottom_lanes, start_time, duration)
                local y = playres_y - lane * line_height
                tags = tags .. string.format("\\an2\\pos(%d,%d)", playres_x / 2, y)
                style = "Fixed"
            elseif comment.mode == 5 or comment.mode == 7 or comment.mode == 8 then
                local lane = choose_lane(top_lanes, start_time, duration)
                local y = lane * line_height
                tags = tags .. string.format("\\an8\\pos(%d,%d)", playres_x / 2, y)
                style = "Fixed"
            else
                local reverse = comment.mode == 6
                local lanes = reverse and reverse_lanes or scroll_lanes
                local lane = choose_lane(lanes, start_time, duration)
                local y = lane * line_height
                if reverse then
                    tags = tags .. string.format(
                        "\\an7\\move(%d,%d,%d,%d,0,%d)",
                        -width, y, playres_x + 20, y, duration * 1000)
                else
                    tags = tags .. string.format(
                        "\\an7\\move(%d,%d,%d,%d,0,%d)",
                        playres_x + 20, y, -width, y, duration * 1000)
                end
            end

            events[#events + 1] = string.format(
                "Dialogue: 0,%s,%s,%s,,0,0,0,,{%s}%s",
                ass_time(start_time), ass_time(end_time), style, tags,
                ass_escape(comment.text)
            )
        end
    end

    local header = string.format([[
[Script Info]
Title: mpv Danmaku
ScriptType: v4.00+
Collisions: Normal
PlayResX: %d
PlayResY: %d
ScaledBorderAndShadow: yes
NoFontHinting: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Scroll,%s,%d,&H00FFFFFF,&H00FFFFFF,&H00000000,&H64000000,1,0,0,0,100,100,0,0,1,%.1f,0,7,0,0,0,1
Style: Fixed,%s,%d,&H00FFFFFF,&H00FFFFFF,&H00000000,&H64000000,1,0,0,0,100,100,0,0,1,%.1f,0,8,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
]], playres_x, playres_y, state.font, base_size,
        opts.outline, state.font, base_size, opts.outline)
    return header .. table.concat(events, "\n") .. "\n", #comments
end

local function find_track_id(path)
    local tracks = mp.get_property_native("track-list", {})
    local wanted = normalize_path(path)
    for _, track in ipairs(tracks) do
        if track.type == "sub" and
            normalize_path(track["external-filename"]) == wanted then
            return track.id
        end
    end
    return mp.get_property_number("sid")
end

local function remove_current_track()
    if state.track_id then
        pcall(mp.commandv, "sub-remove", state.track_id)
    end
    state.track_id = nil
    if state.rendered_path then
        os.remove(state.rendered_path)
        state.rendered_path = nil
    end
end

local function render_source()
    if not state.source_path or not file_exists(state.source_path) then
        osd("弹幕文件不存在")
        return false
    end

    if state.previous_hinting == nil then
        state.previous_hinting = mp.get_property("sub-hinting", "none")
    end
    mp.set_property("sub-hinting", "none")

    local data, err = read_file(state.source_path)
    if not data then
        osd("无法读取弹幕文件: " .. tostring(err))
        return false
    end

    local rendered, count
    if extension(state.source_path) == "xml" then
        rendered, count = xml_to_ass(data, state.delay)
        if count == 0 then
            osd("XML 中没有找到弹幕")
            return false
        end
    else
        rendered = shift_ass(data, state.delay)
    end

    local path = temp_ass_path()
    local ok, write_err = write_file(path, rendered)
    if not ok then
        osd("无法创建临时 ASS: " .. tostring(write_err))
        return false
    end

    remove_current_track()
    state.rendered_path = path
    mp.commandv("sub-add", path, "select", "弹幕: " .. basename(state.source_path), "danmaku")
    state.track_id = find_track_id(path)
    state.visible = true
    osd(string.format("已加载弹幕: %s  延迟 %+.2f 秒", basename(state.source_path), state.delay))
    return true
end

local function load_file(path)
    path = trim(path)
    if path == "" then return end
    local ext = extension(path)
    if ext ~= "ass" and ext ~= "xml" then
        osd("仅支持 ASS 和 XML 弹幕")
        return
    end
    if not file_exists(path) then
        osd("弹幕文件不存在: " .. path)
        return
    end
    state.source_path = path
    state.delay = 0
    render_source()
end

local function set_delay(value)
    if not state.source_path then
        osd("请先加载弹幕文件")
        return
    end
    state.delay = tonumber(value) or 0
    render_source()
end

local function add_delay(value)
    set_delay(state.delay + (tonumber(value) or 0))
end

local function set_font(value)
    value = trim(value)
    if value == "" then return end
    state.font = value
    if state.source_path then render_source() end
end

local function set_font_scale(value)
    local scale = tonumber(value)
    if not scale then return end
    state.font_scale = math.max(0.5, math.min(2.5, scale))
    if state.source_path then render_source() end
end

local function set_scroll_speed(value)
    local speed = tonumber(value)
    if not speed then return end
    state.scroll_speed = math.max(80, math.min(500, speed))
    if state.source_path then render_source() end
end

local function restore_hinting()
    if state.previous_hinting ~= nil then
        mp.set_property("sub-hinting", state.previous_hinting)
        state.previous_hinting = nil
    end
end

local function toggle_visibility()
    if not state.track_id then
        osd("尚未加载弹幕")
        return
    end
    state.visible = not state.visible
    if state.visible then
        mp.set_property_number("sid", state.track_id)
    elseif mp.get_property_number("sid") == state.track_id then
        mp.set_property("sid", "no")
    end
    osd(state.visible and "弹幕已显示" or "弹幕已隐藏")
end

local function unload()
    remove_current_track()
    state.source_path = nil
    state.delay = 0
    state.visible = false
    restore_hinting()
    osd("弹幕已卸载")
end

local function video_directory()
    local path = mp.get_property("path")
    if not path or path:match("^%a[%w+.-]*://") then return nil end
    path = mp.command_native({"expand-path", path})
    return utils.split_path(path)
end

local function nearby_files()
    local directory = video_directory()
    if not directory then return {} end
    local result, seen = {}, {}
    local directories = {
        directory,
        utils.join_path(directory, "弹幕"),
        utils.join_path(directory, "danmaku"),
    }
    for _, dir in ipairs(directories) do
        local files = utils.readdir(dir, "files") or {}
        table.sort(files)
        for _, name in ipairs(files) do
            local ext = extension(name)
            if ext == "ass" or ext == "xml" then
                local path = utils.join_path(dir, name)
                local key = normalize_path(path)
                if not seen[key] then
                    seen[key] = true
                    result[#result + 1] = path
                end
            end
        end
    end
    return result
end

local function command(message, ...)
    local value = {"script-message-to", script_name, message}
    for _, item in ipairs({...}) do
        value[#value + 1] = tostring(item)
    end
    return value
end

local function open_delay_input()
    if not state.uosc then
        osd("手动输入延迟需要 uosc")
        return
    end
    local menu = {
        type = "danmaku-delay-input",
        title = "输入弹幕延迟（秒）",
        search_style = "palette",
        search_debounce = "submit",
        search_suggestion = string.format("%.2f", state.delay),
        on_search = command("delay-input-submit"),
        footnote = "可输入负数；按 Ctrl+Enter 应用",
        items = {
            {
                title = "例如：1.25 或 -0.8",
                muted = true,
                selectable = false,
                value = "ignore",
            },
        },
    }
    mp.commandv("script-message-to", "uosc", "open-menu",
        utils.format_json(menu))
end

local function menu_data()
    local candidates = nearby_files()
    local file_items = {}
    for _, path in ipairs(candidates) do
        file_items[#file_items + 1] = {
            title = basename(path),
            hint = path,
            icon = extension(path) == "xml" and "code" or "subtitles",
            active = state.source_path and
                normalize_path(path) == normalize_path(state.source_path) or nil,
            value = command("load", path),
        }
    end
    if #file_items == 0 then
        file_items[1] = {
            title = "当前视频附近没有 ASS/XML 文件",
            muted = true,
            selectable = false,
            value = "ignore",
        }
    end

    local delay_items = {}
    for _, amount in ipairs({-5, -1, -0.5, -0.1, 0.1, 0.5, 1, 5}) do
        delay_items[#delay_items + 1] = {
            title = string.format("%+.1f 秒", amount),
            value = command("delay-add", amount),
        }
    end
    delay_items[#delay_items + 1] = {
        title = "重置为 0",
        icon = "restart_alt",
        value = command("delay-set", 0),
    }
    delay_items[#delay_items + 1] = {
        title = "手动输入...",
        icon = "edit",
        value = command("delay-input"),
        keep_open = false,
    }

    local size_items = {}
    for _, item in ipairs({
        {"小", 0.75},
        {"较小", 0.9},
        {"标准", 1.0},
        {"较大", 1.2},
        {"大", 1.4},
        {"特大", 1.7},
    }) do
        size_items[#size_items + 1] = {
            title = item[1],
            hint = string.format("%.0f%%", item[2] * 100),
            icon = math.abs(state.font_scale - item[2]) < 0.001 and
                "radio_button_checked" or "radio_button_unchecked",
            value = command("font-scale-set", item[2]),
        }
    end

    local font_items = {}
    for _, font in ipairs({
        "Microsoft YaHei UI",
        "Microsoft YaHei",
        "DengXian",
        "SimHei",
        "Source Han Sans CN",
        "Noto Sans CJK SC",
    }) do
        font_items[#font_items + 1] = {
            title = font,
            icon = state.font == font and
                "radio_button_checked" or "radio_button_unchecked",
            value = command("font-set", font),
        }
    end

    local speed_items = {}
    for _, item in ipairs({
        {"舒缓", 130},
        {"平滑", 160},
        {"标准", 180},
        {"较快", 220},
        {"快速", 280},
    }) do
        speed_items[#speed_items + 1] = {
            title = item[1],
            hint = item[2] .. " px/s @ 1080p",
            icon = state.scroll_speed == item[2] and
                "radio_button_checked" or "radio_button_unchecked",
            value = command("scroll-speed-set", item[2]),
        }
    end

    return {
        type = menu_type,
        title = "弹幕",
        keep_open = true,
        items = {
            {
                title = "选择附近的弹幕文件",
                icon = "folder_open",
                items = file_items,
            },
            {
                title = "浏览文件...",
                icon = "file_open",
                value = command("browse"),
                keep_open = false,
            },
            {
                title = "延迟",
                hint = string.format("%+.2f 秒", state.delay),
                icon = "schedule",
                items = delay_items,
            },
            {
                title = "弹幕大小",
                hint = string.format("%.0f%%", state.font_scale * 100),
                icon = "format_size",
                items = size_items,
            },
            {
                title = "弹幕字体",
                hint = state.font,
                icon = "font_download",
                items = font_items,
            },
            {
                title = "滚动速度",
                hint = state.scroll_speed .. " px/s",
                icon = "speed",
                items = speed_items,
            },
            {
                title = state.visible and "隐藏弹幕" or "显示弹幕",
                icon = state.visible and "visibility_off" or "visibility",
                value = command("toggle"),
            },
            {
                title = "卸载弹幕",
                icon = "close",
                muted = not state.track_id,
                value = command("unload"),
            },
        },
    }
end

local function update_menu()
    if state.uosc then
        mp.commandv("script-message-to", "uosc", "update-menu",
            utils.format_json(menu_data()))
    end
end

local function open_menu()
    if state.uosc then
        mp.commandv("script-message-to", "uosc", "open-menu",
            utils.format_json(menu_data()))
    else
        osd("未检测到 uosc。可使用绑定键选择文件或调整延迟。")
    end
end

local function browse()
    local result
    local separator = package.config:sub(1, 1)
    if separator == "\\" then
        local ps = [[
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'Danmaku files (*.ass;*.xml)|*.ass;*.xml|ASS files (*.ass)|*.ass|XML files (*.xml)|*.xml'
$dialog.Multiselect = $false
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    Write-Output $dialog.FileName
}
]]
        result = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = {"powershell.exe", "-NoProfile", "-STA", "-Command", ps},
        })
    elseif mp.get_property("platform") == "darwin" then
        result = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = {"osascript", "-e",
                [[POSIX path of (choose file with prompt "选择弹幕文件")]]},
        })
    else
        result = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = {"zenity", "--file-selection", "--title=选择弹幕文件",
                "--file-filter=弹幕文件 | *.ass *.xml"},
        })
    end

    if result and result.status == 0 and trim(result.stdout) ~= "" then
        load_file(trim(result.stdout))
        update_menu()
    elseif result and result.status ~= 0 and trim(result.stderr) ~= "" then
        msg.warn("File picker: " .. trim(result.stderr))
    end
end

local function auto_load()
    if not opts.auto_load or state.source_path then return end
    local media_path = mp.get_property("path")
    if not media_path or media_path:match("^%a[%w+.-]*://") then return end
    media_path = mp.command_native({"expand-path", media_path})
    local directory, filename = utils.split_path(media_path)
    local stem = strip_extension(filename):lower()
    local filename_lower = filename:lower()
    local best
    for _, path in ipairs(nearby_files()) do
        local candidate = strip_extension(basename(path)):lower()
        local candidate_name = basename(path):lower()
        if candidate == stem or candidate_name:sub(1, #filename_lower + 1) ==
            filename_lower .. "." then
            best = path
            if extension(path) == "xml" then break end
        end
    end
    if best then load_file(best) end
end

mp.register_script_message("uosc-version", function()
    state.uosc = true
end)
mp.register_script_message("menu", open_menu)
mp.register_script_message("browse", browse)
mp.register_script_message("load", function(path)
    load_file(path)
    update_menu()
end)
mp.register_script_message("delay-add", function(value)
    add_delay(value)
    update_menu()
end)
mp.register_script_message("delay-set", function(value)
    set_delay(value)
    update_menu()
end)
mp.register_script_message("delay-input", open_delay_input)
mp.register_script_message("delay-input-submit", function(value)
    local delay = tonumber(trim(value))
    if not delay then
        osd("延迟格式无效，请输入秒数")
        return
    end
    set_delay(delay)
    mp.commandv("script-message-to", "uosc", "close-menu",
        "danmaku-delay-input")
end)
mp.register_script_message("font-set", function(value)
    set_font(value)
    update_menu()
end)
mp.register_script_message("font-scale-set", function(value)
    set_font_scale(value)
    update_menu()
end)
mp.register_script_message("scroll-speed-set", function(value)
    set_scroll_speed(value)
    update_menu()
end)
mp.register_script_message("toggle", function()
    toggle_visibility()
    update_menu()
end)
mp.register_script_message("unload", function()
    unload()
    update_menu()
end)

mp.add_key_binding(nil, "menu", open_menu)
mp.add_key_binding(nil, "browse", browse)
mp.add_key_binding(nil, "delay-forward", function() add_delay(opts.delay_step) end,
    {repeatable = true})
mp.add_key_binding(nil, "delay-backward", function() add_delay(-opts.delay_step) end,
    {repeatable = true})
mp.add_key_binding(nil, "toggle", toggle_visibility)
mp.add_key_binding(nil, "unload", unload)

mp.register_event("file-loaded", function()
    restore_hinting()
    state.track_id = nil
    state.rendered_path = nil
    state.source_path = nil
    state.delay = 0
    state.visible = true
    mp.add_timeout(0.2, auto_load)
end)

mp.register_event("shutdown", function()
    restore_hinting()
    if state.rendered_path then os.remove(state.rendered_path) end
end)
