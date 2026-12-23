-- MyMPC_ui.lua —— 由「MPV 设置 EXE」生成并独占管理，请勿手工编辑（改设置请用设置程序）
--
-- 一份脚本干两件事，避免多个脚本抢同一批属性：
--   ① 无封面音频的紧凑信息窗：ass-events overlay 画时间码 / 曲目 / 进度条 / 右上柱形装饰
--   ② 单实例转发：双击媒体文件时把文件送进已在播放的窗口，自己退出
--   （窗口自动适配在 fit90.lua，比例读 script-opts/fit90.conf）
--
-- 开关都在 script-opts/MyMPC.conf（EXE 写）：
--   no_art_ui       = yes|no      是否画信息窗。no 时 EXE 同时移除 audio-info.conf 的 include，
--                                 回到 mpv 原生行为（纯音频无窗口）
--   single_instance = yes|no      yes = 双击文件复用当前窗口；no = 每个文件都开新窗口
--   pipe_name       = MyMPC_mpv   必须与 mpv.conf 的 input-ipc-server 一致
--   sub_autoreload  = yes|no      yes = 外挂字幕文件被改动后自动重读（2026-11-17 新增，默认 yes）
--   osd_progress    = yes|no      底部细横线进度条（2026-11-23 新增，默认 yes；窗口/全屏都显示）
--   fs_clock        = off|left|right  全屏系统时间（1.1.6 新增，默认 off；只认 fullscreen 属性，不读视频时间）
--   keep_window_size= yes|no      切集沿用当前窗口大小（1.1.6 新增，默认 no；首集加载后才翻 auto-window-resize）
--   cover_mode      = card|cover  1.2.1：card=简约音乐卡片 / cover=只显示封面（Lua 完全不叠画面）
--   music_w/h/rx    = 像素        1.2.1：音乐卡片窗口尺寸与右侧内容起点；rx 固定，加宽只加右边
--   music_widen     = yes|no      1.2.1：右侧加宽开关（仅记录，实际尺寸已折进 music_w）
--   rtx_vsr         = yes|no      NVIDIA RTX 超分辨率（2026-11-18 新增，默认 yes）
--   rtx_hdr         = yes|no      NVIDIA RTX Video HDR，SDR→HDR10（默认 yes，需 Windows HDR 开；HDR 源一律跳过）
--   rtx_vsr_limit   = sd|720p|1080p|1440p   VSR 启用上限，阈值照抄 MPCVR 的 SetSuperRes()
--   rtx_hdr_peak    = 400..2000   NVIDIA App 里设的峰值 nit，用来给 mpv 标注 HDR 输出
--
-- 实测踩坑（改代码前先读，2026-11-13 / 11-14 实测）：
--   · mp.create_osd_overlay("ass-events") 必须显式设 res_x/res_y，否则空 VO 窗口完全不渲染（纯黑）
--   · 同一条 ASS 事件行里写多个 \pos 只有第一个生效，每段必须是独立事件行（用 \n 连接）
--   · ASS 颜色是 BGR：紫色 #B59AFF 必须写 \c&HFF9AB5&
--   · file-loaded 瞬间 audio-params 常为 nil，判定用「track-list 无 video 轨 + aid ~= no」更稳
--   · 单实例不能指望 mpv 自己拒绝第二个 pipe：它只打一行 Couldn't create first pipe instance
--     (0x80070005) 然后照常播放，必须自己检测 server pid 并转发 + 自退
--   · 运行时 set_property("lavfi-complex") 直接段错误（exit 139），真频谱不进 V1
--   · 转发只换文件、不会自己抢前台：窗口停在后台是 Windows 前台锁定的正常结果。
--     必须 ①第二实例先 AllowSetForegroundWindow(第一实例 pid) 转交权限，
--          ②第一实例收到消息后自己 SetForegroundWindow。两步缺一，窗口尺寸对但焦点留在后台
--   · window-id 属性在 Windows 上就是 HWND（实测 0x160628），不必再 EnumWindows 找窗口

local mp = require("mp")
local msg = require("mp.msg")
local options = require("mp.options")
local utils = require("mp.utils")

local o = {
    no_art_ui = true,
    single_instance = true,
    pipe_name = "MyMPC_mpv",
    sub_autoreload = true,
    osd_progress = true,
    fs_clock = "off",
    keep_window_size = false,
    -- 1.2.1：纯音频有封面的呈现方式与音乐卡片窗口尺寸（由设置程序写入）。
    -- card = 简约音乐卡片（Lua 画歌词/列表）；cover = 只显示封面（Lua 不画任何东西）。
    cover_mode = "card",
    music_w = 1300,
    music_h = 700,
    music_rx = 780,        -- 右侧内容的固定起点；加宽时这个像素不动，只加右边
    music_widen = false,
    rtx_vsr = true,
    rtx_hdr = true,
    rtx_vsr_limit = "1080p",
    rtx_hdr_peak = 1000,
}
-- 读 script-opts/MyMPC.conf；文件缺失时用上面的默认值（与 EXE 的出厂值一致）
options.read_options(o, "MyMPC")

-- ============================================================
-- ① 无封面音频信息窗
-- ============================================================
local PURPLE = [[\c&HFF9AB5&]]   -- #B59AFF 的 BGR 写法
local WHITE  = [[\c&HFFFFFF&]]
local GREY   = [[\c&H909090&]]
local BARBG  = [[\c&H383030&]]   -- #303038 的 BGR 写法（中性灰蓝，不用偏红的旧值）

-- 文字一律无描边无阴影：黑底白字最清晰（2026-12-13 用户要求，对齐右键菜单配色）。
-- mpv 的 ass-events overlay 默认带 outline/shadow，会让小字号发虚。
-- 配色对齐 mpv.conf 的 OSD：osd-color=#FFF0F7F0 / osd-selected-color=#FFA3F6BE。
local NOTEXT   = [[\bord0\shad0\blur0]]
local MENU_FG  = [[\c&HF0F7F0&]]    -- 菜单文字色 #F0F7F0
local MENU_SEL = [[\c&HBEF6A3&]]    -- 菜单选中色 #A3F6BE
local DIM1     = [[\c&HB4B4B4&]]
local DIM2     = [[\c&H8A8A8A&]]
local DIM3     = [[\c&H5E5E5E&]]
local ONBG     = [[\c&HF0F7F0&]]    -- 选中按钮底（白底黑字）
local OFFBG    = [[\c&H342C2C&]]    -- 未选中按钮底 #2C2C34
local PHBG     = [[\c&H241E1E&]]    -- 无封面占位块底 #1E1E24
local PHFG     = [[\c&H5E5656&]]    -- 占位块里的音符 #56565E

-- 前置声明：① 的紧凑窗判定要问「音乐页是否该激活」，实现写在 ①e 段
local music_should

local ov, timer, no_art

-- 上一个被判定的文件类型：idle / music / video。
-- 音频 ↔ 视频是「跨界」，必须清掉 profile 还原栈留在 geometry 里的尺寸（见 ①f），
-- 视频 ↔ 视频才是 ①d 要维护的「切集沿用当前窗口」场景。
local last_kind = "idle"
local keep_forget           -- ①d 提供：清空记住的用户尺寸

local function fmt(t)
    local s = math.floor(tonumber(t) or 0)
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

-- ASS 文本里的 \ { } 会被当标签起始，替换成全角，否则整段被吞
local function esc(s)
    return (s:gsub("[\\{}]", { ["\\"] = "＼", ["{"] = "｛", ["}"] = "｝" }))
end

-- 粗估字符显示宽度：ASCII ≈ 0.56 倍字号，CJK/全角 ≈ 1 倍，其余 ≈ 0.75 倍
local function char_w(ch, fs)
    local b = ch:byte(1)
    if b < 0x80 then return fs * 0.56 end
    if b >= 0xE0 then return fs end
    return fs * 0.75
end

local function utf_chars(s)
    return s:gmatch("[%z\1-\127\194-\244][\128-\191]*")
end

local function str_w(s, fs)
    local w = 0
    for ch in utf_chars(s) do w = w + char_w(ch, fs) end
    return w
end

-- 按词折行（优先在空格处断，避免把 .ape 之类扩展名拆成孤零零一行）；
-- 单个词本身超宽时按字符切。最多 2 行，超出时第二行末尾加省略号。
local function wrap2(s, fs, maxw)
    local lines, cur, w = {}, {}, 0
    local SPACE = char_w(" ", fs)
    local function pushline()
        if #cur > 0 then
            lines[#lines + 1] = (table.concat(cur):gsub("%s+$", ""))
            cur, w = {}, 0
        end
    end
    for tok in (s .. " "):gmatch("([^ ]+) *") do
        local tw = str_w(tok, fs)
        if w + tw > maxw and #cur > 0 then pushline() end
        if tw > maxw then
            for ch in utf_chars(tok) do
                local cw = char_w(ch, fs)
                if w + cw > maxw and #cur > 0 then pushline() end
                cur[#cur + 1] = ch
                w = w + cw
            end
        else
            cur[#cur + 1] = tok
            w = w + tw
        end
        cur[#cur + 1] = " "
        w = w + SPACE
    end
    pushline()
    if #lines > 2 then
        -- 只删 lines[3] 会留下 lines[4..] 的空洞：#lines 仍可能是 4，调用方按 #lines 算行高/排版会错位。
        for i = #lines, 3, -1 do lines[i] = nil end
        lines[2] = (lines[2] or "") .. "…"
    end
    return lines
end

-- 单行截断：按显示宽度砍到 maxw 内，末尾加省略号（列表长文件名用，避免溢出右侧边界）
local function fit1(s, fs, maxw)
    if str_w(s, fs) <= maxw then return s end
    local out, w = {}, 0
    local ELL = "…"
    local ell_w = str_w(ELL, fs)
    for ch in utf_chars(s) do
        local cw = char_w(ch, fs)
        if w + cw + ell_w > maxw then break end
        out[#out + 1] = ch
        w = w + cw
    end
    return table.concat(out) .. ELL
end

-- 折行（不限 2 行）：优先在空格处断，单个词本身超宽时按字符切。
-- maxlines 行之后截断并在末行加省略号。歌词/提示文字用——超长要换行而不是截断。
local function wrapN(s, fs, maxw, maxlines)
    local lines, cur, w = {}, {}, 0
    local SPACE = char_w(" ", fs)
    local function pushline()
        if #cur > 0 then
            lines[#lines + 1] = (table.concat(cur):gsub("%s+$", ""))
            cur, w = {}, 0
        end
    end
    for tok in (s .. " "):gmatch("([^ ]+) *") do
        local tw = str_w(tok, fs)
        if w + tw > maxw and #cur > 0 then pushline() end
        if tw > maxw then
            for ch in utf_chars(tok) do
                local cw = char_w(ch, fs)
                if w + cw > maxw and #cur > 0 then pushline() end
                cur[#cur + 1] = ch
                w = w + cw
            end
        else
            cur[#cur + 1] = tok
            w = w + tw
        end
        cur[#cur + 1] = " "
        w = w + SPACE
    end
    pushline()
    if maxlines and #lines > maxlines then
        for i = #lines, maxlines + 1, -1 do lines[i] = nil end
        lines[maxlines] = fit1((lines[maxlines] or "") .. "…", fs, maxw)
    end
    return lines
end

local function redraw()
    if not no_art or not ov then return end
    local dim = mp.get_property_native("osd-dimensions") or {}
    local W, H = dim.w or 640, dim.h or 180
    if W <= 0 or H <= 0 then W, H = 640, 180 end
    ov.res_x, ov.res_y = W, H

    local pos   = mp.get_property_number("time-pos") or 0
    local dur   = mp.get_property_number("duration") or 0
    local title = mp.get_property("media-title") or "(no title)"
    local codec = mp.get_property("audio-codec-name") or "-"
    local sr    = mp.get_property_number("audio-params/samplerate") or 0
    local ch    = mp.get_property_number("audio-params/channel-count") or 0
    local idx   = mp.get_property("playlist-pos-1") or "1"
    local cnt   = mp.get_property("playlist-count") or "1"
    local pct   = dur > 0 and pos / dur or 0
    if pct > 1 then pct = 1 end

    local bw = W * 0.92
    local filled = math.floor(bw * pct)
    local x0 = W * 0.04

    local F_TIME, F_META, F_TITLE, F_FMT = H * 0.155, H * 0.072, H * 0.14, H * 0.072
    local line_h = F_TITLE * 1.20

    local a = {}
    -- 1.2.2：标题/时间对调——标题放最上（允许 2 行），总时长+曲序、当前时间顺次下移；
    -- 标题折成 2 行时按实际行数把下面两项往后推，避免叠字。
    -- 标题已移到最上方（柱形/格式文字在下方 0.5H 之后），横向不再让出右侧，可按整窗宽折行。
    local tlines = wrap2(esc(title), F_TITLE, W - x0 * 2)
    -- ① 歌名（最多 2 行，每行独立 ASS 事件）
    for i, ln in ipairs(tlines) do
        a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s}%s]],
            x0, H * 0.045 + (i - 1) * line_h, F_TITLE, NOTEXT, WHITE, ln)
    end
    local title_bottom = H * 0.045 + (#tlines - 1) * line_h + F_TITLE
    -- ② 总时长 + 曲序（单行标题时保持原位 0.27H）
    local meta_y = math.max(H * 0.27, title_bottom + H * 0.04)
    a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s}%s   %s/%s]], x0, meta_y, F_META, NOTEXT, GREY, fmt(dur), idx, cnt)
    -- ③ 当前时间（原 ①，移到原标题位 0.40H；2 行标题时再顺延）
    local time_y = math.max(H * 0.40, meta_y + F_META + H * 0.06)
    a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f\b1%s%s}%s]], x0, time_y, F_TIME, NOTEXT, WHITE, fmt(pos))
    -- ④ 进度条（底 + 已播）
    a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l %.0f 0 l %.0f 4 l 0 4{\p0}]], x0, H * 0.85, BARBG, bw, bw)
    a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l %.0f 0 l %.0f 4 l 0 4{\p0}]], x0, H * 0.85, PURPLE, filled, filled)
    -- ⑤ 右上柱形：基于时间的装饰动画，不读 PCM（真频谱 V1 不做）
    local bar_bottom = H * 0.56
    for i = 0, 19 do
        local h = 4 + math.floor(24 * math.abs(math.sin(pos * 2.4 + i * 0.55)))
        local bx, by = W * 0.62 + i * (W * 0.015), bar_bottom - h
        a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l 6 0 l 6 %d l 0 %d{\p0}]], bx, by, PURPLE, h, h)
    end
    -- ⑥ 格式信息：柱形正下方右对齐（\an9）
    a[#a + 1] = string.format([[{\an9\pos(%.0f,%.0f)\fs%.0f%s%s}%s]], W * 0.96, H * 0.62, F_FMT, NOTEXT, GREY,
        string.format("%s  %d Hz  %d ch", codec, sr, ch))

    ov.data = table.concat(a, "\n")
    ov:update()
end

