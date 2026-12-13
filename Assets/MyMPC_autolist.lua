-- MyMPC_autolist.lua
-- 双击单个媒体文件时，把同目录里「名字属于同一作品」的文件建成播放列表。
-- 与 mpv 原生 autocreate-playlist=same 的区别：原生只按扩展名分组，会把整个目录的
-- 无关视频全收进来；这里按文件名判相关性（标题核心相同 + 尾部版本微差），接近 PotPlayer。
--
-- 生效条件：
--   * mpv.conf 必须 autocreate-playlist=no（否则 mpv 先建好整目录列表，本脚本看到
--     playlist-count > 1 直接不介入）
--   * 只在 playlist-count == 1 时动作：拖入多个文件、拖入目录、命令行传多文件都不碰
--   * 建表后当前项停在它在自然序里的真实位置（不是被顶到第 1 项），所以「下一集」
--     就是文件名里的下一集；`playlist-pos` 跟着移动，不会重载、不丢播放进度
--   * 可关：script-opts/MyMPC_autolist.conf 写 enabled=no
--
-- 判据（v4，见 MpvSettings_1.1.4_改动记录.md 第十一节）：
--   1. 抽「标题核心」：剥扩展名 → 剥 () [] {} → 从 S01E02 / S01 / EP01 / 第3集 处切断
--      → 去掉分辨率 / 编码 / 来源 / 音频 / HDR / 语言 / REPACK / 年份 / 尾部 _slp 之类
--      → 分隔符统一成空格，小写。
--   2. 核心完全相同 → 收（同剧任意集、任意发布组都落到同一个核心）。
--   3. 核心 token 数相同且只有一个 token 不同时，仅容忍：
--      · 两个 token 都是单字符（HDR10.A / .B 这类版本号）
--      · 长度都 ≥ 4 且只差一个字符（tearin / tearing 这类拼写差）
--      其它差异一律不收，避免 Planet Earth II / III、The Sandman / The Boys 互撞。
--
-- 旧判据（首 token 相同 + 归一化名 LCS ≥ 0.72）在 266 条真实剧集名上同剧召回只有
-- 62.4%、还有 21 对跨剧误收：`norm()` 一旦「删第一个点之后」，点分命名的 release
-- 名会退化成一个词；同时尾部一堆 DDP5.1/HDR/H.265 把相似度稀释到 0.7 以下。

local mp = require 'mp'
local utils = require 'mp.utils'
local msg = require 'mp.msg'
local opts = require 'mp.options'

local o = {
    enabled = true,
    min_len = 3,        -- 核心太短（如 "1"、"a"）不参与，避免误合并
}
opts.read_options(o, 'MyMPC_autolist')

-- 与 mpv 的 video_exts / audio_exts 默认表对齐，另补 vob / mts
local VIDEO = {}
for _, e in ipairs({ '3g2', '3gp', 'avi', 'flv', 'ivf', 'm2ts', 'm4v', 'mj2', 'mkv',
                     'mov', 'mp4', 'mpeg', 'mpg', 'mxf', 'ogv', 'rmvb', 'ts', 'webm',
                     'wmv', 'y4m', 'vob', 'mts' }) do VIDEO[e] = true end

local AUDIO = {}
for _, e in ipairs({ 'aac', 'ac3', 'aiff', 'ape', 'au', 'dff', 'dsf', 'dts', 'eac3',
                     'flac', 'm4a', 'mka', 'mp1', 'mp2', 'mp3', 'mpc', 'oga', 'ogg',
                     'ogm', 'opus', 'tak', 'thd', 'tta', 'wav', 'wma', 'wv' }) do
    AUDIO[e] = true
end

local IMAGE = {}
for _, e in ipairs({ 'avif', 'bmp', 'gif', 'heic', 'heif', 'j2k', 'jp2', 'jpeg', 'jpg',
                     'jxl', 'png', 'qoi', 'svg', 'tga', 'tif', 'tiff', 'webp' }) do
    IMAGE[e] = true
end

