"""Prepare local PoE 2 display dictionaries from a pinned PobTools-zh checkout."""

import argparse
import hashlib
import json
import re
import shutil
import subprocess
from pathlib import Path


SRC = Path(__file__).resolve().parents[1] / "src"
REPOSITORY = "https://github.com/Hsiung-Shao/PobTools-zh"
REVISION = "20609d0abb681d22ebc0e99e6e00715f52014d3f"
DATA = Path("pob-zh-engine/dist/Data/poe2")
CATEGORIES = ("gems", "items", "monsters", "passives", "stats", "tags", "ui", "uniques")
SUPPLEMENTS = {"ui": "pob_manual", "items": "ggpk_display"}
# SHA-256 of the concatenated binary SHA-256 hashes in sorted path order.
# Include the notices and both metadata files. This checks the actual input
# bytes, even in an edited checkout or an extracted archive without .git.
INPUT_SHA256 = "9305f867fccddaaedf779456d580721da54441dc8595d7cca2692123b4981178"
GEM_NAMES = {
    "Amplification": "增幅", "Atmospheric Mana": "大气魔力", "Breaking Pin": "破坏定身",
    "Cleaving Stance": "劈砍姿态", "Conceal": "隐匿", "Inner Rage": "怒火中烧",
    "Pinned": "定身", "Shield Throw": "盾牌投掷", "Stunforged": "晕眩锤锻",
}
REGIONAL_TERMS = {
    "女术者": "术士", "女猎人": "猎手", "僧侣": "武僧", "时空幻术师": "塑时术师",
    "女巫猎人": "猎巫人", "古灵军团": "古灵使徒", "智勇军师": "战术家", "祈灵者": "祈求者",
    "瓦拉什塔门徒": "瓦拉煞的门徒", "狱火师": "驱炎使", "万兵之主": "武器大师",
    "断罪骁骑": "骑士", "仪式行者": "仪祭师", "武器套装": "武器组", "武器组合": "武器组",
    "武器集": "武器组", "避免晕眩": "避免被晕眩", "机率": "几率", "召唤物": "召唤生物",
    "护身符": "项链", "偏斜": "偏转", "滑鼠": "鼠标", "点选": "点击", "登入": "登录",
    "汇入": "导入", "汇出": "导出", "剪贴簿": "剪贴板", "暂存区": "剪贴板",
    "伺服器": "服务器", "网路": "网络", "连线": "连接", "档案": "文件", "储存": "保存",
    "资料夹": "文件夹", "预设": "默认", "萤幕": "屏幕", "字型": "字体", "列印": "打印",
    "连结": "链接", "选单": "菜单", "搜寻": "搜索", "伤害门槛": "伤害阈值",
    "晕眩门槛": "晕眩阈值", "异常状态门槛": "异常状态阈值", "词坠": "词缀",
    "妳": "你", "雇佣兵": "佣兵", "记忆体": "内存", "资讯": "信息",
}
NUMBER = re.compile(r"\{\d+\}|\d+(?:\.\d+)?")
COLOUR = re.compile(r"\^x[A-Fa-f0-9]{6}|\^\d")
FORMAT = re.compile(r"%(?:[+ -]?\d*(?:\.\d+)?)?[dsfgxX]")
HAN = re.compile(r"[\u3400-\u9fff]")
SKIP = ("DNT", "UNUSED", "WIP", "<rgb", "<font:", "<italic>", "<<Exped", "##", "@{", "<i>")


def read_inputs(checkout):
    paths = [Path("LICENSE"), Path("NOTICE.md")]
    for locale in ("zh-rCN", "zh-rTW"):
        paths.extend(DATA / locale / f"{name}.json" for name in (*CATEGORIES, "meta"))
    paths.extend(DATA / "zh-rTW" / f"{name}.json" for name in SUPPLEMENTS.values())
    inputs = {}
    digest = hashlib.sha256()
    for name in sorted(paths):
        path = checkout / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular file: {path}")
        inputs[name] = path.read_bytes()
        digest.update(hashlib.sha256(inputs[name]).digest())
    if digest.hexdigest() != INPUT_SHA256:
        raise ValueError(f"Unexpected PobTools-zh data. Use commit {REVISION} with original line endings.")
    return inputs