local function decide()
    if not o.no_art_ui then
        if ov then ov:remove() end
        if timer then timer:kill(); timer = nil end
        no_art = false
        return
    end
    if not ov then
        local ok, created = pcall(mp.create_osd_overlay, "ass-events")
        if not ok or not created then
            msg.warn("[MyMPC/ui] 当前 mpv 不支持 ass-events overlay，信息窗已跳过")
            o.no_art_ui = false
            return
        end
        ov = created
    end

    local tl = mp.get_property_native("track-list") or {}
    local has_video = false
    for _, t in ipairs(tl) do
        if t.type == "video" then
            has_video = true
            break
        end
    end
    local aid = mp.get_property("aid")
    -- 「只显示封面」时，有封面的音频画面本身就是封面，Lua 不叠任何信息窗；
    -- 但无封面的音频没有东西可铺，退回卡片模式同一套紧凑信息窗（否则只剩 [no-art] 的黑框）。
    -- 音乐页（①e：有封面 或 有歌词的纯音频）激活时同样不要紧凑窗，二者只留一个。
    -- 注意：has_video 含封面轨（image=true），无封面音频 has_video=false 才会到 no_art。
    no_art = (not has_video) and (aid ~= nil and aid ~= "no")
        and not (music_should and music_should())

    if no_art then
        redraw()
        if not timer then timer = mp.add_periodic_timer(0.15, redraw) end
    else
        if ov then ov:remove() end
        if timer then timer:kill(); timer = nil end
    end
end

-- ============================================================
-- ①b 同名外部音频：内嵌音轨优先（2026-11-17 用户要求）
--   mpv 的 audio-file-auto=exact 会在加载外部同名音轨后把 aid 切到外部轨
--   （实测：clip.mkv 内嵌 440Hz + clip.m4a 262Hz，exact 模式选中的是外部轨）。
--   这里在 file-loaded 后检查：若同时存在内嵌音轨和外部音轨，把 aid 拨回第一条内嵌轨。
--   只有外部轨、没有内嵌轨时保持 mpv 的选择（外部同名音频正常兜底）。
--   不动用户播放中手动切轨：只在换文件瞬间执行一次。
-- ============================================================
local function prefer_internal_audio()
    local tl = mp.get_property_native("track-list") or {}
    local first_internal, has_external = nil, false
    for _, t in ipairs(tl) do
        if t.type == "audio" then
            if t.external then has_external = true
            elseif first_internal == nil then first_internal = t.id end
        end
    end
    if has_external and first_internal ~= nil then
        mp.set_property("aid", first_internal)
    end
end

-- ============================================================
-- ①e 音乐页（1300×700：左封面 + 右信息 +「歌词 / 播放列表」双按钮）
--   · 激活条件：纯音频（有音频轨、无真实视频轨）且（有封面 或 有歌词）。
--     无封面且无歌词 → 仍走 ① 的 1200x450 紧凑信息窗，二者只留一个。
--   · 有封面：左侧靠 mpv 视频帧本身（video-zoom / video-pan-x 定位），内容起点 60%。
--   · 无封面（必然有歌词）：不画左半占位块，内容整体左移到 3.5%，整个窗口显示歌词/列表。
--   · 内容：标题 / 艺人·专辑 / 格式 / 两个胶囊按钮 / 内容区。
--     内容区按当前 tab 画歌词（当前行高亮、上下渐隐、超长换行）或播放列表（6 行，可滚可点）。
--   · 歌词来源：同目录同名 .lrc / .srt 自己解析（VisionMPV 只认 LRC，这里补 SRT），
--     不用 mpv 的 sub 轨——音乐页期间把 sid 设 no，避免 mpv 在窗口底部再画一遍歌词。
--   · 文字一律 \bord0\shad0\blur0：黑底白字最清晰，对齐右键菜单 OSD 配色。
-- ============================================================
local aov, atimer, art_on = nil, nil, false
-- 1.2.1：默认档 700 高 × 2^-0.22 ≈ 600（与 1.2.0 实测一致）；
-- 大档位 1200 高 → 1100 封面，按窗口高度反算 zoom，别把 600 的固定像素带到 2200 窗里。
-- artwork_width 是封面在窗口里的实际显示宽度（video-zoom 的目标像素），封面定位与 pan 补偿共用。
local function artwork_width()
    return o.music_h >= 1000 and 1100 or o.music_h * 0.86
end
local function art_zoom()
    return math.log(artwork_width() / o.music_h, 2)
end
local ART_PAN  = -0.42   -- 比例 pan 兜底值（全屏 / 拿不到窗口尺寸时用）；窗口态由 art_pan() 按 ART_LEFT 重算

-- 列表鼠标交互（滚轮滚动 / 点击跳转 / hover 淡底），2026-12-13 新增
-- 关键约束（input.c MP_KEY_DEPENDS_ON_MOUSE_POS 只含点击与鼠标移动）：
--   wheel 不受 mouse_area 约束，分区一旦启用就全局抢走滚轮。所以这里不常驻启用，
--   改由 art_sec_update() 在「鼠标位于交互矩形内」时才 enable，离开即 disable，
--   这样 OSC 底栏的滚轮（音量/进度）不会被抢。
local ART_SECTION = "mympc-artlist"
local ART_ROWS = 6
-- 尾部空行数：列表末尾补几行空白，让「最后一项」也能滚到中部（第 3 行）。
-- 原因：第 5~6 行（y≈482~568）落在 OSC 底栏 180 区域内，OSC 的 input 段会抢走点击。
local ART_TAIL = 3
-- 紧凑页（无封面 1200x450）歌词三行模式：上一句 / 当前句（居中高亮）/ 下一句。
-- 值 = 当前句上下各补几句；设 0 = 回到单行模式。OSC 底栏会压住下方歌词，鼠标移开即隐藏，不管。
local ART_COMPACT_NEXT = 1
local art_scroll = nil      -- nil = 跟随当前播放项；数字 = 用户滚动后的首行（0-based）
local art_first = 0         -- 本次重绘实际采用的首行（0-based）
local art_rect = nil        -- 可交互矩形（按钮 + 列表），mouse_area 与启用判定共用
local art_btn = {}          -- 按钮命中区 {tab, x0, y0, x1, y1}
local art_hit = {}          -- 列表行命中区 {index, x0, y0, x1, y1}
local art_sec_on = false
local art_tab = nil         -- nil = 跟随默认（有歌词→歌词，否则→列表）；"lyric"/"list" = 用户手动选
local art_has_cover = false
-- 1.2.2：卡片激活瞬间 osd-dimensions 还停在旧窗口（封面自动适配的 202x180 / 上一档窗口），
-- 拿它算 pan 和 overlay 分辨率会先画出一帧错位画面，等真实尺寸到位才跳回卡片。
-- 激活后短时间内先用目标尺寸（music_w x music_h / 无封面 1200x450）排版，实测尺寸到位即交回。
local art_size_pending_until = nil
local art_sid_saved = nil   -- 音乐页期间关掉的 sid，退出时原样恢复
local art_sub_margin_saved = nil  -- 兜底模式下临时推到窗口外的 sub-margin-y
local HOVERBG = [[\c&H443838&]]   -- hover 淡底 #383844

-- ============================================================
-- 歌词加载：同目录同名 .lrc / .srt
-- ============================================================
local lyric = nil           -- {lines = {{t = 秒, s = 文本}, ...}, src = 路径}
local lyric_path = nil      -- 已探测过的媒体路径，避免每 0.15s 重复读盘

local function utf8_ok(s)
    local i, n = 1, #s
    while i <= n do
        local b = s:byte(i)
        if b < 0x80 then i = i + 1
        elseif b >= 0xC2 and b <= 0xDF then
            if i + 1 > n then return false end
            local b2 = s:byte(i + 1)
            if b2 < 0x80 or b2 > 0xBF then return false end
            i = i + 2
        elseif b >= 0xE0 and b <= 0xEF then
            if i + 2 > n then return false end
            local b2, b3 = s:byte(i + 1), s:byte(i + 2)
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
            i = i + 3
        elseif b >= 0xF0 and b <= 0xF4 then
            if i + 3 > n then return false end
            for k = 1, 3 do
                local bk = s:byte(i + k)
                if bk < 0x80 or bk > 0xBF then return false end
            end
            i = i + 4
        else
            return false
        end
    end
    return true
end