-- 单词级发布标签：这些 token 出现即丢
local TAG_WORD = {}
for _, w in ipairs({
    -- 分辨率
    '2160p', '1080p', '1080i', '720p', '576p', '480p', '4320p', '4k', '8k', 'uhd',
    -- 编码
    'h265', 'h264', 'hevc', 'x265', 'x264', 'avc', 'av1', 'mpeg2', 'mpeg4',
    -- 来源
    'webdl', 'webrip', 'bluray', 'bdremux', 'remux', 'bdrip', 'hdtv', 'dvdrip', 'dvd',
    -- 音频
    'truehd', 'atmos', 'aac', 'eac3', 'ac3', 'dts', 'flac', 'opus', 'ddp', 'dd',
    -- 画面
    'dv', 'dovi', 'hdr', 'hdr10', 'hdr10+', 'hdr10plus', 'sdr', '10bit', '8bit',
    -- 其它
    'repack', 'proper', 'complete', 'multi', 'ita', 'eng', 'latino', 'esp', 'fre',
    'ger', 'jpn', 'kor', 'chi', 'dual', 'veryslow', 'iqiyi',
    -- 平台
    'nf', 'amzn', 'dsnp', 'hmax', 'atvp', 'atv', 'pmtp', 'crav', 'max',
}) do TAG_WORD[w] = true end

-- 尾部版本标记
local TAIL_WORD = {}
for _, w in ipairs({ 'slp', 'new', 'fix', 'final', 'copy', 'bak',
                     'v2', 'v3', 'v4', 'v5', 'v6' }) do TAIL_WORD[w] = true end

-- 方括号内容里出现这些词就当标签整段丢掉（动漫 release 的 [BDRIP][1440x1080][H264_FLAC]）
local BRACKET_TAG = {
    'bdbrip', 'bdbox', 'bd box', 'bdrip', 'dvdrip', 'dvd', 'web', 'bluray',
    'blu ray', 'hevc', 'h264', 'h265', 'x264', 'x265', 'avc', 'flac', 'aac',
    'ac3', 'eac3', 'dts', 'truehd', 'atmos', '10bit', 'hi10p', 'wmv',
    'chs', 'cht', 'jpn', 'eng', 'chn', 'big5', 'scan', 'menu', 'png', 'jpg',
    'jpeg', 'rar', 'zip', 'sub', '字幕', '压制', '特典', '预告', '全集',
    '双语', '国粤', '中字', '内嵌', '外挂',
}

local function ext_of(name)
    local e = name:match('%.([%w]+)$')
    return e and e:lower() or ''
end

local function kind_of(name)
    local e = ext_of(name)
    if VIDEO[e] then return 'video' end
    if AUDIO[e] then return 'audio' end
    if IMAGE[e] then return 'image' end
end

