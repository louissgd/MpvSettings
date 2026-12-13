-- MyMPC_playlist.lua —— 播放列表浮层（右键菜单「打开播放列表」呼出）
--
-- 只做三件事：读 playlist、拼「序号 + 文件名」、交给 mpv 自带的 input.select 渲染。
-- 不自己画 OSD：select 浮层自带滚动、上下键、PgUp/PgDn、鼠标点击、Esc 关闭，
-- 外观与右键菜单同源（console.lua 渲染），不用再维护一套 ass-events 布局。
--
-- 列表来源是 mpv.conf 的 autocreate-playlist=same（双击单文件时按扩展名同类建表），
-- 由「MPV 简单设置」的「同目录播放列表」开关控制。
--
-- 调用：script-message-to MyMPC_playlist playlist

local mp = require("mp")
local input = require("mp.input")
local utils = require("mp.utils")

-- 只留文件名（去掉目录）；网络流保持原样，避免把整条 URL 当文件名
local function display_name(path)
    if not path:find("://") then
        return select(2, utils.split_path(path))
    end
    return path
end

local function open()
    local playlist = mp.get_property_native("playlist") or {}
    local count = #playlist
    if count == 0 then
        mp.osd_message("播放列表为空", 2)
        return
    end

    local pos = mp.get_property_number("playlist-pos", -1) or -1
    local idx_width = #tostring(count)          -- 序号补零对齐：10 项以上才补
    local items = {}
    for i, entry in ipairs(playlist) do
        local mark = (i - 1 == pos) and "▶" or " "
        items[i] = string.format("%s %0" .. idx_width .. "d  %s",
                                mark, i, display_name(entry.filename or ""))
    end

    -- 提示写明 fzy 能力：打开后直接打字即按文件名模糊过滤，↑↓ 选中、Enter 跳转、Esc 关闭。
    -- 右上角 N/M 是「匹配数/总数」，不是加载进度。
    local prompt
    if pos >= 0 then
        prompt = string.format("播放列表（%d 项 · 当前第 %d 项）— 直接输入文字过滤，Enter 跳转", count, pos + 1)
    else
        prompt = string.format("播放列表（%d 项）— 直接输入文字过滤，Enter 跳转", count)
    end

    input.select({
        prompt = prompt,
        items = items,
        default_item = pos + 1,      -- 打开时定位到正在播的那一项
        submit = function(index)
            -- 点的是当前项就只关列表，不重新 loadfile（避免画面闪一下）
            if index ~= pos + 1 then
                mp.commandv("playlist-play-index", index - 1)
            end
        end,
    })
end

mp.register_script_message("playlist", open)
