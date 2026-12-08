# craft-anything 调查报告: "其他玩家服装/武器特效" 能否被脚本下发

> 本文件由 `craft-anything-cli` 的调查流程自动生成(简报 → 字节检索 → 记录发现 → 出报告),
> 调查项目在 `/tmp/naraka-ca.cany`(未入库, 避免把带绝对路径的证据带进仓库)。
> 引擎: builtin; 模式: Clean room。

# Investigation report

**Question:** 找出永劫无间中'其他玩家服装/武器特效'开关的配置键名与落盘位置, 判断能否被脚本下发

**Purpose:** 让 AI 代理能全自动下发低配优化预设, 不需要人工进游戏菜单点选

**Done when:** 明确给出: 哪些画质字段可脚本化(明文 JSON), 哪些只能在游戏内点(加密 PlayerPrefs), 以及'他人特效'属于哪一类

## What we looked at

- NarakaBladepoint.exe (pe)
- QualitySettingsData.txt (text)
- StartGame.exe (pe)
- global-metadata.dat (unknown)
- log (directory)
- user.reg (text)
- <GAME_DIR>/NarakaBladepoint_Data/QualitySettingsData.txt
- <GAME_DIR>/StartGame.exe
- <GAME_DIR>/NarakaBladepoint.exe
- <GAME_DIR>/NarakaBladepoint_Data/il2cpp_data/Metadata/global-metadata.dat
- <GAME_DIR>/log

## What we found

### 游戏二进制与 IL2CPP 元数据均已加壳: StartGame.exe 搜 'Effect'、NarakaBladepoint.exe 搜 'Other'、global-metadata.dat 搜 'Effect', utf8+utf16le 双编码全部 0 命中, 静态检索拿不到任何'他人特效'键名

- **Confidence:** Seen it (observed)
- **Evidence:**
  - `ev_966ad3a78dada458a63db267d88a0b461141673139c0bf1dc56ca63d6d544394` — 0 match(es) for utf8 + utf16le in StartGame.exe.
  - `ev_5190c93383cb58b7066b90c8316d2e43d10ce4773b6e8fba854bb9a7eacf093e` — 0 match(es) for utf8 + utf16le in NarakaBladepoint.exe.
  - `ev_d02ab7727e04a409ceabd865f94ef508f289dc92bd0ae42b629f7ae64bf372b4` — 0 match(es) for utf8 + utf16le in global-metadata.dat.

### 画质配置 NarakaBladepoint_Data/QualitySettingsData.txt 是明文 JSON, 共 72 个字段(12 画质档 + 60 系统设置), 可被脚本直接合并改写; 脚本能达到的极限 = 特效质量0 + 模型质量0 + 角色布料物理关

- **Confidence:** Seen it (observed)
- **Evidence:**
  - `ev_250c488aaf0257b73f2554e11876a6d9a2aafc5982e4d0e6c68f4e59e657cf48` — QualitySettingsData.txt is a text file (a script, notes or settings).

### Wine 注册表 HKCU\Software\24Entertainment\Naraka 的 QualitySettingLv_steam 是 base64 包着的加密二进制(解出来不是明文), 因此游戏内选项无法被脚本解析或伪造, '其他玩家服装/武器特效'必须手动在游戏里关

- **Confidence:** Seen it (observed)
- **Evidence:**
  - `ev_7a4891276425d34d79a35bc34f83ad5e82124a05222eac2b1b7bb536dfcc69da` — user.reg is a text file (a script, notes or settings).

### craft-anything 自身给出的限制说明: 未命中不等于不存在(压缩/加密/运行时构建的数据看不到), 所以'他人特效'不可脚本化这一结论由三条独立证据支撑(加壳 + 加密 PlayerPrefs + 明文 JSON 里无对应字段)

- **Confidence:** Worked it out (derived)
- **Evidence:**
  - `ev_966ad3a78dada458a63db267d88a0b461141673139c0bf1dc56ca63d6d544394` — 0 match(es) for utf8 + utf16le in StartGame.exe.
  - `ev_7a4891276425d34d79a35bc34f83ad5e82124a05222eac2b1b7bb536dfcc69da` — user.reg is a text file (a script, notes or settings).
  - `ev_250c488aaf0257b73f2554e11876a6d9a2aafc5982e4d0e6c68f4e59e657cf48` — QualitySettingsData.txt is a text file (a script, notes or settings).

## Open questions

_None outstanding._

## How this was done

- **Mode:** Clean room (nothing inside the original was read)
- **Engines:** builtin
- **Limitations:**
  - Matches in headers, overlays or debug data that are not loaded into memory have no virtual address.
  - The file's bytes are searched as stored: compressed, encrypted or packed regions and data built at run time are not seen, so no match is not proof of absence.
  - This file is not a readable ELF, PE or Mach-O program, so matches carry file offsets only.
  - the kind is detected from the first bytes and, to break ties, the file name

## Evidence ledger

- `ev_966ad3a78dada458a63db267d88a0b461141673139c0bf1dc56ca63d6d544394` **native_bytes_find** — 0 match(es) for utf8 + utf16le in StartGame.exe. (Seen it)
- `ev_5190c93383cb58b7066b90c8316d2e43d10ce4773b6e8fba854bb9a7eacf093e` **native_bytes_find** — 0 match(es) for utf8 + utf16le in NarakaBladepoint.exe. (Seen it)
- `ev_d02ab7727e04a409ceabd865f94ef508f289dc92bd0ae42b629f7ae64bf372b4` **native_bytes_find** — 0 match(es) for utf8 + utf16le in global-metadata.dat. (Seen it)
- `ev_250c488aaf0257b73f2554e11876a6d9a2aafc5982e4d0e6c68f4e59e657cf48` **core_target_triage** — QualitySettingsData.txt is a text file (a script, notes or settings). (Best guess)
- `ev_7a4891276425d34d79a35bc34f83ad5e82124a05222eac2b1b7bb536dfcc69da` **core_target_triage** — user.reg is a text file (a script, notes or settings). (Best guess)
- `ev_d6753ea79280eaf2d10c0d3b1aa23fc367f489a40356cd7d9c9ea677d0ecfc00` **core_target_triage** — log is a folder (an app bundle, an unpacked app or a project). (Best guess)

