-- MyMPC_playlist.lua —— 播放列表浮层（右键菜单「打开播放列表」呼出）
--
-- 做这几件事：读 playlist、拼「序号 + 文件名」、交给 mpv 自带的 input.select 渲染；
-- 并接管 mpv 默认的切集快捷键（先存进度再切换，见文件末尾）。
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

-- 切集前保存当前进度：mpv 只在退出 / loadfile replace 时写 watch-later，playlist-* 切集不写。
-- 只在设置页「保留播放进度」（save-position-on-quit=yes）开启时生效。
local function save_watch_later_before_switch()
    if mp.get_property_native("options/save-position-on-quit") then
        mp.commandv("write-watch-later-config")
    end
end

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
                save_watch_later_before_switch()
                mp.commandv("playlist-play-index", index - 1)
            end
        end,
    })
end

mp.register_script_message("playlist", open)

-- 默认快捷键切集：mpv 内置默认绑定（编译进二进制）里 > < ENTER NEXT PREV 与鼠标侧键
-- 直连 playlist-next/prev，不经过本脚本，切集不写 watch-later（与 OSC 按钮同一漏洞）。
-- mp.add_key_binding 走脚本段 input_MyMPC_playlist，优先级高于 input.conf 的 default 段，
-- 所以能接管这些默认键；命令与默认绑定保持一致（不带 weak）。
local function bind_switch(key, name, cmd)
    mp.add_key_binding(key, name, function()
        save_watch_later_before_switch()
        mp.commandv(cmd)
    end)
end

bind_switch(">",            "kb-next",       "playlist-next")
bind_switch("<",            "kb-prev",       "playlist-prev")
bind_switch("ENTER",        "kb-enter-next", "playlist-next")
bind_switch("NEXT",         "kb-next-key",   "playlist-next")
bind_switch("PREV",         "kb-prev-key",   "playlist-prev")
bind_switch("MBTN_FORWARD", "kb-mbtn-next",  "playlist-next")
bind_switch("MBTN_BACK",    "kb-mbtn-prev",  "playlist-prev")