-- 读文本：UTF-8（可带 BOM）直接用；否则按 GB18030 交给 PowerShell 解码
-- （本机 mpv.conf 已配 sub-codepage=gb18030，说明中文歌词确实有 GBK 的）。
local function read_text(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local data = fh:read("*a")
    fh:close()
    if data:sub(1, 3) == "\239\187\191" then data = data:sub(4) end
    if utf8_ok(data) then return data end
    local r = utils.subprocess({
        args = { "powershell", "-NoProfile", "-Command",
                 "[Console]::OutputEncoding=[Text.Encoding]::UTF8; "
                 .. "Get-Content -Raw -Encoding GB18030 -LiteralPath '"
                 .. path:gsub("'", "''") .. "'" },
        capture_stdout = true,
        capture_stderr = false,
    })
    if r and r.stdout and r.stdout ~= "" then return r.stdout end
    return data
end

-- LRC：[mm:ss.xx]文本，一行可以有多个时间标签；[ti:]/[ar:] 之类元数据行无时间标签直接跳过
local function parse_lrc(text)
    local out = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n?") do
        local body = line:gsub("\r", "")
        local times, pos = {}, 1
        while true do
            -- 坑：LuaJIT 里「捕获组 + ? 可选量词」后面再接 %] 会整体匹配失败
            -- （实测 %[(%d+):(%d+)([%.:,]%d+)%] 能匹配，加个 ? 就返回 nil）。
            -- 所以拆成「带小数」「不带小数」两次 find，不用可选组。
            local s, e, mm, ss, frac = body:find("%[(%d+):(%d+)([%.:,]%d+)%]", pos)
            if not s then
                s, e, mm, ss = body:find("%[(%d+):(%d+)%]", pos)
                frac = nil
            end
            if not s then break end
            local f = 0
            if frac and frac ~= "" then f = tonumber((frac:gsub("[%.:,]", "0."))) or 0 end
            times[#times + 1] = tonumber(mm) * 60 + tonumber(ss) + f
            pos = e + 1
        end
        if #times > 0 then
            local txt = body:gsub("%[%d+:%d+[^%]]*%]", ""):gsub("^%s+", ""):gsub("%s+$", "")
            for _, t in ipairs(times) do out[#out + 1] = { t = t, s = txt } end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

-- SRT：序号 / 时间轴 / 多行文本，空行分段。VisionMPV 的歌词页不支持 SRT，这里补上。
local function parse_srt(text)
    local blocks, cur = {}, {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n?") do
        local l = line:gsub("\r", "")
        if l:match("^%s*$") then
            if #cur > 0 then blocks[#blocks + 1] = cur; cur = {} end
        else
            cur[#cur + 1] = l
        end
    end
    if #cur > 0 then blocks[#blocks + 1] = cur end

    local out = {}
    for _, b in ipairs(blocks) do
        local ti = 1
        if not b[1]:match("%-%->") and b[2] and b[2]:match("%-%->") then ti = 2 end
        local ln = b[ti]
        if ln and ln:match("%-%->") then
            local h, m, s, ms = ln:match("(%d+):(%d+):(%d+)[,%.](%d+)")
            if h then
                local t = tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
                    + (tonumber("0." .. ms) or 0)
                local body = {}
                for i = ti + 1, #b do body[#body + 1] = b[i] end
                local txt = table.concat(body, "  ")
                txt = txt:gsub("<[^>]->", ""):gsub("^%s+", ""):gsub("%s+$", "")
                out[#out + 1] = { t = t, s = txt }
            end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

-- VTT：WEBVTT 头 + 可选 NOTE/STYLE 块；时间轴可省小时（00:01.000 --> 00:04.000）
local function parse_vtt(text)
    local blocks, cur = {}, {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n?") do
        local l = line:gsub("\r", "")
        if l:match("^%s*$") then
            if #cur > 0 then blocks[#blocks + 1] = cur; cur = {} end
        else
            cur[#cur + 1] = l
        end
    end
    if #cur > 0 then blocks[#blocks + 1] = cur end

    local out = {}
    for _, b in ipairs(blocks) do
        local ti = nil
        for i = 1, math.min(#b, 3) do
            if b[i]:match("%-%->") then ti = i; break end
        end
        if ti then
            local ln = b[ti]
            local h, m, s, ms = ln:match("(%d+):(%d+):(%d+)[%.](%d+)")
            if not h then
                h, m, s, ms = "0", ln:match("(%d+):(%d+)[%.](%d+)")
            end
            if s then
                local t = tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
                    + (tonumber("0." .. ms) or 0)
                local body = {}
                for i = ti + 1, #b do body[#body + 1] = b[i] end
                local txt = table.concat(body, "  ")
                txt = txt:gsub("<[^>]->", ""):gsub("^%s+", ""):gsub("%s+$", "")
                out[#out + 1] = { t = t, s = txt }
            end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

-- ASS / SSA：只取 Dialogue 行；时间 h:mm:ss.cc（百分之一秒）
local function parse_ass(text)
    local out = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n?") do
        local l = line:gsub("\r", "")
        if l:sub(1, 9):lower() == "dialogue:" then
            local rest = l:sub(10)
            -- 格式：Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text
            local f = {}
            local pos = 1
            for i = 1, 9 do
                local s, e, field = rest:find("([^,]*),", pos)
                if not s then break end
                f[i] = field
                pos = e + 1
            end
            local body = rest:sub(pos)
            local sh, sm, ss, sc = (f[2] or ""):match("(%d+):(%d+):(%d+)[%.:](%d+)")
            if sh and body then
                local t = tonumber(sh) * 3600 + tonumber(sm) * 60 + tonumber(ss)
                    + (tonumber("0." .. sc) or 0)
                local txt = body:gsub("{[^}]*}", ""):gsub("\\N", "  "):gsub("\\n", "  ")
                txt = txt:gsub("^%s+", ""):gsub("%s+$", "")
                out[#out + 1] = { t = t, s = txt }
            end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

local PARSERS = {
    lrc = parse_lrc,
    srt = parse_srt,
    vtt = parse_vtt,
    ass = parse_ass,
    ssa = parse_ass,
}

-- 有没有「mpv 认得、但我们解析不了」的字幕轨（内嵌歌词、位图字幕等）→ 用 sub-text 兜底
local function has_sub_track()
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        if t.type == "sub" and t.selected then return true end
    end
    return false
end

local function load_lyric()
    local path = mp.get_property("path")
    if not path or path:find("://") then
        lyric, lyric_path = nil, nil
        return
    end
    if path == lyric_path then return end
    lyric_path, lyric = path, nil
    local dir, name = utils.split_path(path)
    local base = name:gsub("%.[^%.]+$", "")
    -- mpv 的 sub-auto-exts 认得 lrc/srt/ass/vtt 等一大票格式当外挂字幕，
    -- 这里同样全部支持（VisionMPV 只认 LRC，SRT 都不支持）。
    for _, ext in ipairs({ "lrc", "srt", "vtt", "ass", "ssa" }) do
        local f = dir .. base .. "." .. ext
        local fh = io.open(f, "rb")
        if fh then
            fh:close()
            local text = read_text(f)
            local fn = PARSERS[ext]
            if text and fn then
                local lines = fn(text)
                if lines and #lines > 0 then
                    lyric = { lines = lines, src = f, fallback = false }
                    return
                end
            end
        end
    end
    -- 同目录没有可解析的歌词文件，但 mpv 挂上了字幕轨（内嵌歌词等）→ 用 sub-text 兜底，
    -- 这种情况下不能关 sid，否则 sub-text 读不到内容。
    if has_sub_track() then
        lyric = { lines = {}, src = nil, fallback = true }
    end
end

local function scan_tracks()
    local has_cover, has_real_video, has_audio = false, false, false
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        if t.type == "video" then
            -- 真实视频轨：哪怕残留未选中的封面轨也必须排除，否则会误激活音乐页
            if t.image or t.albumart then has_cover = true else has_real_video = true end
        elseif t.type == "audio" then
            has_audio = true
        end
    end
    return has_cover, has_real_video, has_audio
end

-- 音乐页激活条件：纯音频 +（有封面 或 有歌词）
music_should = function()
    if not o.no_art_ui then return false end
    local has_cover, has_real_video, has_audio = scan_tracks()
    if has_real_video or not has_audio then return false end
    -- 1.2.1「只显示封面」：有封面时封面由 mpv 原生铺满窗口，Lua 不画音乐页、不摆位。
    -- 1.2.2 补：仅封面模式遇到无封面音频时没有东西可铺，退回卡片模式同一套
    -- （有歌词照常画歌词页；无歌词则由 decide() 画 1200x450 紧凑信息窗）。
    if o.cover_mode == "cover" and has_cover then return false end
    return has_cover or (lyric ~= nil and (lyric.fallback or #lyric.lines > 0))
end
local art_should = music_should   -- file-loaded 里还有一处旧引用

-- 1.2.2：界面档位由 Lua 统一裁决，写进 user-data/mympc-ui，两个音频 profile 只认这个值：
--   "cover"   → cover-art.conf 命中（有封面纯音频：卡片 / 仅封面）
--   "compact" → audio-info.conf 的 [no-art] 命中（无封面纯音频：紧凑音乐页 / 歌词卡）
--   false     → 视频 / 空闲，两个 profile 都不命中
-- 根因：profile 原先靠 current-tracks/video/image 判断，该属性要等 file-loaded 才更新
-- （冷启动实测 0.18s），而 VO 在 0.145s 就照着还没命中的默认尺寸把窗口画出来了 →
-- 双击打开先闪 1200x450 / 202x180 再跳到最终尺寸。track-list 在 0.02s 就带 image 标记，
-- 这里改成 track-list 一变就确定档位，profile 在窗口创建前就位；切集时旧档位保持到
-- 新文件 track-list 出现再一帧切换，中间不再回退成「仅封面」小窗。
local ui_kind_applied = nil
local pending_kind = nil   -- 切集期间待切换的档位（false = 视频）；等新文件 playback-restart 再生效
local hold_visual = false  -- 切集间隙冻结旧画面中
local function set_ui_kind(k)
    if ui_kind_applied == k then return end
    ui_kind_applied = k
    mp.set_property_native("user-data/mympc-ui", k or false)
end
local function ui_kind_for(tl)
    local has_cover, has_real_video, has_audio = false, false, false
    for _, t in ipairs(tl or {}) do
        if t.type == "video" then
            if t.image or t.albumart then has_cover = true else has_real_video = true end
        elseif t.type == "audio" then
            has_audio = true
        end
    end
    if has_real_video then return nil end
    if has_cover then return "cover" end
    if has_audio and o.no_art_ui then return "compact" end
    return nil
end

-- 封面定位：开=居中基准 + pan 左移到「左边留一点空隙」；关=还原默认。
-- 不用 align-x=-1 贴死：那样 pan 被覆盖、封面贴窗口左边缘没有空隙。
--
-- 1.2.2：pan 的基准必须是「当前窗口宽度」，不是配置里的 music_w。
--   mpv 的 dst 位置算法（video/out/aspect.c:90 src_dst_split_scaling）：
--       dst_start = (W - scaled_w) * align + pan * scaled_w
--   即封面中心 = W/2 + pan*scaled_w —— pan 的单位是「缩放后的封面宽度」，
--   窗口一变宽，同样的 pan 就让封面中心跟着右移 ΔW/2。
--   本机实测（1500×1500 内嵌封面、1300×700 卡片、pan 恒 -0.42）：
--     W=1300 → ml 96 / 中心 397；W=1900 → ml 396 / 中心 697；W=2560 → ml 726 / 中心 1027。
--   1.2.1 的补偿量用 music_w 推，用户手动拖宽窗口时 music_w 没变，补偿恒为 0
--   → 封面照样往右跑，把右侧歌词/列表压住（这次截图就是这个）。
--   改法：每次 redraw 按实测 W/H 重算 pan，把封面左边界钉在固定的 ART_LEFT 像素：
--       anchor_cx = ART_LEFT + 设计封面宽/2
--       pan       = (anchor_cx - W/2) / 当前实际封面宽
--   「当前实际封面宽」按 keepaspect 的 fit 实时算（min(W/dw, H/dh) * 2^zoom），
--   这样手动改高度（封面跟着变大变小）时封面中心仍停在同一像素，不会左右漂。
--   全屏不钉：全屏宽度远大于卡片，钉死会把封面推到窗口外，保持原来的比例 pan。
local art_pan_applied = 0
local ART_LEFT = 64      -- 封面左边界目标像素（用户指定，2026-12-14 23:26；原 96 偏宽）
local ART_GAP  = 64      -- 封面右边界到右侧文字起点的固定间距（2026-12-15 00:40 用户定：恒 64px，
                         -- 不随窗口宽度/拖动变；放不下 64px 就整块隐藏。之前 8 / 16 都嫌小）

-- 未加宽基准窗宽：music_rx 写死在基准窗的 60%
local function art_base_w()
    return (o.music_rx or 0) > 0 and o.music_rx / 0.60 or 1300
end

-- 右侧内容起点（与 art_redraw 里同一套算式）：窗口比基准窄时按 75% 收。
-- 2026-12-15：封面优先。左边界钉死在 ART_LEFT 之后，窗口一拉高封面就变宽
-- （video-zoom 固定，cover_w 随 H 长），固定像素的 music_rx 会被封面压住。
-- 这时把右侧内容（标题/歌词/列表）起点右移、可用宽度 RW 跟着缩窄，
-- 而不是反过来把封面往右推。上限 0.85W 只用来防止文字区宽度归零。
-- cover_w 传 nil 时按老行为（无封面的紧凑页 / 旧调用点）。
-- 封面在屏幕上实际占的横向范围（mpv 渲染结果，含 keepaspect 上下补边 / pan / zoom）。
-- 2026-12-15：这是唯一不漏项（par / crop / zoom / pad）的读法——`osd-dimensions` 的
-- ml / mr 就是左右黑边，所以封面左边界 = ml、右边界 = w - mr（w 是窗口宽）。
-- 自己用 video-params 推算只要有一项对不上就会差几像素，右侧文字就压到封面（用户截图）。
local function cover_visible(W)
    local d = mp.get_property_native("osd-dimensions") or {}
    local winw = d.w or W
    local ml, mr = d.ml or 0, d.mr or 0
    local vw = winw - ml - mr
    if not winw or winw <= 0 or vw <= 0 then return nil end
    return { x0 = ml, x1 = winw - mr, w = vw }
end

local function art_rx(W, cover_w, cover_right)
    -- 2026-12-15 00:40：有封面时起点只留一套口径 = 封面右边界 + ART_GAP（64）。
    -- 原先把 music_rx（窗口 60%）当起点：1300×700 是 780，封面右 666 → 初始空隙 114（用户：
    -- 「初始左右有很大的空隙」）；窗口一拉高封面变宽，起点改成 cover_right + 16 → 又「归 0」。
    -- 两套口径来回切就是漂移的根，现在恒定 64，窗口窄不窄都只影响 RW，不影响起点。
    if cover_w and cover_w > 0 then
        return math.max(ART_LEFT + cover_w, cover_right or 0) + ART_GAP
    end
    -- 无封面的紧凑页不走这里，这只是兜底旧口径
    return math.min(W * 0.75, (o.music_rx and o.music_rx > 0) and o.music_rx or W * 0.60)
end

-- 缩放后的封面实际宽度（像素）：等比装进窗口（keepaspect）后再乘 2^zoom
local function scaled_cover_w(W, H)
    local vp = mp.get_property_native("video-params") or {}
    local dw = vp.dw or vp.w or 0
    local dh = vp.dh or vp.h or 0
    if not W or W <= 0 or not H or H <= 0 or dw <= 0 or dh <= 0 then
        return artwork_width()
    end
    local cw = dw * math.min(W / dw, H / dh) * 2 ^ art_zoom()
    return cw > 0 and cw or artwork_width()
end

-- 封面中心的目标像素：左边界固定在 ART_LEFT，与当前窗口宽度无关。
-- 2026-12-15：基准必须是「当前实际封面宽」而不是设计宽 artwork_width()。
--   video-zoom 是固定的（art_zoom 按 music_h 算），改窗口高度时封面跟着变大/变小：
--   anchor = ART_LEFT + 设计宽/2 的话，左边界 = ART_LEFT + (设计宽 - 实际宽)/2，
--   窗口一拉高（实际宽 > 设计宽）就整体向左跑（用户实测）。改成实际宽后
--   left = w/2 - cover_w/2 + (ART_LEFT + cover_w/2 - w/2) = ART_LEFT，恒等成立。
local function art_anchor_cx(cover_w)
    return ART_LEFT + cover_w / 2
end

local function art_pan(W, H)
    local cover_w = scaled_cover_w(W, H)
    if cover_w <= 0 then return ART_PAN end
    if mp.get_property_native("fullscreen") then return ART_PAN end
    local w = (W and W > 0) and W or art_base_w()
    local pan = (art_anchor_cx(cover_w) - w / 2) / cover_w
    -- 兜底：封面左边界不许小于 ART_LEFT（右边让位已经由 art_rx 保证，这里不再拿 rx 反推 max_left，
    -- 否则 GAP 会被这次夹取吃掉），也不许整块跑出窗口左边。
    local left = (w - cover_w) / 2 + pan * cover_w
    if left > ART_LEFT then
        left = ART_LEFT
    elseif left < 4 then
        left = 4
    end
    pan = (left - (w - cover_w) / 2) / cover_w
    return pan
end

-- 只在数值真的变了才写属性：redraw 每 0.15s 一次，反复写会白刷 VO
local function art_pin(W, H)
    local dim = (W and H and W > 0 and H > 0) and { w = W, h = H }
        or (mp.get_property_native("osd-dimensions") or {})
    local want = art_pan(dim.w, dim.h)
    if math.abs(want - art_pan_applied) < 1e-4 then return end
    art_pan_applied = want
    mp.set_property_number("video-pan-x", want)
end

-- 卡片目标尺寸（与 cover-art / audio-info profile 的 geometry 同源，读 MyMPC.conf 的像素值）
local function art_expected_dims()
    if not art_has_cover then return 1200, 450 end
    local w, h = o.music_w, o.music_h
    if not w or w <= 0 or not h or h <= 0 then return nil end
    return w, h
end

-- 激活后短暂窗口内，真实 osd-dimensions 尚未跟上目标尺寸时返回目标尺寸；到位或超时即交回实测。
local function art_pending_dims()
    if not art_size_pending_until then return nil end
    if mp.get_time() > art_size_pending_until then
        art_size_pending_until = nil
        return nil
    end
    local tw, th = art_expected_dims()
    if not tw then return nil end
    local d = mp.get_property_native("osd-dimensions") or {}
    if d.w and d.h and math.abs(d.w - tw) <= 2 and math.abs(d.h - th) <= 2 then
        art_size_pending_until = nil
        return nil
    end
    return { w = tw, h = th }
end

local function art_position(on)
    mp.set_property("video-align-x", "0")
    mp.set_property("video-align-y", "0")
    mp.set_property_number("video-zoom", on and art_zoom() or 0)
    if on then
        local pd = art_pending_dims()
        if pd then art_pin(pd.w, pd.h) else art_pin() end
    else
        art_pan_applied = 0
        mp.set_property_number("video-pan-x", 0)
    end
end

-- 歌词区：当前行白色大字居中，上下各 3 行按距离渐暗。
-- 超长歌词按可用宽度换行（不截断）：每句先折成 1~3 行的小块，
-- 当前块居中，上方块向上堆、下方块向下堆，超出上下边界就不再画。
-- compact = 无封面的 1200x450 紧凑页：只显示当前句（单行模式），歌词区压在 OSC 底栏上方。
local function draw_lyric(a, W, H, RX, RW, compact, ytop)
    -- 有封面（1300x700）：按钮底在 0.399H，OSC 底栏自动隐藏，歌词区可用到 0.855H。
    -- 无封面（1200x450）：OSC 底栏占底部约 180px 且不会自动让位，内容必须压在 ~0.59H 以内。
    local y_top = ytop or (compact and (H * 0.430) or (H * 0.425))
    local y_bot = compact and (H * 0.920) or (H * 0.855)
    -- 字号按窗口高度取比例，与歌词格式（LRC/SRT/VTT/ASS）无关——所有格式同一套字号。
    -- 参照 ASS 原生设计：PlayResY=720 / Fontsize=52 ≈ 7.2% 窗口高。
    -- 有封面：当前行 5.2%（1300x700 约 36px）、其余行 3.4%（约 24px）。
    -- 无封面紧凑页：只画当前句，取 6.6%（1200x450 约 30px），最多折 2 行。
    local F_CUR = compact and (H * 0.100) or (H * 0.052)
    local F_OTH = compact and (H * 0.058) or (H * 0.034)
    local LH, GAP = 1.30, 0.45          -- 行高倍数 / 块间距（相对字号）
    local area_h = y_bot - y_top
    -- 折行上限按可用高度动态算，避免字号放大后当前块溢出到按钮区
    local function maxlines_for(fs, cap)
        local n = math.floor(area_h / (fs * LH))
        if n < 1 then n = 1 end
        if n > cap then n = cap end
        return n
    end

    local function emit(lines, y, fs, bold, col)
        local lh = fs * LH
        for i, s in ipairs(lines) do
            a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s%s}%s]],
                RX, y + (i - 1) * lh, fs, bold, NOTEXT, col, s)
        end
        return #lines * lh
    end

    -- 兜底：同目录没有可解析的歌词文件，但 mpv 挂着字幕轨（内嵌歌词等）
    if lyric and lyric.fallback then
        local txt = mp.get_property("sub-text") or ""
        if txt ~= "" then
            local lines = wrapN(esc((txt:gsub("\n", "  "))), F_CUR, RW, maxlines_for(F_CUR, 3))
            local total = #lines * F_CUR * LH
            emit(lines, (y_top + y_bot) / 2 - total / 2, F_CUR, [[\b1]], MENU_FG)
        end
        return
    end

    if not lyric or #lyric.lines == 0 then
        local F1, F2 = compact and (H * 0.052) or (H * 0.042),
                        compact and (H * 0.034) or (H * 0.028)
        local y = compact and (y_top + H * 0.012) or (y_top + H * 0.055)
        y = y + emit(wrapN("♪  这首歌曲没有歌词", F1, RW, 2), y, F1, [[\b1]], DIM1)
        y = y + (compact and (H * 0.016) or (H * 0.024))
        emit(wrapN("把同名 .lrc / .srt / .vtt / .ass 歌词放在歌曲旁边就会显示；也可以切换到「播放列表」。",
            F2, RW, compact and 2 or 4), y, F2, "", DIM2)
        return
    end

    local t = mp.get_property_number("time-pos") or 0
    local cur = 0
    for i, ln in ipairs(lyric.lines) do
        if ln.t <= t then cur = i else break end
    end
    local pending = false
    if cur == 0 then cur, pending = 1, true end   -- 还没唱到第一句：第一行占当前行位置但不高亮

    local function block(off, capov, fsov)
        local ln = lyric.lines[cur + off]
        if not ln or ln.s == "" then return nil end
        local col, fs, bold = DIM3, F_OTH, ""
        if off == 0 then
            if pending then col, fs, bold = DIM1, F_OTH, ""
            else col, fs, bold = MENU_FG, F_CUR, [[\b1]] end
        elseif off == -1 or off == 1 then col = DIM1
        elseif off == -2 or off == 2 then col = DIM2 end
        if fsov then fs = fsov end
        local cap = capov or (compact and 2 or (off == 0 and 3 or 2))
        local lines = wrapN(esc(ln.s), fs, RW, maxlines_for(fs, cap))
        if #lines == 0 then return nil end
        return { lines = lines, fs = fs, bold = bold, col = col,
                 h = #lines * fs * LH, gap = fs * GAP }
    end

    local midc = (y_top + y_bot) / 2
    local b0 = block(0)
    local y0 = b0 and (midc - b0.h / 2) or midc
    if b0 and not compact then emit(b0.lines, y0, b0.fs, b0.bold, b0.col) end

    if compact then
        -- 三行模式：上一句 / 当前句（居中高亮）/ 下一句。
        -- 三句都只占 1 行：超长时逐级缩小字号（不折行、不截断），
        -- 缩到下限仍放不下才用省略号——这样高亮行始终在中间，不会因为折行挤掉上下句。
        -- 歌词绝不截断：先逐级缩小字号争取一行放得下；
        -- 缩到下限仍放不下就整句换行（wrapN 给足 maxlines，不会出现省略号）。
        local function one_line(off)
            local base = block(off, 3)
            if not base then return nil end
            local floor = (off == 0) and (H * 0.066) or (H * 0.046)
            local fs = base.fs
            local b = base
            while #b.lines > 1 and fs > floor do
                fs = math.max(floor, fs * 0.94)
                b = block(off, 3, fs) or b
            end
            return b
        end

        local c = one_line(0)
        local cy = c and ((y_top + y_bot) / 2 - c.h / 2) or (y_top + y_bot) / 2
        if c then emit(c.lines, cy, c.fs, c.bold, c.col) end

        local y = cy
        for off = -1, -ART_COMPACT_NEXT, -1 do
            local b = one_line(off)
            if b then
                y = y - b.gap - b.h
                if y < y_top - H * 0.02 then break end
                emit(b.lines, y, b.fs, b.bold, b.col)
            end
        end
        y = cy + (c and c.h or 0)
        for off = 1, ART_COMPACT_NEXT do
            local b = one_line(off)
            if b then
                y = y + b.gap
                if y + b.h > y_bot + H * 0.02 then break end
                emit(b.lines, y, b.fs, b.bold, b.col)
                y = y + b.h
            end
        end
        return
    end

    local y = y0
    for off = -1, -3, -1 do
        local b = block(off)
        if b then
            y = y - b.gap - b.h
            if y < y_top - H * 0.02 then break end
            emit(b.lines, y, b.fs, b.bold, b.col)
        end
    end

    y = y0 + (b0 and b0.h or 0)
    for off = 1, 3 do
        local b = block(off)
        if b then
            y = y + b.gap
            if y + b.h > y_bot + H * 0.02 then break end
            emit(b.lines, y, b.fs, b.bold, b.col)
            y = y + b.h
        end
    end
end

local function art_redraw()
    if not art_on or not aov then return end
    local pending = art_pending_dims()
    local dim = pending or (mp.get_property_native("osd-dimensions") or {})
    local W, H = dim.w or o.music_w, dim.h or o.music_h
    if W <= 0 or H <= 0 then return end
    aov.res_x, aov.res_y = W, H
    -- 1.2.2：封面位置每次重画都按实测窗口尺寸重新钉一次。
    -- 手动拖宽窗口不会触发 art_decide，pan 就停在上次算的值上 → 封面随 W/2 右移。
    -- 这里用 redraw 的 W/H 兜底（0.15s 一次 + osd-dimensions observer），拖拽过程中也跟得住。
    if art_has_cover then art_pin(W, H) end

    -- 有封面（1300x700）：左封面 + 右内容（起点 60%）。
    -- 无封面（1200x450 紧凑页）：不画左半占位块，内容整体左移、用满窗口宽度；
    -- 但高度只有 450，OSC 底栏占底部约 180px 且不自动让位，所以所有元素必须压在 ~0.59H 以内。
    local compact = not art_has_cover
    -- 1.2.1：右侧内容起点固定在「未加宽」时的像素位置；加宽只扩右边，封面与左侧不动。
    -- 2026-12-15：有封面时把封面实际宽度算进去——封面优先，放不下就让右侧内容右移缩窄。
    local cover_w = art_has_cover and scaled_cover_w(W, H) or nil
    -- 封面右边界：推算值 + mpv 实测值取大（实测 = osd-dimensions 的 w - mr）
    local cover_right = cover_w and (ART_LEFT + cover_w) or 0
    -- 目标尺寸兜底阶段 osd-dimensions 的 ml/mr 还是旧窗口的，不能拿来校准封面右边界
    local vis = (art_has_cover and not pending) and cover_visible(W) or nil
    if vis then cover_right = math.max(cover_right, vis.x1) end
    local rx = art_rx(W, cover_w, cover_right)
    local RX = art_has_cover and rx or (W * 0.035)
    -- 窗口已经窄到「封面右边缘 + 间距」顶住右边，或右侧只剩 <180px 残条（实测 760×700 → RW=55
    -- 标题被拆成 "En/d…"、胶囊压成白边；1300×1200 → RW=149，按钮直接切出窗口）：整块隐藏，只留封面。
    local hide_right = art_has_cover and cover_w
        and (cover_right + ART_GAP >= W or (W - rx - W * 0.03) < 180)
    local RW = math.max(W - RX - W * 0.03, 24)   -- 可用宽度（封面优先时可能被压得很窄）
    local title  = mp.get_property("media-title") or "(no title)"
    local artist = mp.get_property("metadata/by-key/artist") or ""
    local album  = mp.get_property("metadata/by-key/album") or ""
    local codec  = mp.get_property("audio-codec-name") or "-"
    local sr     = mp.get_property_number("audio-params/samplerate") or 0
    local ch     = mp.get_property_number("audio-params/channel-count") or 0
    local fmt    = string.format("%s   %g kHz   %d ch", codec:upper(), sr / 1000, ch)
    local pl     = mp.get_property_native("playlist") or {}
    local pos    = mp.get_property_number("playlist-pos", -1) or -1
    local has_lyric = (lyric ~= nil and (lyric.fallback or #lyric.lines > 0))
    local tab = art_tab or (has_lyric and "lyric" or "list")

    local a = {}

    -- ⓪a 窗口窄过封面：右侧（标题/艺人/格式/胶囊/歌词/列表）整块不画，只留封面。
    -- 2026-12-15 用户要求：动态读封面实际宽度，右边内容被封面锁住边界；放不下时全隐，
    -- 不留 20~60px 的残条文字（比压封面或挤成省略号干净）。封面本身是 vo 输出，不受影响。
    if hide_right then
        art_hit, art_btn = {}, {}
        art_rect = { x0 = 0, y0 = 0, x1 = 0, y1 = 0 }
        mp.set_mouse_area(0, 0, 0, 0, ART_SECTION)
        aov.data = ""
        aov:update()
        return
    end

    -- ⓪ 无封面时不再画左半占位块：内容左移后整个窗口都用来显示歌词/列表

    -- ① 标题（最多 2 行）。紧凑页允许 2 行不缩字号，下方元素按流式布局自动下移；
    -- 有封面页保持固定坐标。
    local F_TITLE = compact and (H * 0.100) or (H * 0.062)
    local y_title = compact and (H * 0.055) or (H * 0.07)
    local tlines = wrap2(esc(title), F_TITLE, RW)
    for i, ln in ipairs(tlines) do
        a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f\b1%s%s}%s]],
            RX, y_title + (i - 1) * F_TITLE * 1.2, F_TITLE, NOTEXT, MENU_FG, ln)
    end
    -- 紧凑页流式游标：标题占几行，下面的元素就从标题底下接着排
    local cur_y = y_title + #tlines * F_TITLE * 1.2
    -- ② 艺人 · 专辑（专辑名常超长，必须按可用宽度截断）
    local sub = artist
    if album ~= "" then sub = sub ~= "" and (sub .. "  ·  " .. album) or album end
    local F_SUB = compact and (H * 0.036) or (H * 0.034)
    if sub ~= "" then
        a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s}%s]],
            RX, compact and cur_y or (H * 0.22), F_SUB, NOTEXT, DIM1, fit1(esc(sub), F_SUB, RW))
    end
    cur_y = cur_y + (compact and (F_SUB * 1.45) or 0)
    -- ③ 格式标签
    a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s}%s]],
        RX, compact and cur_y or (H * 0.285), compact and (H * 0.028) or (H * 0.026),
        NOTEXT, DIM2, esc(fmt))
    cur_y = cur_y + (compact and (H * 0.050) or 0)

    -- ④「歌词 / 播放列表 N」两个胶囊按钮（点击切换，VisionMPV 同款交互）
    local btn_y = compact and cur_y or (H * 0.345)
    local btn_h = compact and (H * 0.068) or (H * 0.054)
    local F_BTN = compact and (H * 0.032) or (H * 0.026)
    local labels = {
        { key = "lyric", text = "歌词" },
        { key = "list",  text = string.format("播放列表 %d", #pl) },
    }
    local bx = RX
    art_btn = {}
    for _, b in ipairs(labels) do
        local tw = str_w(b.text, F_BTN) + W * 0.032
        -- 封面优先把右侧挤窄时按钮也可能放不下：缩到窗口内并截断文字，别让胶囊跑出窗口。
        local room = W * 0.97 - bx
        if tw > room then tw = math.max(room, W * 0.08) end
        local btext = fit1(esc(b.text), F_BTN, math.max(tw - W * 0.016, W * 0.02))
        local on = (tab == b.key)
        a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l %.0f 0 l %.0f %.0f l 0 %.0f{\p0}]],
            bx, btn_y, on and ONBG or OFFBG, tw, tw, btn_h, btn_h)
        a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f\b1%s%s}%s]],
            bx + W * 0.016, btn_y + btn_h * 0.20, F_BTN, NOTEXT,
            on and [[\c&H101010&]] or MENU_FG, btext)
        art_btn[#art_btn + 1] = { tab = b.key, x0 = bx, y0 = btn_y, x1 = bx + tw, y1 = btn_y + btn_h }
        bx = bx + tw + W * 0.012
    end

    -- ⑤ 内容区
    local rect = { x0 = RX, y0 = btn_y, x1 = bx, y1 = btn_y + btn_h }
    art_hit = {}
    local ctop = compact and (btn_y + btn_h + H * 0.022) or nil
    if tab == "lyric" then
        draw_lyric(a, W, H, RX, RW, compact, ctop)
    else
        local row_h = H * 0.062
        local y0 = compact and ctop or (H * 0.455)
        local F_ROW = compact and (H * 0.032) or (H * 0.028)
        -- 可见行数：紧凑页高度只有 450、底部要让给 OSC 底栏，只放得下 2 行
        local rows = compact and 2 or ART_ROWS
        local tail = compact and 1 or ART_TAIL
        -- 可滚动的最大首行：比「刚好填满 rows 行」再多 tail 行，
        -- 这样最后一项能滚到中部，避开 OSC 底栏重叠区
        local maxf = math.max(0, #pl - rows + tail)
        local first = art_scroll
        if first == nil then first = (pos >= 0) and pos or 0 end   -- 未手动滚动时跟随当前项
        first = math.max(0, math.min(maxf, first))
        art_first = first

        local mp_pos = mp.get_property_native("mouse-pos") or {}
        local mx, my = mp_pos.x or -1, mp_pos.y or -1
        local mhover = mp_pos.hover ~= false   -- 移出窗口后 x/y 仍留着旧值，必须看 hover
        -- 行高亮条本来就比文字左扩 0.008W（≈10px），封面优先会正好压进封面 → 夹住不让过封面右边界。
        local hx0 = RX - W * 0.008
        if art_has_cover and cover_w and cover_w > 0 then
            hx0 = math.max(hx0, ART_LEFT + cover_w + 4)
        end
        for slot = 1, rows do
            local index = first + slot
            local e = pl[index]
            if not e then break end
            local y = y0 + (slot - 1) * row_h
            local name = ""
            if e.filename then
                name = e.filename:find("://") and e.filename or select(2, utils.split_path(e.filename))
            end
            local cur = (index - 1) == pos
            local prefix = cur and "▶  " or string.format("%2d  ", index)
            local name_w = RW - str_w(prefix, F_ROW) - W * 0.01
            local label = fit1(esc(name), F_ROW, name_w)
            art_hit[#art_hit + 1] = { index = index, x0 = hx0, y0 = y, x1 = RX + RW, y1 = y + row_h * 0.92 }
            local hover = (not cur) and mhover and mx >= hx0 and mx <= RX + RW
                and my >= y and my <= y + row_h * 0.92
            if cur or hover then
                a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l %.0f 0 l %.0f %.0f l 0 %.0f{\p0}]],
                    hx0, y, cur and BARBG or HOVERBG, RW, RW, row_h * 0.92, row_h * 0.92)
            end
            if cur then
                a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f\b1%s%s}%s%s]],
                    RX, y + row_h * 0.12, F_ROW, NOTEXT, MENU_SEL, prefix, label)
            else
                a[#a + 1] = string.format([[{\an7\pos(%.0f,%.0f)\fs%.0f%s%s}%s%s]],
                    RX, y + row_h * 0.12, F_ROW, NOTEXT, DIM1, prefix, label)
            end
        end

        -- 滚动条：只要还能滚（maxf > 0）就画，位置随首行变化
        if maxf > 0 then
            local track = rows * row_h - H * 0.02
            local thumb = math.max(H * 0.04, track * rows / (#pl + tail))
            local ty = y0 + H * 0.01 + (track - thumb) * (first / maxf)
            a[#a + 1] = string.format([[{\an7\p1\pos(%.0f,%.0f)%s}m 0 0 l %.0f 0 l %.0f %.0f l 0 %.0f{\p0}]],
                RX + RW + W * 0.008, ty, DIM2, W * 0.004, W * 0.004, thumb, thumb)
        end
        -- 列表 tab 才把列表区并入可交互矩形（歌词 tab 不需要滚轮，避免白占 OSC 的滚轮）
        rect.y1 = y0 + rows * row_h
        rect.x0 = math.min(rect.x0, hx0)
        rect.x1 = math.max(rect.x1, RX + RW)
    end

    -- 列表热区不能压住 OSC 标题行：有封面时列表能画到窗口底部，循环/列表按钮
    -- 就在那一带，点击会被列表行抢走（落在尾部空行时完全没反应）。
    -- OSC 每次布局会把标题行上沿（osd 像素）写到 user-data，这里据此裁剪。
    local osc_top = mp.get_property_native('user-data/osc-title-top')
    if type(osc_top) == 'number' and osc_top > rect.y0 then
        rect.y1 = math.min(rect.y1, osc_top)
    end

    art_rect = rect
    mp.set_mouse_area(math.floor(rect.x0), math.floor(rect.y0),
                      math.floor(rect.x1), math.floor(rect.y1), ART_SECTION)
    aov.data = table.concat(a, "\n")
    aov:update()
end

-- 滚轮：每次 2 行，clamp 到 [0, #pl - 6 + ART_TAIL]（含尾部空行，最后一项可滚到中部）
local function art_wheel(up)
    if not art_on then return end
    local pl = mp.get_property_native("playlist") or {}
    -- 与 art_redraw 的列表 tab 保持同一套 rows/tail（紧凑页只有 2 行可见）
    local compact = not art_has_cover
    local rows = compact and 2 or ART_ROWS
    local tail = compact and 1 or ART_TAIL
    local maxf = math.max(0, #pl - rows + tail)
    art_scroll = math.max(0, math.min(maxf, (art_first or 0) + (up and -2 or 2)))
    art_redraw()
end

-- 切集前保存当前进度：mpv 只在退出 / loadfile replace 时写 watch-later，音乐页列表点选（playlist-play-index）不写。
-- 只在设置页「保留播放进度」（save-position-on-quit=yes）开启时生效。
local function save_watch_later_before_switch()
    if mp.get_property_native("options/save-position-on-quit") then
        mp.commandv("write-watch-later-config")
    end
end

-- 点击：先测两个按钮（切 tab），再测列表行（跳到该首）
local function art_click()
    if not art_on then return end
    local m = mp.get_property_native("mouse-pos") or {}
    local mx, my = m.x or -1, m.y or -1
    for _, b in ipairs(art_btn) do
        if mx >= b.x0 and mx <= b.x1 and my >= b.y0 and my <= b.y1 then
            art_tab = b.tab
            art_scroll = nil
            art_redraw()
            return
        end
    end
    for _, h in ipairs(art_hit) do
        if mx >= h.x0 and mx <= h.x1 and my >= h.y0 and my <= h.y1 then
            save_watch_later_before_switch()
            mp.commandv("playlist-play-index", tostring(h.index - 1))
            return
        end
    end
end

-- 分区启用判定：只有鼠标落在交互矩形内才启用，否则 wheel 会全局抢走 OSC 底栏的滚轮
local function art_sec_update()
    local want = false
    if art_on and art_rect then
        local m = mp.get_property_native("mouse-pos") or {}
        want = m.hover ~= false and m.x ~= nil and m.y ~= nil
            and m.x >= art_rect.x0 and m.x <= art_rect.x1
            and m.y >= art_rect.y0 and m.y <= art_rect.y1
    end
    if want then
        -- 每次都重新 enable，不只在状态翻转时：enable 会把分区插到活动栈顶，
        -- 而 find_any_bind_for_key 是从栈顶往下找，栈顶那个赢。OSC 底栏一可见就会
        -- enable 它的 input 段压到我们上面，列表第 6 行正落在底栏 180 区域内。
        mp.enable_key_bindings(ART_SECTION)
        if not art_sec_on then
            -- 鼠标刚从窗口外进来时，mpv 处理那次 mouse_move 的瞬间我们还没 enable，
            -- mouse_section 会被 OSC 抢走；随后「上一次按下是鼠标键」的点击走独占
            -- 捕获路径查 mouse_section，点击就落空了。这里补一次 mouse_move 让它重算。
            mp.commandv("keypress", "MOUSE_MOVE")
        end
        art_sec_on = true
    elseif art_sec_on then
        mp.disable_key_bindings(ART_SECTION)
        art_sec_on = false
    end
end

mp.set_key_bindings({
    {"mbtn_left", nil, art_click},
    {"mbtn_left_dbl", "ignore"},
    {"wheel_up", function() art_wheel(true) end},
    {"wheel_down", function() art_wheel(false) end},
}, ART_SECTION, "force")
mp.set_mouse_area(0, 0, 0, 0, ART_SECTION)
mp.observe_property("mouse-pos", "native", function() art_sec_update() end)
mp.observe_property("playlist-pos", "native", function() art_scroll = nil end)

local function art_stop(keep_visual)
    -- 无条件还原定位属性，不看 art_on：cover-art profile 的 profile-restore=copy
    -- 会在退出 profile 时把「命中时保存的值」写回（正是 art 的 zoom/pan），
    -- 时机晚于 end-file/file-loaded 首判。若这里靠 art_on 标志跳过，视频会被
    -- 永久缩小左移。实测切视频后 zoom/pan 一直是 -0.22/-0.42 就是这个原因。
    -- 1.2.2：退出进程（end-file reason=quit）传 keep_visual=true：
    -- 最后一帧保持音乐卡片原样，不还原 zoom/pan、不摘 overlay、不动 sid。
    -- 否则还原瞬间会先变回「仅封面」再关窗，肉眼能看到一闪。
    art_size_pending_until = nil
    if keep_visual then
        art_on = false
        if atimer then atimer:kill(); atimer = nil end
        if art_sec_on then mp.disable_key_bindings(ART_SECTION); art_sec_on = false end
        mp.set_mouse_area(0, 0, 0, 0, ART_SECTION)
        return
    end
    art_position(false)
    art_on = false
    if aov then aov:remove() end
    if atimer then atimer:kill(); atimer = nil end
    if art_sec_on then mp.disable_key_bindings(ART_SECTION); art_sec_on = false end
    mp.set_mouse_area(0, 0, 0, 0, ART_SECTION)
    if art_sid_saved ~= nil then
        mp.set_property("sid", art_sid_saved)
        art_sid_saved = nil
    end
    if art_sub_margin_saved ~= nil then
        mp.set_property_number("sub-margin-y", art_sub_margin_saved)
        art_sub_margin_saved = nil
    end
    art_rect, art_hit, art_btn, art_scroll, art_tab = nil, {}, {}, nil, nil
end

local function art_decide()
    load_lyric()
    local active = music_should()
    if active then
        if not aov then
            local ok, created = pcall(mp.create_osd_overlay, "ass-events")
            if not ok or not created then
                msg.warn("[MyMPC/ui] 音乐页 overlay 创建失败，已跳过")
                return
            end
            aov = created
        end
        art_has_cover = select(1, scan_tracks())
        local was_on = art_on
        art_on = true
        -- 1.2.2：刚激活时 osd-dimensions 还是旧窗口，先用卡片目标尺寸摆位/排版，
        -- 让 cover-art profile 把窗口开到卡片尺寸后的第一帧就是卡片（否则先闪一帧「仅封面」）。
        if not was_on then art_size_pending_until = mp.get_time() + 1.0 end
        art_position(true)
        -- 歌词自己解析显示，mpv 的 sub 轨就别再在窗口底部画一遍。
        -- 兜底模式（靠 sub-text）必须保留 sid，否则读不到内容；改为把字幕推到窗口外。
        if art_sid_saved == nil and art_sub_margin_saved == nil then
            if lyric and lyric.fallback then
                art_sub_margin_saved = mp.get_property_number("sub-margin-y") or 34
                mp.set_property_number("sub-margin-y", 99999)
            else
                art_sid_saved = mp.get_property("sid") or "auto"
                mp.set_property("sid", "no")
            end
        end
        art_redraw()
        art_sec_update()   -- 鼠标可能早已停在列表区内，observer 不会补发
        -- 定时器里也要带 art_sec_update：鼠标静止时 mouse-pos observer 不触发，
        -- 而 OSC 底栏随时可能 enable 它的 input 段压到我们头上，必须周期性重压栈顶。
        if not atimer then
            atimer = mp.add_periodic_timer(0.15, function() art_redraw(); art_sec_update() end)
        end
    else
        art_stop()
    end
end

-- 封面 image 标志比 file-loaded 晚到（同 RTX 段的坑）：current-tracks 一变就重判
mp.observe_property("current-tracks", "native", function()
    if pending_kind ~= nil then return end
    mp.add_timeout(0.15, function()
        if pending_kind == nil then art_decide() end
    end)
end)
-- 1.2.2：track-list 比 file-loaded 早 ~150ms（冷启动 0.02s / 切集 ~6ms），
-- 一出现就定下界面档位：冷启动时 profile 赶在窗口创建前就位；
-- 切集时旧档位/旧画面一直保持到这一刻，档位真的变了才立刻拆旧界面，同档位等 file-loaded 重画。
mp.observe_property("track-list", "native", function()
    local tl = mp.get_property_native("track-list") or {}
    if tl[1] == nil then return end   -- 切集间隙/退出：保持旧档位不动，等下一个文件或 idle
    local newk = ui_kind_for(tl)
    if newk == ui_kind_applied then return end
    if hold_visual or pending_kind ~= nil or art_on or no_art then
        -- 切集中且界面档位要变（封面↔视频 / 封面↔无封面紧凑页）：
        -- 旧画面继续保持到新文件真正开始播放（playback-restart）再一帧切过去，
        -- 免得旧帧被新 profile 的 geometry/zoom/pan 带偏，或先缩成 202x180 小窗。
        pending_kind = newk or false
        return
    end
    set_ui_kind(newk)
end)
-- 新文件第一帧就绪：把切集期间挂起的档位切换一次性落地
local size_guard   -- ①f 定义（后面赋值），这里先声明供切集落地后补尺寸守护
mp.register_event("playback-restart", function()
    hold_visual = false
    if pending_kind == nil then
        -- 1.2.2：兼容 ①d「切集时沿用当前窗口大小」开关（关闭态 = 每集按新视频尺寸重新开窗）。
        -- 1.2.2 的切集冻结（core-idle 把当前尺寸写回 geometry）和 force-window 会把窗口
        -- 锁在上一集尺寸，开关关了也不重开。这里在新视频第一帧就绪时清空 geometry，交回
        -- mpv 的 auto-window-resize（mpv.conf 恒为 yes）按新视频尺寸重新适配窗口。
        -- 音频档位（cover/compact）与开关开启态（沿用用户尺寸）都不在这里动。
        if not o.keep_window_size then
            local tl = mp.get_property_native("track-list") or {}
            for _, t in ipairs(tl) do
                if t.type == "video" and not (t.image or t.albumart) then
                    mp.set_property("auto-window-resize", "yes")
                    mp.set_property("geometry", "")
                    break
                end
            end
        end
        return
    end
    local k = pending_kind
    pending_kind = nil
    set_ui_kind((k == false) and nil or k)
    if k == "compact" then
        -- cover-art 的 profile-restore=copy-equal 仍可能把 geometry 冲掉（竞态时值还相等），
        -- 这里紧跟 user-data 立刻写回，且不能先做同步属性查询
        -- （get_property_native 会被正在初始化 VO 的 core 阻塞 ~100ms）。
        mp.set_property("geometry", "1200x450")
    end
    art_decide()
    prefer_internal_audio()
    load_lyric()
    decide()
    -- 与 file-loaded 同样的兜底重判（属性就绪后再画一次，避免首帧文字/尺寸不对）
    mp.add_timeout(0.2, function() prefer_internal_audio(); load_lyric(); decide(); art_decide() end)
    if size_guard then
        for _, t in ipairs({ 0.35, 0.9, 1.6 }) do mp.add_timeout(t, size_guard) end
    end
    if k == "compact" then
        -- 兜底：VO 晚建/尺寸竞态时再压回 1200x450
        for _, t in ipairs({ 0.03, 0.12, 0.3 }) do
            mp.add_timeout(t, function()
                if ui_kind_applied ~= "compact" or mp.get_property_native("fullscreen") then return end
                local d = mp.get_property_native("osd-dimensions") or {}
                if not d.w or math.abs(d.w - 1200) > 2 or math.abs(d.h - 450) > 2 then
                    mp.set_property("geometry", "1200x450")
                end
            end)
        end
    end
end)
-- idle（文件关掉/空窗）时释放档位，让 [no-file] 的 640x360 空窗接管
mp.observe_property("idle-active", "bool", function(_, v)
    if v then
        hold_visual = false
        pending_kind = nil
        set_ui_kind(nil)
    end
end)
-- 窗口尺寸变化时重画（res_x/res_y 跟着 osd-dimensions 走）
mp.observe_property("osd-dimensions", "native", function() if art_on then art_redraw() end end)

-- 1.2.2：关闭播放器时冻结窗口尺寸，消除「先缩回默认小窗再退出」的闪一下。
-- 根因：quit → core-idle 翻 true → 文件轨被摘 → audio-info.conf 的条件 profile
-- 在退出前重新求值（[no-art] 写 1200x450 / [cover-art] 的 profile-restore=copy 还原），
-- VO 真的把窗口改小一次才关。profile-cond 已加 core-idle 门挡掉 [no-art] 重入，
-- 这里再在 core-idle 翻 true 的瞬间把最后一次有效尺寸写回 geometry，
-- 把 [cover-art] 还原 / 切集竞态的影响一并压住。正常播放中不改 geometry，
-- 用户手拖窗口照常；切集时下一首会重新按自身规则开窗。
local freeze_w, freeze_h
mp.observe_property("osd-dimensions", "native", function(_, d)
    if d and d.w and d.h and d.w > 100 and d.h > 100 then
        freeze_w, freeze_h = d.w, d.h
    end
end)
mp.observe_property("core-idle", "bool", function(_, v)
    if v and freeze_w and freeze_h then
        mp.set_property("geometry", string.format("%dx%d", freeze_w, freeze_h))
    end
end)

mp.register_event("file-loaded", function()
    -- 1.2.2：切集换档位（封面↔视频/紧凑页）时，画面继续保持旧 UI 到 playback-restart
    -- 由上面那个处理函数统一落地；这里若提前跑 art_decide 会先把旧封面拆掉/归零，
    -- 露出半截错位画面。同档位切集则照常往下走，用新文件数据重画。
    if hold_visual and pending_kind == nil then
        local tl = mp.get_property_native("track-list") or {}
        local newk = ui_kind_for(tl)
        if newk ~= ui_kind_applied then
            pending_kind = newk or false
        else
            hold_visual = false
        end
    end
    if pending_kind ~= nil then return end
    -- 1.2.2：art_decide 必须最先跑，别排在 prefer_internal_audio/load_lyric 后面。
    -- 卡片模式有封面时，首帧会在 cover-art profile 把窗口改成卡片尺寸后立刻渲染；
    -- 晚几十毫秒才设 zoom/pan 和 overlay，就会先看到一帧「仅封面」居中画面再切卡片。
    art_decide()
    prefer_internal_audio()
    load_lyric()
    decide()
    mp.add_timeout(0.2, function()
        if pending_kind ~= nil then return end
        prefer_internal_audio(); load_lyric(); decide(); art_decide()
    end)  -- 兜底：属性初始化完成后再判一次
    -- 再晚一拍兜底：cover-art profile 的 profile-restore=copy 退出时机可能晚于上面两次，
    -- 它会把 art 的 zoom/pan 写回。非音频/无封面页时强制再还原一次，视频画面才不错位。
    -- 1.2.2：切集/挂起切换期间跳过，否则会把旧卡片正在用的 zoom/pan 提前归零。
    mp.add_timeout(1.0, function()
        if pending_kind ~= nil or hold_visual then return end
        if not art_should() then art_position(false) end
    end)
end)
mp.register_event("end-file", function(ev)
    local reason = ev and ev.reason
    local quitting = reason == "quit"
    local pos = mp.get_property_number("playlist-pos", -1) or -1
    local cnt = mp.get_property_number("playlist-count", 0) or 0
    -- 后面还有没有下一项要播：playlist-next 时 pos 已指向下一项（reason=stop）；
    -- 自然播完（eof）时 pos 还是当前项，下一项是 pos+1。
    local continuing = false
    if not quitting and pos >= 0 and cnt > 0 then
        if reason == "stop" then continuing = pos < cnt
        else continuing = (pos + 1 < cnt) end
    end
    if timer then timer:kill(); timer = nil end
    -- 画面刷新定时器也停掉：衔接期间不再用空属性/旧数据重画，画面停在最后一帧
    if atimer then atimer:kill(); atimer = nil end
    pending_kind = nil   -- 上一段切集若没走到 playback-restart（文件报错等），作废挂起的切换
    hold_visual = false
    lyric, lyric_path = nil, nil
    if continuing then
        -- 1.2.2 切集：旧画面原样冻结（overlay / zoom / pan / 窗口尺寸 / 档位都不动），
        -- 等新文件 track-list 出现（~6ms）决定保留还是挂起切换，playback-restart 一帧落地。
        -- 同时开 force-window：切到无封面音频（新文件暂无视频轨）时 mpv 不会再拆窗重建，
        -- 窗口全程不消失。只在切集时开（不在启动时开，否则冷启动会先弹出默认 960x540 窗）。
        mp.set_property("force-window", "yes")
        hold_visual = true
        return
    end
    if quitting then
        -- 退出：保持最后一帧原样到关窗（1.2.2 关闭闪小窗的修法）
        art_stop(true)
        return
    end
    -- 列表播完（eof）可能立刻退出（idle=once），也可能停在空窗（idle=yes）：
    -- 先冻结旧画面；0.2s 后还活着说明停在 idle，再正常收尾交给 [no-file]。
    mp.add_timeout(0.2, function()
        if mp.get_property_native("idle-active") then
            no_art = false
            if ov then ov:remove() end
            art_stop(false)
            set_ui_kind(nil)
            decide()
        end
    end)
end)

-- ============================================================
-- ①a 底部细横线进度条（2026-11-23 新增，移植自 mpv-lazy/uosc 的 progress）
--   窗口模式与全屏都显示（用户选定「始终显示」，与 mpv-lazy 的 windowed 不同）。
--   外观：贴屏幕底部一条细横线游标（默认约屏宽 1/60），随 time-pos/duration
--         左右移动——就是 mpv-lazy 里那个"短横线"。不画整条轨道（透明），
--         只显示游标本身；颜色用主题绿（与设置界面强调色一致）。
--   纯音频无封面时信息窗自己画了进度条，这里跳过，避免两条叠着。
--   开关 osd_progress 写 script-opts/MyMPC.conf（EXE 默认 yes）。
-- ============================================================
local pov, ptimer, pg_ok = nil, nil, false
local PG_COLOR  = [[\c&HBEF6A3&]]   -- 游标：主题绿 #A3F6BE（ASS BGR 写法，与 App 强调色一致）

local function pg_draw()
    if not pg_ok or not o.osd_progress then return end
    if no_art then return end   -- 纯音频无封面：信息窗已画进度条，不重复
    local dim = mp.get_property_native("osd-dimensions") or {}
    local W, H = dim.w or 640, dim.h or 360
    if W <= 0 or H <= 0 then return end
    pov.res_x, pov.res_y = W, H

    local dur = mp.get_property_number("duration") or 0
    local pos = mp.get_property_number("time-pos") or 0
    local pct = dur > 0 and pos / dur or 0
    if pct < 0 then pct = 0 end
    if pct > 1 then pct = 1 end

    local cursor_w = math.max(12, math.floor(W / 60))
    local cursor_x = math.floor((W - cursor_w) * pct)
    local a = {}
    -- 只画游标，不画整条轨道（轨道透明）；\an7 左上对齐，pos(x, H-2) 让 2px 高的线贴屏幕底部
    a[#a + 1] = string.format([[{\an7\p1\pos(%d,%d)%s}m 0 0 l %d 0 l %d 2 l 0 2{\p0}]],
        cursor_x, H - 2, PG_COLOR, cursor_w, cursor_w)
    pov.data = table.concat(a, "\n")
    pov:update()
end

local function pg_decide()
    if not o.osd_progress then
        if pov then pov:remove() end
        if ptimer then ptimer:kill(); ptimer = nil end
        pg_ok = false
        return
    end
    if not pov then
        local ok, created = pcall(mp.create_osd_overlay, "ass-events")
        if not ok or not created then
            msg.warn("[MyMPC/ui] 不支持 ass-events overlay，底部进度条跳过")
            o.osd_progress = false
            return
        end
        pov = created
    end
    pg_ok = true
    -- 纯音频无封面时信息窗已有进度条，不重复画
    if no_art then
        if pov then pov:remove() end
    else
        pg_draw()
    end
    if not ptimer then ptimer = mp.add_periodic_timer(0.10, pg_draw) end
end

mp.register_event("file-loaded", function()
    pg_decide()
end)
mp.register_event("end-file", function()
    if pov then pov:remove() end
    if ptimer then ptimer:kill(); ptimer = nil end
    pg_ok = false
end)
-- 窗口尺寸变化时重画（res_x/res_y 要跟着 osd-dimensions 走）
mp.observe_property("osd-dimensions", "native", function() pg_draw() end)

-- ============================================================
-- ①b 全屏系统时间（1.1.6 新增）
--   os.date() 取的是操作系统本地时间，不是 time-pos / 视频时间码。
--   只在 fullscreen=yes 时画；窗口模式一退出全屏就 remove，不留残影。
--   独立 ass-events overlay，与底部进度条、无封面信息窗各画各的，互不覆盖。
--   2026-12-10 样式调整：fs=24（原 16 偏小），Arial 粗体 + 半透明（alpha&H80& = 50%），
--   去描边去阴影（\bord0\shad0）；右上角用 \an9 + pos(W-14,8) 贴边。
--   alpha 不能太大：无描边时字本身难辨，&H80& 是 50%-70% 区间里最实的一端。
-- ============================================================
local clov = nil
local function clock_draw()
    if o.fs_clock == "off" or not mp.get_property_native("fullscreen") then
        if clov then clov:remove() end
        return
    end
    local dim = mp.get_property_native("osd-dimensions") or {}
    local W, H = dim.w or 0, dim.h or 0
    if W <= 0 or H <= 0 then return end
    if not clov then
        local ok, created = pcall(mp.create_osd_overlay, "ass-events")
        if not ok or not created then
            msg.warn("[MyMPC/ui] 不支持 ass-events overlay，全屏系统时间跳过")
            o.fs_clock = "off"
            return
        end
        clov = created
    end
    clov.res_x, clov.res_y = W, H
    local x, an = 14, 7
    if o.fs_clock == "right" then x = W - 14; an = 9 end
    clov.data = string.format([[{\an%d\pos(%d,8)\fs24\bord0\shad0\fnArial\b1\alpha&H80&\c&HFFFFFF&}%s]],
        an, x, os.date("%H:%M"))
    clov:update()
end

if o.fs_clock ~= "off" then
    mp.add_periodic_timer(1, clock_draw)
    mp.observe_property("fullscreen", "native", clock_draw)
    mp.observe_property("osd-dimensions", "native", clock_draw)
    mp.register_event("file-loaded", clock_draw)
    mp.register_event("end-file", function() if clov then clov:remove() end end)
end

-- ============================================================
-- ①d 切集沿用当前窗口大小（1.1.6 新增，默认关）
--   不能直接在 mpv.conf 写 auto-window-resize=no：本机实测那样首次打开视频
--   会停在 mpv 的默认 960×540，而不是视频 100%（1280×720）。
--   正解是首集加载并开窗完成后（file-loaded + 0.5s）才翻成 no：
--   首集照常按视频尺寸开窗，之后 playlist-next / prev 不再按新视频尺寸重置，
--   手动拖过的窗口像素尺寸原样继承。翻一次即可，整个进程会话都保持。
-- ============================================================
if o.keep_window_size then
    local flipped = false
    local saved_w, saved_h = nil, nil
    local settling = false
    -- 供 ①f 跨界复位用：音频页期间从不记尺寸，这里清一下防残留（见 ①f 注释）
    keep_forget = function() saved_w, saved_h = nil, nil end
    local function remember()
        -- 过渡期（切集时 current-tracks/video 会短暂为 nil）+ 全屏都不记
        if settling or mp.get_property_native("fullscreen") then return end
        if not mp.get_property_native("current-tracks/video") then return end
        local d = mp.get_property_native("osd-dimensions") or {}
        if d.w and d.h and d.w > 0 and d.h > 0 then
            -- 硬过滤：1200x450 是 [no-art] profile 的特征尺寸窗，绝不能当成用户尺寸记住。
            -- 实测多次切集时窗口先变 1200x450、current-tracks/video 那一刻还是旧视频
            -- （非 nil），0.2s 轮询撞上就把它写进 geometry，之后 profile-restore 一直
            -- 还原成 1200x450，窗口卡死。这里直接从源头掐断污染。
            if d.w < 320 or d.h < 200 then return end
            -- 1200x450 是 [no-art] profile 的特征尺寸窗，同样不能当成用户尺寸记住。
            if math.abs(d.w - 1200) <= 2 and math.abs(d.h - 450) <= 2 then return end
            -- 音乐卡片尺寸是 [cover-art] profile 的特征尺寸窗，同样不能记（1.2.1 起随档位/加宽变化）。
            -- 回归教训：漏了这一条，播有封面音频时音乐页尺寸被当用户尺寸写进 geometry，
            -- 切到无封面音频后 [no-art] 的 profile-restore=copy 把它还原回来，
            -- 加上 restore() 再拉一次，1200x450 的无封面窗就被撑成音乐页尺寸。
            if math.abs(d.w - o.music_w) <= 2 and math.abs(d.h - o.music_h) <= 2 then return end
            -- 判据与 cover-art.conf 的 profile-cond 同源：封面 profile 命中期间一律不记，
            -- 免得用户把音乐页拖大后被误当成"通用用户尺寸"带到别的场景。
            if mp.get_property_native("current-tracks/video/image") == true then return end
            local changed = not saved_w or math.abs(saved_w - d.w) > 2 or math.abs(saved_h - d.h) > 2
            saved_w, saved_h = d.w, d.h
            -- 关键：稳定态就把 geometry 选项同步成当前窗口尺寸。
            -- audio-info.conf 的 [no-art] profile 切集瞬间会把 geometry 临时改成
            -- 1200x450，profile-restore=copy 还原到「命中前的值」——也就是这里写入的
            -- 用户尺寸，而不是 mpv.conf 默认的视频 100%。这样第一次切集就不再出现
            -- 「还原到视频尺寸 → 0.9s 后再补回用户尺寸」的两段跳变。
            -- 只在尺寸真的变化时写，避免 osd 事件反馈循环。
            if changed then
                mp.set_property("geometry", string.format("%dx%d", saved_w, saved_h))
            end
        end
    end
    local function restore()
        settling = false
        if mp.get_property_native("fullscreen") or not saved_w or not saved_h then return end
        -- 两个音频 profile 命中期间不还原：尺寸由 profile 说了算
        -- （[no-art] 1200x450 / [cover-art] 1300x700），别被记住的用户尺寸覆盖。
        -- [cover-art] 判据同 profile-cond；[no-art] 判据 = 没有视频轨。
        if mp.get_property_native("current-tracks/video/image") == true then return end
        if not mp.get_property_native("current-tracks/video") then return end
        local d = mp.get_property_native("osd-dimensions") or {}
        if d.w and (math.abs(d.w - saved_w) > 2 or math.abs(d.h - saved_h) > 2) then
            -- geometry 只给 wh、不给 xy：本机实测窗口左上角不动，只把客户区尺寸拉回
            mp.set_property("geometry", string.format("%dx%d", saved_w, saved_h))
        end
    end
    -- 切集一开始就冻结 remember：end-file 早于 profile 命中，此时把 geometry
    -- 钉回稳定态用户尺寸，让 [no-art] profile-restore=copy 保存的「命中前值」
    -- 就是用户尺寸。否则快速连续切集时 profile 命中瞬间采样会把 1200x450 写进去。
    mp.register_event("end-file", function()
        settling = true
        if saved_w and saved_h and not mp.get_property_native("fullscreen") then
            mp.set_property("geometry", string.format("%dx%d", saved_w, saved_h))
        end
    end)
    mp.register_event("file-loaded", function()
        if not flipped then
            flipped = true
            mp.add_timeout(0.5, function()
                mp.set_property("auto-window-resize", "no")
            end)
        end
        -- audio-info.conf 的 no-art profile 在切集瞬间也会命中（current-tracks/video
        -- 短暂为 nil），把窗口拉成 1200x450 再还原；所以等它稳定后补一次精确尺寸。
        settling = true
        mp.add_timeout(0.9, restore)
    end)
    -- osd-dimensions 的 observe 在「用户手动拖窗口」时不一定触发（实测拖到 1351x900
    -- 后 geometry 仍为空），所以改用周期轮询：每 0.2s 记一次稳定态尺寸并同步 geometry。
    -- 这样切集前 geometry 已经是用户手动调过的尺寸，[no-art] profile 的
    -- profile-restore=copy 还原回来时直接就是正确尺寸，第一次切集也不再两段跳变。
    mp.add_periodic_timer(0.2, remember)
end

-- ============================================================
-- ①f 音频页窗口尺寸守护（profile 切换竞态兜底）
--   实测 [cover-art] → [no-art] 切换时，cover-art 的 profile-restore=copy 会在
--   [no-art] 命中之后把 geometry 还原掉：窗口停在 autofit-larger 的 1200x1200，
--   或残留 cover-art 的 1300x700，而不是 [no-art] 的 1200x450。
--   所以在 file-loaded 后的短窗口内主动校正，之后不再干预（用户可自由缩放）。
--   真视频不动，交给 ①d 的 keep_window_size 用户尺寸。
-- ============================================================
size_guard = function()
    if mp.get_property_native("fullscreen") then return end
    -- 「只显示封面」时窗口由 cover-art.conf 的 autofit-larger 决定，别按视频分支清 geometry。
    if o.cover_mode == "cover" and mp.get_property_native("current-tracks/video/image") == true then
        last_kind = "music"
        return
    end
    local want_w, want_h
    if art_on and art_has_cover then
        want_w, want_h = o.music_w, o.music_h
        last_kind = "music"
    elseif art_on then
        -- 无封面 + 有歌词的音乐页：1200x450 紧凑单行模式。
        -- 1300x700 时 OSC 底栏会与歌词区重叠（音量图标压住歌词），450 高才排得开。
        want_w, want_h = 1200, 450
        last_kind = "music"
    elseif not mp.get_property_native("current-tracks/video")
        and mp.get_property_native("current-tracks/video/image") ~= true then
        -- 无视频轨且无封面轨 = [no-art] 紧凑音乐页。
        -- 有封面轨（image=true）时不校正：那种情况 [cover-art] 命中，
        -- 窗口该保持 1300x700，哪怕本页因有歌词而不画音乐页。
        want_w, want_h = 1200, 450
        last_kind = "music"
    else
        -- 真视频：只有「跨界」（音乐页 / 空窗 → 视频）才复位窗口。
        --
        -- 为什么必须复位：audio-info.conf 的两个 profile 用 geometry 控窗口，
        -- profile-restore=copy 会把「命中前的 geometry」存起来。加到音频时，
        -- [no-file] 的 640x360 被 [no-art] 当成旧值保存，切到视频时再还原 ——
        -- 而还原路径上的 geometry 按 DIP 解释（本机 150%），640x360 变成 960x540 物理，
        -- 于是 mpv 的 autofit 不再介入，4K 视频被开成 960x540，远小于视频 100%。
        -- 清空后 mpv 重新走 autofit，与直接双击视频完全一致（4K / 本机 = 3733x2100）。
        -- 视频 → 视频切集不清，保持 ①d「沿用当前窗口」的用户尺寸。
        if last_kind ~= "video" then
            if keep_forget then keep_forget() end
            mp.set_property("auto-window-resize", "yes")
            mp.set_property("geometry", "")
            mp.add_timeout(0.45, function()
                -- 开窗完成后再关掉：后续 playlist-next / prev 不按新视频尺寸重置
                if o.keep_window_size and not mp.get_property_native("fullscreen") then
                    mp.set_property("auto-window-resize", "no")
                end
            end)
        end
        last_kind = "video"
        return
    end
    local d = mp.get_property_native("osd-dimensions") or {}
    if not d.w or not d.h then return end
    if math.abs(d.w - want_w) > 2 or math.abs(d.h - want_h) > 2 then
        mp.set_property("geometry", string.format("%dx%d", want_w, want_h))
    end
end

mp.register_event("file-loaded", function()
    -- 三次采样：art_decide 由 current-tracks observer + 0.15s 定时器驱动，
    -- 0.35s 时 art_on 可能还没定；profile-restore 的还原时机也不固定。
    for _, t in ipairs({ 0.35, 0.9, 1.6 }) do
        mp.add_timeout(t, size_guard)
    end
end)

-- ============================================================
-- ①c 外挂字幕改动后自动重读（2026-11-17 新增，用户要求，默认开）
--   mpv 原生只在你主动 sub-reload / 重载文件时才重读外挂字幕；
--   用字幕编辑器（如 Subtitle Edit / Aegisub）改盘上 .srt 后，播放中的
--   mpv 仍显示旧内容，必须手动切一次轨或 Ctrl+r。这里做轮询补救。
--
--   实测（本机 v0.42）：改文件后 sub-text 仍是旧值；`sub-reload <id>` 立即变新值。
--   外挂字幕轨的 track.external-filename 给出绝对路径；mp.utils.file_info()
--   返回 mtime/size，用二者做签名即可可靠判定"（内容）变了"。
--
--   设计取舍：
--     · 只管 external=true 的字幕轨——内封字幕在文件里，不存在"外部改动"；
--     · 只认 mtime+size 变化，不读文件内容（省 IO，0.75s 一次无感）；
--     · 换文件/end-file 时清空缓存，避免把上一部的签名带到下一部误判；
--     · 编辑器常见的"先清空再写入"会让 mtime 连变两次，reload 两次无害；
--     · 关闭开关时彻底 kill 定时器，不留运行开销。
-- ============================================================
local sub_signatures = {}   -- [track id] = "mtime:size"
local sub_timer = nil
local SUB_POLL = 0.75       -- 秒；0.75 是"够快又无感"的折中

local function scan_sub_reload()
    if not o.sub_autoreload then return end
    local tl = mp.get_property_native("track-list") or {}
    local live = {}
    for _, t in ipairs(tl) do
        if t.type == "sub" and t.external then
            local path = t["external-filename"]
            local id = t.id
            live[id] = true
            if path and path ~= "" then
                local info = utils.file_info(path)
                if info and info.is_file then
                    local sig = tostring(info.mtime) .. ":" .. tostring(info.size)
                    if sub_signatures[id] ~= nil and sub_signatures[id] ~= sig then
                        -- 首次记录签名不算变化；之后变化才 reload（避免刚加载就 reload 一次）
                        mp.commandv("sub-reload", tostring(id))
                    end
                    sub_signatures[id] = sig
                end
            end
        end
    end
    -- 清掉已不存在的轨（切轨/换字幕）的旧签名
    for id in pairs(sub_signatures) do
        if not live[id] then sub_signatures[id] = nil end
    end
end

local function reset_sub_reload()
    sub_signatures = {}
    if o.sub_autoreload and not sub_timer then
        sub_timer = mp.add_periodic_timer(SUB_POLL, scan_sub_reload)
    elseif not o.sub_autoreload and sub_timer then
        sub_timer:kill()
        sub_timer = nil
    end
end

-- 文件加载后稍等再启动轮询（等外挂字幕轨挂进 track-list）
mp.register_event("file-loaded", function()
    reset_sub_reload()
    mp.add_timeout(0.5, function()
        reset_sub_reload()
        scan_sub_reload()   -- 建立初始签名，这次不触发 reload
    end)
end)
mp.register_event("end-file", function()
    sub_signatures = {}
    if sub_timer then sub_timer:kill(); sub_timer = nil end
end)

-- ============================================================
-- ①d NVIDIA RTX 视频增强（2026-11-18 新增，1.0.2）
--   FrankyRenderer 1.2 的 RTX Video HDR 与 MPC Video Renderer、Chromium 走的是
--   同一个 D3D11 视频处理器扩展（VideoProcessorSetStreamExtension），不用 NVAPI。
--   mpv 0.40+ 把它包成 vf=d3d11vpp：nvidia-true-hdr 开 HDR，scaling-mode=nvidia 开 VSR。
--
--   为什么不直接写进 mpv.conf 的 vf=：
--     · VSR 有「分辨率上限」——MPCVR 只在源不超过档位时才让驱动处理，超了白烧 GPU；
--       mpv 的 d3d11vpp 没有这个开关，必须运行时按 width/height 动态挂卸。
--     · RTX HDR 只对 SDR 源有意义；HDR 片源开着会把 PQ 再转换一次，画质反而坏。
--     · d3d11vpp 要 d3d11va 零拷贝帧，auto-copy 下驱动拿不到原生纹理，挂了也不生效。
--   这里全部在 file-loaded / 属性变化时判断，不满足就 remove，零常驻开销。
--
--   ★【已知问题 · 等上游修】RTX HDR 偶发空指针崩溃（2026-11-21 定性）
--     播 SDR 片时偶发 0xC0000005（9 个 dump 中 8 个固定 mpv.exe+0x248CE63），截图时更易触发。
--     根因不是本脚本的 timer 竞态，也不是 target-colorspace-hint：是 d3d11vpp 的
--     nvidia-true-hdr 这一路动态挂载本身——只要 HDR 真挂上，D3D11 渲染线程在色彩协商 /
--     VO 重建 / 截图的敏感期挂卸滤镜就有空指针概率。hint=yes/auto/no 在 HDR 都挂上时
--     崩溃率无差别（实测 2/5、3/5、2/5），hint 只间接决定 HDR 判据（依赖
--     video-target-params/gamma==pq）是否成立——这也是"片播 2 秒后才变亮"的原因：
--     mpv 的输出色彩协商比 file-loaded 晚，判据成立才挂 HDR；MPCVR 是渲染器内建、
--     初始化一次配好，所以没有这个延迟。
--     结论：RTX HDR 必须保留，接受偶发；hint=yes 不动，auto 已实测无效。等上游修
--     （mpv issue #17800；PR #18199 只修了 HDR 源误触发，未覆盖本例）。
--     下次拉新源码时按 <构建目录>\REBUILD-GUIDE.md §3.0b 复查是否修复。
--     完整证据链：MpvSettings\mpv偶发崩溃排查_20261121.md。
--
--   阈值照抄 MPCVR 的 CD3D11VP::SetSuperRes()（长边/短边归一化，横竖屏通吃）：
--     sd 1024×576 / 720p 1280×720 / 1080p 2048×1088 / 1440p 2560×1440
-- ============================================================
local RTX_LIMITS = {
    sd    = { 1024, 576 },
    ["720p"]  = { 1280, 720 },
    ["1080p"] = { 2048, 1088 },   -- MPCVR 注释 "a little more than Full HD"
    ["1440p"] = { 2560, 1440 },
}
local RTX_LABEL = "MyMPC-rtx"
local rtx_filter = nil            -- 当前已挂的滤镜串，nil = 没挂
local rtx_luma = false            -- 是否挂了峰值标注滤镜
local rtx_applying = false
local rtx_timer = nil            -- 统一防抖 timer：所有触发源共用，后一次取消前一次

local function rtx_remove()
    -- 截图 / VO 重建期间 mpv 可能已自行清掉滤镜，再 remove 会让 Lua 抛错中断；
    -- 用 pcall 包住。C 层空指针则由统一防抖降低命中概率。
    if rtx_luma then
        pcall(mp.commandv, "vf", "remove", "@" .. RTX_LABEL .. "-luma")
        rtx_luma = false
    end
    if rtx_filter == nil then return end
    pcall(mp.commandv, "vf", "remove", "@" .. RTX_LABEL)
    rtx_filter = nil
end

-- 长边≤long、短边≤short 才启用，与 MPCVR checkDimension 完全一致
local function rtx_fit(w, h, long, short)
    if w >= h then return w <= long and h <= short end
    return h <= long and w <= short
end

local function apply_rtx()
    if rtx_applying then return end
    if not (o.rtx_vsr or o.rtx_hdr) then rtx_remove() return end
    if not mp.get_property("path") then rtx_remove() return end

    -- 关于硬件解码：实测本机 mpv 0.42 + RTX 5070，d3d11va / auto-copy / 纯软解
    -- 三种路径下 d3d11vpp 都能拿到帧并启用驱动扩展（日志 "NVIDIA RTX ... enabled"）。
    -- mpv 会自动把软件帧上传到硬件，所以这里不按 hwdec 拦截——社区 autovsr.lua
    -- 的「必须 d3d11va」是旧版/特定场景结论，照抄会误杀可用配置。

    -- 前置 ②：必须有视频轨，且属性已就绪
    local w = mp.get_property_number("width") or 0
    local h = mp.get_property_number("height") or 0
    if w < 1 or h < 1 then rtx_remove() return end

    -- 前置 ②b（2026-11-23）：纯音频封面跳过 RTX。
    -- 封面是静态图（current-tracks/video/image=true，与 cover-art.conf 同一判据），
    -- 挂 d3d11vpp 做 VSR/RTX-HDR 毫无画质收益，反而触发已知的空指针崩溃
    -- （见本章节开头 mpv#17800 / 2026-11-21 定性）。此处直接摘掉滤镜返回，
    -- 覆盖 file-loaded 与 video-params 触发链；封面退出后由后续触发正常恢复。
    local vtrack = mp.get_property_native("current-tracks/video") or {}
    if vtrack.image == true then rtx_remove() return end

    local prim  = mp.get_property("video-params/primaries") or ""
    local gamma = mp.get_property("video-params/gamma") or ""
    local pixel = mp.get_property("video-params/pixelformat") or ""
    local is_sdr = not (prim == "bt.2020" or gamma == "pq" or gamma == "hlg")

    -- VSR（MPCVR 策略）：源分辨率不超过档位上限 且 **画面实际被放大** 才挂。
    --
    -- 【2026-11-18 二次修复：scale 分子绝不能用 osd-width】
    --   用 osd 当分子会形成正反馈滚雪球：挂 d3d11vpp scale=N → filter 输出帧被撑大 N 倍
    --   → mpv 按 window-scale 重算窗口 → osd 跟着变大 → osd-width observe 再触发本函数
    --   → 算出更大的 scale → 再挂……实测按 Alt+3 后 scale 2.0→4.0→8.0→8.5、osd 320→2737，
    --   画面被连放两次（就是"放大两次"现象）。IPC 时间线见 _verify/rtx_ws_probe.py。
    --   手动探针（rtx_feedback_probe.py）证明：window-scale 是用户意图、挂滤镜后稳定不变，
    --   且 window-scale=2 + filter scale=2 时 osd 稳定 640（画面正好 2×，无二次放大）。
    --
    --   【2026-11-18 三次修复：滤镜倍率与窗口倍率解耦，消除"放大两次"】
    --   mpv 的硬机制：最终窗口 = 源 × filter scale × window-scale，两个倍率会相乘。
    --   之前 filter scale 跟着 window-scale 走（Alt+3=2 → filter=2），叠成 4×；
    --   ms 级时间线实测 osd 720→1440→2880，就是用户说的"放大两次"。
    --   正解（用户选定的方案2）：窗口放大全交给 window-scale（Alt+3 就是 2×），
    --   滤镜 scale 固定一个极小值 1.001——只为向驱动发 VSR 启用扩展，不参与画面放大。
    --   实测（min_scale_real.py，真实 DVD 片）：fs=1.001 时 osd=1440(正好2×)、out=720、VSR=ON、
    --   无 failed；1.01 起 osd 就会略超 2×。所以固定 1.001 是"触发 VSR 且零二次放大"的最优点。
    --   代价：VSR 的 AI 超分成分很小（帧几乎 1:1），主要是锐化/去噪/边缘重建；
    --   这是"不动快捷键体系"换取无二次放大的取舍。
    --
    --   zoom = 用户放大意图（只用于判断该不该挂 VSR，100% 不挂，符合 MPCVR 策略）：
    --     · 窗口模式：window-scale（Alt+2=1.0 / Alt+3=2.0 / fit90 设置的值）
    --     · 全屏模式：window-scale 不反映真实放大，用 osd/源；全屏窗口固定，无反馈风险
    local limit = RTX_LIMITS[o.rtx_vsr_limit] or RTX_LIMITS["1080p"]
    local fullscreen = mp.get_property_native("fullscreen") or false
    local zoom = 0
    if fullscreen then
        local ow = mp.get_property_number("osd-width") or 0
        local oh = mp.get_property_number("osd-height") or 0
        if ow > 0 and oh > 0 and w > 0 and h > 0 then
            zoom = math.floor(math.min(ow / w, oh / h) * 10 + 1e-9) / 10
        end
    else
        local ws = mp.get_property_number("window-scale") or 0
        if ws > 0 then
            zoom = math.floor(ws * 10 + 1e-9) / 10
        end
    end
    local VSR_FILTER_SCALE = 1.001   -- 仅触发驱动 VSR 扩展，不放大画面（见上方实测）
    local vsr = o.rtx_vsr and zoom > 1 and rtx_fit(w, h, limit[1], limit[2])

    -- HDR：只对 SDR 源生效，且必须 Windows HDR 真的开着。
    -- 判据用 mpv 协商出来的输出色彩空间：HDR 桌面下 target gamma=pq / primaries=bt.2020
    -- （实测 DISPLAY1 = RGB_FULL_G2084_NONE_P2020，10bit）；SDR 桌面是 bt.1886/bt.709。
    -- 不判这一条就是 mpv#17800 的洗白问题——驱动会把 SDR 按 PQ 输出，SDR 屏上直接过曝。
    local target_gamma = mp.get_property("video-target-params/gamma") or ""
    local target_prim  = mp.get_property("video-target-params/primaries") or ""
    local desktop_hdr  = target_gamma == "pq" or target_prim == "bt.2020"

    -- 【2026-12-13】4:2:2 / 4:4:4 回拷硬解不挂 RTX HDR。
    -- d3d11vpp 是滤镜层：nvdec-copy 的帧在系统内存（p210 等），挂上去就要每帧整帧上传进
    -- D3D11 视频处理器再交回 VO。4K 422 10bit 50fps 实测掉 15 帧/秒（解码器
    -- decoder-frame-drop-count=0，全丢在呈现端）。这类片源的提亮改由 hdr-autoswitch.lua 的
    -- 原生逆映射接管（inverse-tone-mapping=yes + tone-mapping=spline，libplacebo 着色器，
    -- 零额外拷贝，同片实测 0 丢帧）。
    -- 判据只看像素格式：p210 / p410 / p216 / p416 / yuv422p10 / yuv444p10 都是 4:2:2 / 4:4:4。
    -- 不能用 hwdec-current 的 -copy 后缀当主判据 —— 切换 hwdec 后该属性要等解码器 reinit
    -- 完成才有值，实测滤镜在 0.85s 就挂上了、那时 hwdec-current 还是空的，判据会漏。
    local hwcur = (mp.get_property("hwdec-current") or ""):lower()
    local chroma422_444 = pixel:find("422", 1, true) ~= nil or pixel:find("444", 1, true) ~= nil
        or pixel:match("^p2%d%d$") ~= nil or pixel:match("^p4%d%d$") ~= nil
    local skip_true_hdr = chroma422_444

    local hdr = o.rtx_hdr and is_sdr and desktop_hdr and not skip_true_hdr
    if skip_true_hdr and o.rtx_hdr and is_sdr then
        msg.info("[MyMPC/rtx] 4:2:2/4:4:4 片源（" .. (hwcur ~= "" and hwcur or "?") ..
            " / " .. (pixel ~= "" and pixel or "?") .. "）→ 跳过 d3d11vpp RTX HDR，改走原生逆映射")
    end
    -- 10bit 判定补上回拷后的格式名：p210 / p410 / p216 / p416 都是 10bit 容器。
    -- 原来只认 10le 结尾和 p010，10bit 4:2:2 / 4:4:4 片源因此漏掉 format=x2bgr10，
    -- d3d11vpp 只能自己做 422→RGB 转换。
    local is_10bit = pixel:match("10le$") ~= nil or pixel:match("^p%d%d%d$") ~= nil

    if not vsr and not hdr then rtx_remove() return end

    local parts = { "@" .. RTX_LABEL .. ":d3d11vpp" }
    local function add(s) parts[#parts + 1] = s end
    if vsr then
        add("scaling-mode=nvidia")
        add("scale=" .. string.format("%.3f", VSR_FILTER_SCALE))
        if is_10bit and not hdr then add("format=nv12") end
    end
    if hdr then
        if is_10bit then add("format=x2bgr10") end
        add("nvidia-true-hdr")
    end

    local wanted = table.concat(parts, ":")
    if wanted == rtx_filter then return end

    rtx_applying = true
    rtx_remove()
    local ok, err = pcall(mp.commandv, "vf", "add", wanted)
    if ok then
        rtx_filter = wanted
        -- HDR 峰值标注：mpv 默认猜 1000 nit，和 NVIDIA App 里设的不一致时高光会偏暗/偏亮
        if hdr then
            pcall(mp.commandv, "vf", "add", "@" .. RTX_LABEL .. "-luma:format=max-luma="
                .. tostring(o.rtx_hdr_peak))
            rtx_luma = true
        end
        msg.info("[MyMPC/rtx] " .. (vsr and "VSR " or "") .. (hdr and "RTX-HDR" or "")
            .. " (" .. tostring(w) .. "x" .. tostring(h) .. ")")
    else
        msg.warn("[MyMPC/rtx] vf add failed: " .. tostring(err))
    end
    rtx_applying = false
end

-- 统一的防抖调度（2026-11-21 偶发崩溃修复）：
-- 原来 6 个 observe_property + file-loaded 各自 add_timeout 排队，一次播放能排 8 个
-- 独立 timer，彼此无互斥，在 VO 重建敏感期反复 remove/add d3d11vpp，偶发触发
-- mpv d3d11vpp 空指针（0xC0000005 @ mpv.exe+0x248CE63，9 个 dump 中 8 个命中）。
-- 现在所有触发源共用单个 timer：后一次触发 kill 前一次 pending，只保留最后一次意图。
--
-- 【2026-11-21 14:4x 回归修复】单一 timer 会被「流式属性」饿死：
--   mpv.conf 里 hdr-compute-peak=yes，video-target-params 的 max-luma 每帧都在变，
--   实测 6 s 内 180 次通知（≈30 Hz）。每次通知都 kill 掉重排 0.15 s → 永远走不到，
--   apply_rtx 只在开场跑过一两次，之后按 Alt+4 / Alt+3 放大窗口完全没反应（VSR 挂不上）。
--   两手一起改：① 触发源侧只认 gamma / primaries 变化（见下方 observe）；
--                ② 这里加最大等待，任何来源连续刷屏时满 0.6 s 不再重置，让已排的照常触发。
local RTX_DEBOUNCE_MAX = 0.6
local rtx_wait_from = nil        -- 本次防抖窗口第一次触发的时间

local function schedule_apply_rtx(delay)
    local now = mp.get_time()
    if rtx_timer then
        if rtx_wait_from and now - rtx_wait_from >= RTX_DEBOUNCE_MAX then
            return   -- 已等到上限：别再往后推，让已排的 timer 自己触发
        end
        rtx_timer:kill()
        rtx_timer = nil
    else
        rtx_wait_from = now
    end
    rtx_timer = mp.add_timeout(delay or 0.15, function()
        rtx_timer = nil
        rtx_wait_from = nil
        apply_rtx()
    end)
end

mp.register_event("file-loaded", function()
    rtx_remove()   -- 换文件先摘掉上一部的滤镜，再按新片源判定
    -- VO 色彩协商比 file-loaded 晚；0.25s 判一次
    schedule_apply_rtx(0.25)
    -- 1s 兜底：HDR 判据靠 video-target-params，协商可能更晚；只在还没挂上时补判，
    -- 挂对了直接跳过（幂等），不额外制造 vf 挂卸。
    mp.add_timeout(1.0, function()
        if rtx_filter == nil then apply_rtx() end
    end)
end)
mp.register_event("end-file", function()
    if rtx_timer then rtx_timer:kill(); rtx_timer = nil end
    rtx_wait_from = nil
    rtx_remove()
end)
mp.observe_property("video-params", "native", function() schedule_apply_rtx(0.15) end)
mp.observe_property("hwdec-current", "native", function() schedule_apply_rtx(0.15) end)
-- 封面轨识别（2026-11-23）：封面 image 标志可能比 file-loaded 晚到，
-- current-tracks 一变就重判，确保封面确认后立刻摘掉误挂的 RTX 滤镜。
mp.observe_property("current-tracks", "native", function() schedule_apply_rtx(0.15) end)
-- MPCVR 策略：窗口倍率变化（Alt+2/3 / fit90 Alt+4 / 拖拽窗口）要实时重算 VSR。
-- 【关键】observe window-scale 而不是 osd-width——osd 会被滤镜自己的输出撑大，
-- 拿它当触发源会和 scale 计算形成正反馈（实测滚到 scale=8.5 / osd=2737）。
-- window-scale 是用户意图且挂滤镜后稳定，不参与反馈。
mp.observe_property("window-scale", "native", function() schedule_apply_rtx(0.2) end)
mp.observe_property("fullscreen", "native", function() schedule_apply_rtx(0.2) end)
-- video-target-params 在 hdr-compute-peak=yes 下每帧都变（max-luma 在刷），原样转发会把
-- 统一防抖 timer 无限重置（实测 30 Hz → apply_rtx 0 次）。HDR 判据只用到 gamma / primaries，
-- 这两个不变就丢弃通知；首次 nil 通知照常排程，用来拿初始判据。
local rtx_target_key = nil
mp.observe_property("video-target-params", "native", function(_, v)
    local key = v and (tostring(v.gamma) .. "|" .. tostring(v.primaries)) or ""
    if key == rtx_target_key then return end
    rtx_target_key = key
    schedule_apply_rtx(0.15)
end)

-- ============================================================
-- ② 单实例转发
--   语义：启动时带文件参数（双击媒体文件）→ 若已有别的实例，转发 loadfile 并自退
--         不带文件参数（直接运行 mplayerl.exe）或只有自己 → 正常开新窗口
-- ============================================================
local forwarded_done = false
local pending_focus = false   -- 本次 file-loaded 来自别的实例转发，需要把窗口抢回前台

local function log(s) msg.info("[MyMPC/single] " .. s) end

local function esc_json(s)
    return (s:gsub('[\\"]', { ["\\"] = "\\\\", ['"'] = '\\"' }))
end

-- ------------------------------------------------------------
-- Win32 绑定（LuaJIT ffi）。绑定失败时单实例与提窗口一起跳过，
-- 绝不因为 cdef 出问题而打断播放。
-- ------------------------------------------------------------
local ffi
if jit ~= nil and jit.os == "Windows" then
    local ok_ffi, m = pcall(require, "ffi")
    if ok_ffi then
        ffi = m
        pcall(ffi.cdef, [[
        typedef void* HANDLE; typedef void* HWND; typedef unsigned long DWORD;
        typedef int BOOL; typedef unsigned int UINT;
        HANDLE CreateFileA(const char*, DWORD, DWORD, void*, DWORD, DWORD, HANDLE);
        int GetNamedPipeServerProcessId(HANDLE, DWORD*);
        int WriteFile(HANDLE, const void*, DWORD, DWORD*, void*);
        int CloseHandle(HANDLE);
        BOOL AllowSetForegroundWindow(DWORD);
        HWND GetForegroundWindow(void);
        BOOL SetForegroundWindow(HWND);
        BOOL ShowWindow(HWND, int);
        BOOL IsIconic(HWND);
        BOOL BringWindowToTop(HWND);
        BOOL SetWindowPos(HWND, HWND, int, int, int, int, UINT);
        DWORD GetWindowThreadProcessId(HWND, DWORD*);
        DWORD GetCurrentThreadId(void);
        BOOL AttachThreadInput(DWORD, DWORD, BOOL);
        void keybd_event(unsigned char, unsigned char, DWORD, void*);
        ]])
    end
end

-- 把播放窗口提到前台并拿焦点。三级降级，每级都是为了绕开
-- 「非前台进程不许抢焦点」这条 Windows 规则：
--   ① SetForegroundWindow   —— 第二实例已把权限转交过来，正常情况这一下就成
--   ② AttachThreadInput     —— 借当前前台窗口的输入队列，跳过检查
--   ③ 模拟一次 Alt 键       —— 让系统认为有用户输入，解除前台锁定（最后手段）
local function focus_window()
    if not ffi then return false end
    local id = mp.get_property_native("window-id")
    if type(id) ~= "number" or id <= 0 then return false end
    local h = ffi.cast("HWND", id)
    if h == nil then return false end

    if ffi.C.IsIconic(h) ~= 0 then ffi.C.ShowWindow(h, 9) end   -- SW_RESTORE

    local SWP = 0x0003                                          -- SWP_NOSIZE | SWP_NOMOVE
    ffi.C.SetWindowPos(h, ffi.cast("HWND", -1), 0, 0, 0, 0, SWP) -- HWND_TOPMOST
    ffi.C.SetWindowPos(h, ffi.cast("HWND", -2), 0, 0, 0, 0, SWP) -- HWND_NOTOPMOST
    ffi.C.BringWindowToTop(h)

    if ffi.C.SetForegroundWindow(h) ~= 0 then return "direct" end

    local fg = ffi.C.GetForegroundWindow()
    local pidbuf = ffi.new("DWORD[1]")
    local fgt = ffi.C.GetWindowThreadProcessId(fg, pidbuf)
    local myt = ffi.C.GetCurrentThreadId()
    if fgt ~= 0 and fgt ~= myt then
        ffi.C.AttachThreadInput(myt, fgt, 1)
        local ok2 = ffi.C.SetForegroundWindow(h) ~= 0
        ffi.C.AttachThreadInput(myt, fgt, 0)
        if ok2 then return "attach" end
    end

    ffi.C.keybd_event(0x12, 0, 0, nil)   -- Alt down
    ffi.C.keybd_event(0x12, 0, 2, nil)   -- Alt up
    if ffi.C.SetForegroundWindow(h) ~= 0 then return "alt" end
    return false
end

local function try_focus(why)
    if not pending_focus then return end
    local noerr, ok = pcall(focus_window)   -- ffi 调用出错也不能让脚本挂掉
    if not noerr then
        log("focus(" .. why .. ") ERROR: " .. tostring(ok))
        pending_focus = false
        return
    end
    log(string.format("focus(%s) -> %s", why, tostring(ok)))
    if ok then pending_focus = false end
end

local function try_forward()
    if forwarded_done or not o.single_instance then return end
    local n = mp.get_property_number("playlist-count") or 0
    local path = (n > 0) and mp.get_property("playlist/0/filename") or nil
    if not path or path == "" then
        log("no file on command line -> keep this window")
        return
    end
    forwarded_done = true

    if not ffi then
        log("ffi unavailable -> single-instance skipped (keep this window)")
        return
    end

    local my_pid = mp.get_property_number("pid") or -1
    local ok, result, server_pid = pcall(function()
        local h = ffi.C.CreateFileA([[\\.\pipe\]] .. o.pipe_name, 0x40000000, 0, nil, 3, 0, nil)
        local INVALID = ffi.cast("HANDLE", -1)
        if h == nil or h == INVALID then return "no-pipe", 0 end

        local pidbuf = ffi.new("DWORD[1]")
        if ffi.C.GetNamedPipeServerProcessId(h, pidbuf) == 0 or pidbuf[0] == my_pid then
            ffi.C.CloseHandle(h)
            return "self", pidbuf[0]
        end

        -- 关键一步：把「可以设置前台窗口」这一权限转交给已在运行的那一实例。
        -- 本进程是用户双击文件时由 explorer 拉起来的，带着前台权限；
        -- 不转交的话，对方的 SetForegroundWindow 会被系统前台锁定挡掉
        -- —— 表现就是「窗口尺寸对，但焦点留在后台」。
        ffi.C.AllowSetForegroundWindow(pidbuf[0])

        -- 用 script-message 而不是直接 loadfile：让对方知道这次是「被转发」，
        -- 换完文件顺手把窗口抢到前台（直接发 loadfile 时对方无从判断要不要抢）
        local data = '{"command":["script-message","MyMPC-ui-forward","' .. esc_json(path) .. '"]}\n'
        local written = ffi.new("DWORD[1]")
        local okw = ffi.C.WriteFile(h, data, #data, written, nil)
        ffi.C.CloseHandle(h)
        if okw == 0 or written[0] < #data then return "write-failed", pidbuf[0] end
        return "forwarded", pidbuf[0]
    end)

    if not ok then
        log("ffi ERROR: " .. tostring(result) .. " -> keep this window")
        return
    end

    if result == "forwarded" then
        log(string.format("FORWARDED to pid=%s -> %s", tostring(server_pid), path))
        -- 留一点时间让服务端读走管道缓冲区，再退出自己（约 0.15s 闪窗）
        mp.add_timeout(0.15, function() mp.commandv("quit") end)
    else
        log(string.format("no other instance (%s) -> keep this window", tostring(result)))
    end
end

try_forward()

-- 已在运行的那一实例收到转发：换文件 + 把窗口抢回前台
mp.register_script_message("MyMPC-ui-forward", function(path)
    if not path or path == "" then
        log("MyMPC-ui-forward: empty path (ignored)")
        return
    end
    log("received forward -> " .. path)
    pending_focus = true
    mp.set_property_native("window-minimized", false)
    mp.commandv("loadfile", path, "replace")
    -- 立即试一次；若换文件途中窗口被重建，file-loaded 里会用新句柄再试一次
    mp.add_timeout(0.10, function() try_focus("after-loadfile") end)
    mp.add_timeout(0.60, function() try_focus("late") end)
end)

mp.register_event("file-loaded", function()
    if not forwarded_done then
        try_forward()
    elseif pending_focus then
        mp.add_timeout(0.15, function() try_focus("file-loaded") end)
    end
end)