local function split_words(s)
    local t = {}
    for w in s:gmatch('[^ ]+') do t[#t + 1] = w end
    return t
end

-- 找集号/季号的起点：S01E02、S01、EP02、第3集。返回字节下标（切在它前面）。
local function find_marker(s)
    local best
    local lower = s:lower()

    local i = 1
    while true do
        local p = lower:find('s%d', i)
        if not p then break end
        local prev = p > 1 and lower:sub(p - 1, p - 1) or ''
        if prev == '' or not prev:match('[%w]') then
            best = best and math.min(best, p) or p
            break
        end
        i = p + 2
    end

    local p = lower:find('ep%d')
    while p do
        local prev = p > 1 and lower:sub(p - 1, p - 1) or ''
        if prev == '' or not prev:match('[%w]') then
            best = best and math.min(best, p) or p
            break
        end
        p = lower:find('ep%d', p + 3)
    end

    local p2 = lower:find('第%d')
    while p2 do
        local tail = lower:sub(p2, p2 + 12)
        if tail:find('集') or tail:find('话') or tail:find('話') then
            best = best and math.min(best, p2) or p2
            break
        end
        p2 = lower:find('第%d', p2 + 4)
    end

    return best
end

-- 去掉标签 token；多词标签在这里吃掉后续 token（WEB-DL / H 265 / DDP5 1 / DTS-HD MA）
local function scrub(toks)
    local out = {}
    local i = 1
    while i <= #toks do
        local t = toks[i]
        local n1 = toks[i + 1]
        local n2 = toks[i + 2]
        local skip = 0

        if t == 'web' or t == 'webdl' or t == 'webrip' then
            skip = 1
            if n1 == 'dl' or n1 == 'rip' then skip = 2 end
        elseif (t == 'h' or t == 'x') and n1 and n1:match('^%d%d%d?$') then
            skip = 2                                     -- H 265 / x 264
        elseif t == 'blu' and n1 == 'ray' then
            skip = 2
        elseif t == 'bd' and n1 == 'remux' then
            skip = 2
        elseif t == 'dts' and n1 == 'hd' then
            skip = (n2 == 'ma') and 3 or 2
        elseif t == 'ddp5' or t == 'ddp' or t == 'dd' or t == 'dd+' then
            skip = 1
            if n1 == '5' and n2 == '1' then
                skip = 3                                 -- DDP5 1 / DD 5 1
            elseif n1 and n1:match('^%d$') then
                skip = 2
            end
        elseif t == 'hdr' and n1 == '10' then
            skip = n2 == 'plus' and 3 or 2               -- HDR 10 Plus
        elseif TAG_WORD[t] then
            skip = 1
        end

        if skip == 0 then
            out[#out + 1] = t
            i = i + 1
        else
            i = i + skip
        end
    end
    return out
end

-- 标题核心
local function bracket_text(c)
    return (c:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function bracket_is_tag(c)
    local l = c:lower()
    for _, k in ipairs(BRACKET_TAG) do
        if l:find(k, 1, true) then return true end
    end
    return l:find('%d+x%d+') ~= nil
        or l:find('共%d+集') ~= nil
        or l:find('%d+p$') ~= nil
        or l:match('^%x%x%x%x%x%x+$') ~= nil
end

local function core_of(name)
    local s = name:gsub('%.[%w]+$', '')                  -- 容器扩展名
    s = s:gsub('%b()', ''):gsub('%b{}', '')              -- (Promo)/(PAL)/{…} 整段丢

    -- 方括号分两种命名：
    --   [组名][片名][01][BDRIP][1440x1080][H264_FLAC] —— 动漫，片名在括号里，必须留
    --   Song [Official Video]                       —— MV，括号只是版本标记，整段丢
    -- 以「括号组 ≥ 3」区分：动漫 release 至少 3 组，MV 通常只有 1 组。
    local _, groups = s:gsub('%[[^%[%]]*%]', '')
    if groups >= 3 then
        s = s:gsub('%[([^%[%]]*)%]', function(c)
            local t = bracket_text(c)
            if t == '' then return ' ' end
            if t:match('^%d%d?%d?$') then return ' EP' .. t .. ' ' end
            if bracket_is_tag(t) then return ' ' end
            return ' ' .. t .. ' '
        end)
    else
        s = s:gsub('%[([^%[%]]*)%]', function(c)
            local t = bracket_text(c)
            if t:match('^%d%d?%d?$') then return ' EP' .. t .. ' ' end
            return ' '
        end)
    end

    s = s:lower()

    local cut = find_marker(s)
    if cut then s = s:sub(1, cut - 1) end

    s = s:gsub('[._%-]+', ' '):gsub('%s+', ' ')
    s = s:gsub('^%s+', ''):gsub('%s+$', '')

    -- 紧贴集号：huangjinhun01 / 郑板桥01 / 追魂交易01
    local toks = {}
    for w in s:gmatch('[^ ]+') do
        local pre, num = w:match('^(.+)(%d%d)$')
        if pre and #pre >= 3 and (pre:find('[A-Za-z]') or pre:find('[\228-\233]')) then
            toks[#toks + 1] = pre
        else
            toks[#toks + 1] = w
        end
    end

    toks = scrub(toks)

    while #toks > 1 do
        local t = toks[#toks]
        if TAIL_WORD[t] then
            toks[#toks] = nil
        elseif t:match('^[12]%d%d%d$') then
            toks[#toks] = nil
        else
            break
        end
    end

    -- 尾部集号：中文片名后面跟的 1~3 位数字（"寻秦记 01"），或带前导零的数字
    while #toks > 1 and toks[#toks]:match('^%d%d?%d?$') do
        local last = toks[#toks]
        local prev = toks[#toks - 1]
        local cjk = prev:find('[\228-\233]') ~= nil       -- UTF-8 中文首字节
        if last:match('^0') or cjk then
            toks[#toks] = nil
        else
            break
        end
    end

    return table.concat(toks, ' ')
end

-- 编辑距离 ≤ 1（按字符算：一个中文字在 UTF-8 里占 3 字节，不能按字节比）
-- 差异区段从「第一个不同字节」到「最后一个不同字节」，可能落在多字节字符中间，
-- 所以判据是：单字节 ASCII（改一个字母）或 2~4 个非 ASCII 字节（改一个汉字）。
local function one_char(seg)
    for k = 1, #seg do
        if seg:byte(k) < 0x80 then return #seg == 1 end
    end
    return #seg >= 2 and #seg <= 4
end

local function near(a, b)
    local la, lb = #a, #b
    if math.abs(la - lb) > 1 then return false end
    if la == lb then
        local i = 1
        while i <= la and a:sub(i, i) == b:sub(i, i) do i = i + 1 end
        if i > la then return false end
        local j = la
        while j >= i and a:sub(j, j) == b:sub(j, j) do j = j - 1 end
        return one_char(a:sub(i, j))
    end
    if la < lb then a, b, la, lb = b, a, lb, la end
    local i = 1
    while i <= lb and a:sub(i, i) == b:sub(i, i) do i = i + 1 end
    return a:sub(i + 1) == b:sub(i)
end

-- 两个标题核心是否同一作品
local function pure_num(s)
    return s:match('^%d%d?%d?$') ~= nil
end

local function same_show(ca, cb)
    -- 纯数字命名的目录（天龙八部 01.m2ts / 02.m2ts）：整目录同属一部作品
    if ca == cb then return #ca >= 3 or pure_num(ca) end
    if pure_num(ca) and pure_num(cb) then return true end
    if #ca < 3 or #cb < 3 then return false end

    local ta, tb = split_words(ca), split_words(cb)
    if #ta ~= #tb then return false end

    local x, y, diff = nil, nil, 0
    for i = 1, #ta do
        if ta[i] ~= tb[i] then
            diff = diff + 1
            if diff > 1 then return false end
            x, y = ta[i], tb[i]
        end
    end
    if diff ~= 1 then return false end

    if #x == 1 and #y == 1 and x:match('^%w$') and y:match('^%w$') then return true end
    return #x >= 4 and #y >= 4 and near(x, y)
end

-- 自然序：数字段补零后按字符串比较，E1 < E2 < E10
local function natkey(s)
    s = s:lower()
    return (s:gsub('%d+', function(d)
        if #d > 9 then return d end
        return string.rep('0', 9 - #d) .. d
    end))
end

local function build(dir, cur_name)
    local entries = utils.readdir(dir, 'files')
    if not entries then return nil end

    local kind = kind_of(cur_name)

    -- 纯音频（音乐）：mpv 原生 autocreate-playlist=same 会把同目录所有子文件夹都塞进列表。
    -- 音乐走独立判据：只收同目录、受支持的音频文件，按自然序全部入列。
    -- 封面图 / LRC / SRT / ASS / 视频 / 子目录一律不收；当前项停在自然序里的真实位置。
    if kind == 'audio' then
        local audio = {}
        for _, name in ipairs(entries) do
            if kind_of(name) == 'audio' then audio[#audio + 1] = name end
        end
        table.sort(audio, function(a, b) return natkey(a) < natkey(b) end)
        return #audio > 0 and audio or nil
    end

    local cur_core = core_of(cur_name)
    if #cur_core < o.min_len and not pure_num(cur_core) then return nil end

    local picked = { cur_name }
    for _, name in ipairs(entries) do
        if name ~= cur_name then
            if kind == nil or kind_of(name) == kind then
                if same_show(cur_core, core_of(name)) then
                    picked[#picked + 1] = name
                end
            end
        end
    end

    if #picked < 2 then return nil end
    table.sort(picked, function(a, b) return natkey(a) < natkey(b) end)
    return picked
end

local function apply()
    if not o.enabled then return end
    if mp.get_property_number('playlist-count', 0) ~= 1 then return end

    local path = mp.get_property('path')
    if not path or path:find('://') then return end

    local dir, cur_name = utils.split_path(path)
    if not dir or not cur_name then return end
    if path:sub(-1) == '/' or path:sub(-1) == '\\' then return end

    local picked = build(dir, cur_name)
    if not picked then
        msg.verbose('autolist: 无相关文件，保持单项')
        return
    end

    local target = nil
    for i, name in ipairs(picked) do
        if name == cur_name then target = i - 1 end
    end
    if not target then return end

    for _, name in ipairs(picked) do
        if name ~= cur_name then
            -- 注意：不能用 loadlist，那条命令把参数当播放列表文件解析，普通 mp4 会被
            -- 「Unable to load playlist」丢掉；loadfile ... append 才是追加单文件。
            mp.commandv('loadfile', utils.join_path(dir, name), 'append')
        end
    end

    -- playlist-move 的语义是「把 index1 放到 index2 那一项原本所在的位置」，
    -- 不是「把 index1 放到绝对下标 index2」。实现里先把 index1 插到 index2 处，
    -- 再删掉原来的 index1，所以向前挪一格时两步正好抵消 —— playlist-move 0 1
    -- 看起来「成功返回 true」却一行不动。要让当前项落到绝对下标 target，必须传
    -- target+1；target+1 越界时会自动移到末尾，正好覆盖最后一集的场景。
    if target > 0 then
        mp.commandv('playlist-move', '0', tostring(target + 1))
    end

    msg.info(('autolist: %d 项，当前第 %d 项：%s'):format(#picked, target + 1, cur_name))
end

mp.register_event('file-loaded', apply)

-- 供离线校验脚本 dofile 后比对判据，不影响正常播放
return { core_of = core_of, same_show = same_show, find_marker = find_marker }
