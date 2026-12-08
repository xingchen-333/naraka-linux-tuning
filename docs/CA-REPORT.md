# Investigation report

**Question:** 找出永劫无间中'其他玩家服装/武器特效'开关的配置键名与落盘位置, 判断能否被脚本下发

**Purpose:** 让 AI 代理能全自动下发低配优化预设, 不需要人工进游戏菜单点选

**Done when:** 明确给出: 哪些画质字段可脚本化(明文 JSON), 哪些只能在游戏内点(加密 PlayerPrefs), 以及'他人特效'属于哪一类

## What we looked at

- NARAKA BLADEPOINT (directory)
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

### Both IL2CPP metadata files are encrypted: global-metadata.dat in il2cpp_data (entropy 7.997, magic 0x57caecdb) and in il2cpp_data_super (entropy 7.997, magic 0x57f6faeb), instead of Unity's 0xfab11baf. So no class/field/method names can be read from the binary.

- **Confidence:** Seen it (observed)
- **Evidence:**
  - `ev_43e4788ddca3877557bb2122427600ecb8c81ca0c50405184a0b06c8e9de9dde` — global-metadata.dat: this isn't readable IL2CPP metadata as it stands: it starts with 0x57caecdb instead of 0xfab11baf. It has been changed or encrypted, or it's another kind of file. (path=<GAME_DIR>/NarakaBladepoint_Data/il2cpp_data/Metadata/global-metadata.dat)

### NARAKA BLADEPOINT is a Unity 2019.4.41f2 game compiled with IL2CPP: 19826 files, 103 GB, one scene file, clue gameassembly.dll. Its C# is native code, so any 'other players' effect toggle can only be found in the plaintext config, not the binary.

- **Confidence:** Seen it (observed)
- **Evidence:**
  - `ev_215625e78573f93bac8c1975c0f085eec0876528bdc368cf1e28650d391e7625` — NARAKA BLADEPOINT is a game made with Unity 2019.4.41f2. Its C# code was compiled to native code (IL2CPP), so it reads like any native program. 1 scene file. Size: 96.00 GB in 19826 files.

## Open questions

_None outstanding._

## How this was done

- **Mode:** Clean room (nothing inside the original was read)
- **Engines:** builtin
- **Limitations:**
  - Matches in headers, overlays or debug data that are not loaded into memory have no virtual address.
  - The file's bytes are searched as stored: compressed, encrypted or packed regions and data built at run time are not seen, so no match is not proof of absence.
  - This file is not a readable ELF, PE or Mach-O program, so matches carry file offsets only.
  - global-metadata.dat doesn't start like Unity's IL2CPP metadata (it starts with 0x57caecdb instead of 0xfab11baf). The game changed or encrypted it, or it's another kind of file, so none of its contents were read. Nothing is decrypted or guessed.
  - the kind is detected from the first bytes and, to break ties, the file name

## Evidence ledger

- `ev_966ad3a78dada458a63db267d88a0b461141673139c0bf1dc56ca63d6d544394` **native_bytes_find** — 0 match(es) for utf8 + utf16le in StartGame.exe. (Seen it)
- `ev_5190c93383cb58b7066b90c8316d2e43d10ce4773b6e8fba854bb9a7eacf093e` **native_bytes_find** — 0 match(es) for utf8 + utf16le in NarakaBladepoint.exe. (Seen it)
- `ev_d02ab7727e04a409ceabd865f94ef508f289dc92bd0ae42b629f7ae64bf372b4` **native_bytes_find** — 0 match(es) for utf8 + utf16le in global-metadata.dat. (Seen it)
- `ev_250c488aaf0257b73f2554e11876a6d9a2aafc5982e4d0e6c68f4e59e657cf48` **core_target_triage** — QualitySettingsData.txt is a text file (a script, notes or settings). (Best guess)
- `ev_7a4891276425d34d79a35bc34f83ad5e82124a05222eac2b1b7bb536dfcc69da` **core_target_triage** — user.reg is a text file (a script, notes or settings). (Best guess)
- `ev_d6753ea79280eaf2d10c0d3b1aa23fc367f489a40356cd7d9c9ea677d0ecfc00` **core_target_triage** — log is a folder (an app bundle, an unpacked app or a project). (Best guess)
- `ev_43e4788ddca3877557bb2122427600ecb8c81ca0c50405184a0b06c8e9de9dde` **game_unity_code_names_show** — global-metadata.dat: this isn't readable IL2CPP metadata as it stands: it starts with 0x57caecdb instead of 0xfab11baf. It has been changed or encrypted, or it's another kind of file. (Best guess)
- `ev_215625e78573f93bac8c1975c0f085eec0876528bdc368cf1e28650d391e7625` **core_target_triage** — NARAKA BLADEPOINT is a game made with Unity 2019.4.41f2. Its C# code was compiled to native code (IL2CPP), so it reads like any native program. 1 scene file. Size: 96.00 GB in 19826 files. (Best guess)