def to_simplified(entries, uconv):
    # Convert values in one batch. English keys can contain punctuation that
    # a transliterator might otherwise change.
    converted = subprocess.run(
        [uconv, "-f", "UTF-8", "-t", "UTF-8", "-x", "Traditional-Simplified"],
        input=json.dumps(list(entries.values()), ensure_ascii=False),
        stdout=subprocess.PIPE, encoding="utf-8", check=True,
    )
    values = json.loads(converted.stdout)
    if len(values) != len(entries):
        raise ValueError("ICU conversion changed the number of translations.")
    return dict(zip(entries, values))


def clean(text):
    text = text.replace("\\n", "\n").replace("\r\n", "\n").replace("\\r", "").replace("<underline>", "")
    text = re.sub(r"\[[^\[\]|]+\|([^\[\]]+)\]", r"\1", text)
    text = re.sub(r"\[([A-Za-z]\w*)\]", r"\1", text)
    return re.sub(r"\{(\d+):(\+?)[df]\}", r"\2{\1}", text).strip()


def pairs(en, zh, regional=False):
    if not isinstance(en, str) or not isinstance(zh, str):
        return
    if any(token in en or token in zh for token in SKIP):
        return
    en, zh = clean(en), clean(zh)
    if regional:
        for old, new in REGIONAL_TERMS.items():
            zh = zh.replace(old, new)
    if len(en) < 2 or not HAN.search(zh) or not re.search("[a-zA-Z]", en) or HAN.search(en):
        return
    if "\0" in en + zh or re.search(r"\{[^\d}]|\{\d+:", en + zh):
        return
    # Numbered arguments may change order, but quantities and printf
    # substitutions must be preserved. Some UI labels use # for "number of".
    if sorted(NUMBER.findall(COLOUR.sub("", en))) != sorted(NUMBER.findall(COLOUR.sub("", zh))):
        return
    if FORMAT.findall(en) != FORMAT.findall(zh):
        return
    if "#" in en and " of " not in en and en.count("#") != zh.count("#"):
        return
    if COLOUR.findall(en) != COLOUR.findall(zh):
        zh = COLOUR.sub("", zh)
    if not COLOUR.search(en) and "^" in zh:
        return
    if en.count("%") != zh.count("%") and ("{0}" in en or "#" in en or re.search(r"\d%", en)):
        return
    if "\n" in en and en.count("\n") == zh.count("\n"):
        for source, target in zip(en.splitlines(), zh.splitlines()):
            if len(source) > 15 and len(target) > 1 and not NUMBER.search(source + target):
                yield from pairs(source, target)
    yield en, zh


def dictionaries(inputs, uconv):
    result = {}
    for category in CATEGORIES:
        dest = result[category] = {}
        entries = json.loads(inputs[DATA / "zh-rCN" / f"{category}.json"])["entries"]
        for key, value in entries.items():
            for en, zh in pairs(key, value):
                dest.setdefault(en, zh)

    # Names are queried by category. UI and stat fallbacks should not
    # override a Simplified Chinese entry already present in another table.
    existing = {key for table in result.values() for key in table}
    for category, dest in result.items():
        sources = [category]
        if category in SUPPLEMENTS:
            sources.append(SUPPLEMENTS[category])
        for name in sources:
            entries = json.loads(inputs[DATA / "zh-rTW" / f"{name}.json"])["entries"]
            for key, value in to_simplified(entries, uconv).items():
                for en, zh in pairs(key, value, regional=True):
                    if en not in existing or category in ("passives", "gems", "items", "uniques"):
                        dest.setdefault(en, zh)
    return result


