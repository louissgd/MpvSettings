# MpvSettings 1.1.1 改动记录

> 1.1.1 只改了改版 OSC 的脚本（osc.lua）与版本号；不重编安装包，不同步仓库与 Release。

## 语言代码翻译（轨道列表）

**现象**：轨道面板行、AUD/SUB 悬浮提示里，方括号直接显示文件里的 ISO 标签——`[en-US]`、`[zh-Hans-CN]`、`[da]`。

**做法**（`Assets/osc.lua`）：三张表 + `lang_name(code)`。

| 表 | 作用 |
|---|---|
| `lang_full` | 整串精确匹配，如 `zh-hans-cn` → 简体中文(中国)、`es-419` → 西班牙语(拉丁美洲) |
| `lang_base` | 主语言：ISO 639-1 全集 184 条，附 mkv 常见 639-2 三字母码与 4 个废弃旧码 |
| `lang_sub` | 子标签：书写系统（`hans`/`hant`/`latn`）与地区（`us`/`tw`/`419`）共用 |

解析顺序：

1. 小写化、`_` 换成 `-`（兼容 `en_US` 写法），整串查 `lang_full`
2. 查不到就按 `-` 拆段：首段查 `lang_base`，其余段查 `lang_sub`（回退 `lang_full`），拼成 `语言(地区)`
3. `zh-Hans` / `zh-Hant` 特判成「简体中文 / 繁体中文」，有多余地区再挂括号：`zh-hant-tw` → 繁体中文(台湾)
4. 任何一段认不出来就原样返回代码（`xx-YY` → `xx-YY`），不猜
5. `null` → 空字符串（面板不显示方括号）、`und` → 未标注、`mis` → 未分类语言、`mul` → 多国语言、`zxx` → 无语言内容

**适用位置**：轨道面板行（`picker_track_name`）、AUD/SUB 悬浮提示（`current-tracks/*/lang`）、Shift+左键的轨道列表（`get_tracklist`）。

### 语言名以 MediaInfo 的 `Language_*` 为准

初版是照着「常用语言」临时写的，与 MediaInfo 的定义逐条比对后有 6 处实质性错误，已按 MediaInfo 表重建：

| 代码 | 初版（错） | 现在 | 依据 |
|---|---|---|---|
| `tl` / `tgl` / `tl-PH` | 菲律宾语 | **塔加洛语**（Tagalog） | `tl` 是仍有效的 Tagalog 码；MediaInfo `Language_tl;塔加洛语 (Tagalog)` |
| `fil` / `fil-PH` | 菲律宾语 | 菲律宾语（Filipino） | 保持正确；BCP 47 推荐 `fil-PH`，与 `tl` 是不同代码 |
| `in` | 子表当「印度」 | 主表 **印尼语**（Indonesian 旧码） | `in`→`id` 是 1989 年废弃的印尼语码；印度只在 `en-IN` 这类地区段成立，子表仍留 `['in'] = '印度'` |
| `cmn` / `zh-cmn` | 普通话 | **中文普通话** | `Language_cmn;中文普通话 (Mandarin Chinese)` |
| `nb` / `nb-NO` | 挪威语 | **书面挪威语** | `Language_nb;书面挪威语 (Norwegian Bokmal)` |
| `mul` | 多语言 | **多国语言** | `Language_mul;多国语言` |

补齐的项：ISO 639-1 其余 120 余条语言（`aa`~`zu`）、`mis` 未分类语言、`smi` 萨米语、废弃码 `iw`→希伯来语 / `ji`→意第绪语 / `jw`→爪哇语 / `mo` 摩尔多瓦语；`lang_sub` 扩充到 70 余个地区，含 `bn` 文莱、`az` 阿塞拜疆、`kp` 朝鲜等。

新增整串命中：`zh-yue`、`zh-cmn`、`mn-CN`、`ms-BN`、`hy-AZ`、`nl-BE`、`fil-PH`、`tl-PH`、`nb-NO`、`es-CL`、`es-CO`、`es-PE`。

**Lua 注意**：`in` 与 `or`（奥里雅语）是保留字，两张表里都必须写成 `['in']`、`['or']`，否则直接语法报错。

**验证**

1. MediaInfo 表 184 个键 + 30 个组合串逐条打印，全部符合预期。
2. 三段式：`zh-Hans-CN → 简体中文(中国)`、`zh-Hant-MO → 繁体中文(澳门)`、`yue-Hant-HK → 粤语(繁体·香港)`、`zh-CN-x → zh-CN-x`（认不出原样返回）。
3. 假轨道表渲染真实面板：音频 `[英语(美国)]` `[菲律宾语(菲律宾)]` `[塔加洛语(菲律宾)]`；字幕 `[简体中文(中国)]` `[繁体中文(台湾)]` `[西班牙语(拉丁美洲)]` `[书面挪威语(挪威)]` `[粤语(繁体中文)]` `[xx-YY]`，未出现方括号套方括号。

**产物**：`MpvSettings.exe` 647,894 B（FileVersion 1.1.1.0），已覆盖安装目录与打包目录；安装包未重编。