def match_names(tables):
    # Only read the literal name fields, without running the game or any
    # code from the dictionary checkout.
    def names(pattern, paths):
        return {key.strip() for p in paths for key in re.findall(pattern, p.read_text(encoding="utf-8"))}

    name_pattern = r'\bname = "([^"]+)"'
    names_by_category = {
        "passives": names(r'\bname="([^"]+)"', [SRC / "TreeData/1_0/tree.lua"]),
        "gems": names(name_pattern, [SRC / "Data/Gems.lua"]),
        "items": names(name_pattern, (SRC / "Data/Bases").glob("*.lua")),
        "uniques": names(r"\[\[\n([^\n]+)\n", (SRC / "Data/Uniques").glob("*.lua")),
    }
    extra = (SRC / "Locales/ExtraZh.lua").read_text(encoding="utf-8")
    pairs_found = re.findall(r'^\s*\["([^"]+)"\]\s*=\s*"([^"]+)"', extra, re.MULTILINE)
    overrides = dict(pairs_found)
    if not overrides or len(overrides) != len(pairs_found):
        raise ValueError("Expected unique display labels in Locales/ExtraZh.lua")
    fallback = {}
    for name in ("stats", "tags", "monsters", "uniques", "items", "passives", "gems", "ui"):
        fallback.update(tables[name])
    fallback.update(GEM_NAMES)
    fallback.update(overrides)
    for category, keys in names_by_category.items():
        if not keys:
            raise ValueError(f"Found no PoE 2 source names for {category}.")
        table = tables[category]
        for key in keys:
            if key in overrides or key not in table:
                if key not in fallback:
                    raise ValueError(f"Missing {category} translation for {key!r}. Check the source version.")
                table[key] = fallback[key].rstrip(":：")
            if category == "gems":
                table[key] = re.sub(r"\s*[（(]辅[)）]$", "", table[key])


def provenance():
    checked = set(GEM_NAMES) | {
        "Master at Arms", "Knight", "Assassin", "Shadow", "Infiltrator", "Sorceress",
        "Monk", "Huntress", "Gemling Legionnaire", "Embrace the Night", "Decay", "Runic Ward",
    }
    return f"""Local PoE 2 fan-tool display dictionaries. Path of Exile game data copyright Grinding Gear Games.
PobTools-zh by HsiungShao, revision {REVISION}.
{REPOSITORY}/tree/{REVISION}/{DATA.as_posix()}/zh-rCN
{REPOSITORY}/tree/{REVISION}/{DATA.as_posix()}/zh-rTW
{REPOSITORY}/blob/{REVISION}/NOTICE.md
See NOTICE.md section 2 for dictionary attribution and LICENSE-PobTools.txt for project code licensing.
The game data is not licensed under the project's MIT licence.

Simplified Chinese entries take precedence. Missing entries were supplemented with
Traditional Chinese terms converted using ICU Traditional-Simplified and adjusted
for regional terminology. Link markup, aliases, line breaks, and numbered value
placeholders were normalized for the PoB display layer. The ui dictionary includes
pob_manual. The items dictionary includes ggpk_display. Some older or untranslated
text may remain in English.

Display-name aliases checked against PoB2 TreeData/1_0, Data/Gems.lua, Data/Bases and Data/Uniques.
Selected 1.0 vocabulary and new gem names checked on PoE2DB (GGG game data):
""" + "".join(f"https://poe2db.tw/cn/{name.replace(' ', '_')}\n" for name in sorted(checked))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pobtools", type=Path, required=True, help=f"PobTools-zh checkout at {REVISION}")
    parser.add_argument("--output", type=Path, required=True, help="New local dictionary directory")
    parser.add_argument("--uconv", default="uconv", help="Path to ICU uconv (default: search PATH)")
    args = parser.parse_args()
    if args.output.exists() or args.output.is_symlink():
        parser.error(f"Output already exists: {args.output}")
    uconv = shutil.which(args.uconv)
    if not uconv:
        parser.error("Cannot find ICU uconv. Use --uconv to specify the executable.")
    try:
        inputs = read_inputs(args.pobtools)
        tables = dictionaries(inputs, uconv)
        match_names(tables)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))

    args.output.mkdir(parents=True)
    (args.output / "LICENSE-PobTools.txt").write_bytes(inputs[Path("LICENSE")])
    (args.output / "NOTICE.md").write_bytes(inputs[Path("NOTICE.md")])
    (args.output / "meta.json").write_bytes(inputs[DATA / "zh-rCN/meta.json"])
    (args.output / "SOURCE.txt").write_bytes(provenance().encode("utf-8"))
    for name, entries in tables.items():
        doc = {
            "source": f"PobTools-zh {REVISION} PoE2 zh-rCN + zh-rTW, see SOURCE.txt and NOTICE.md",
            "entries": dict(sorted(entries.items())),
        }
        text = json.dumps(doc, ensure_ascii=False, separators=(",", ":")) + "\n"
        (args.output / f"{name}.json").write_bytes(text.encode("utf-8"))
        print(f"{name}: {len(entries)}")


if __name__ == "__main__":
    main()
