#!/usr/bin/env python3
"""Generate a Manual Duplex wrapper PPD from an existing macOS CUPS PPD."""

import argparse
import os
import re
import sys
from pathlib import Path


TRANSLATIONS = {
    "zh_CN": {
        "Duplex": "双面打印",
        "Duplex.None": "关闭",
        "Duplex.DuplexNoTumble": "长边装订 (标准)",
        "Duplex.DuplexTumble": "短边装订 (翻页/横向)",
        "MDFlipMode": "进纸与出纸方式",
        "MDFlipMode.RearFaceUp": "后部进纸・正面朝上出纸 (爱普生/佳能喷墨)",
        "MDFlipMode.FrontFaceDown": "底部纸盒・正面朝下出纸 (激光打印机)",
    },
    "zh_TW": {
        "Duplex": "雙面列印",
        "Duplex.None": "關閉",
        "Duplex.DuplexNoTumble": "長邊裝訂",
        "Duplex.DuplexTumble": "短邊裝訂",
        "MDFlipMode": "進紙與出紙方式",
        "MDFlipMode.RearFaceUp": "後部進紙・正面朝上出紙 (噴墨)",
        "MDFlipMode.FrontFaceDown": "底部紙匣・正面朝下出紙 (雷射)",
    },
    "ja": {
        "Duplex": "両面印刷",
        "Duplex.None": "切",
        "Duplex.DuplexNoTumble": "長辺とじ",
        "Duplex.DuplexTumble": "短辺とじ",
        "MDFlipMode": "給紙・排紙方法",
        "MDFlipMode.RearFaceUp": "背面給紙・印刷面を上 (インクジェット)",
        "MDFlipMode.FrontFaceDown": "カセット給紙・印刷面を下 (レーザー)",
    },
    "default": {
        "Duplex": "Two-Sided",
        "Duplex.None": "Off",
        "Duplex.DuplexNoTumble": "Long-Edge Binding",
        "Duplex.DuplexTumble": "Short-Edge Binding",
        "MDFlipMode": "Paper Feed Path",
        "MDFlipMode.RearFaceUp": "Rear Feed, Face-Up Output (Inkjet)",
        "MDFlipMode.FrontFaceDown": "Cassette Feed, Face-Down Output (Laser)",
    },
}


def build_duplex_block(languages: list[str], default_flip_mode: str) -> str:
    d = TRANSLATIONS["default"]
    lines = [
        "*% === Manual Duplex Extension ===",
        "*OpenUI *Duplex/Two-Sided: PickOne",
        "*OrderDependency: 10 AnySetup *Duplex",
        "*DefaultDuplex: DuplexNoTumble",
        '*Duplex None/Off: "<</Duplex false>>setpagedevice"',
        '*Duplex DuplexNoTumble/Long-Edge Binding: "<</Duplex true/Tumble false>>setpagedevice"',
        '*Duplex DuplexTumble/Short-Edge Binding: "<</Duplex true/Tumble true>>setpagedevice"',
    ]
    for lang in languages:
        t = TRANSLATIONS.get(lang, d)
        lines.extend([
            f'*{lang}.Translation Duplex/{t["Duplex"]}: ""',
            f'*{lang}.Duplex None/{t["Duplex.None"]}: ""',
            f'*{lang}.Duplex DuplexNoTumble/{t["Duplex.DuplexNoTumble"]}: ""',
            f'*{lang}.Duplex DuplexTumble/{t["Duplex.DuplexTumble"]}: ""',
        ])
    lines.append("*CloseUI: *Duplex")
    lines.append("")
    lines.extend([
        "*OpenUI *MDFlipMode/Paper Feed Path: PickOne",
        "*OrderDependency: 15 AnySetup *MDFlipMode",
        f"*DefaultMDFlipMode: {default_flip_mode}",
        '*MDFlipMode RearFaceUp/Rear Feed, Face-Up Output: ""',
        '*MDFlipMode FrontFaceDown/Cassette Feed, Face-Down Output: ""',
    ])
    for lang in languages:
        t = TRANSLATIONS.get(lang, d)
        lines.extend([
            f'*{lang}.Translation MDFlipMode/{t["MDFlipMode"]}: ""',
            f'*{lang}.MDFlipMode RearFaceUp/{t["MDFlipMode.RearFaceUp"]}: ""',
            f'*{lang}.MDFlipMode FrontFaceDown/{t["MDFlipMode.FrontFaceDown"]}: ""',
        ])
    lines.append("*CloseUI: *MDFlipMode")
    return "\n".join(lines)


def sanitize_model_name(val: str) -> str:
    # PPD spec forbids parentheses in *ModelName
    cleaned = re.sub(r"[()]", "", val)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return cleaned


def make_short_nickname(val: str, suffix: str = " Manual Duplex") -> str:
    # PPD spec requires ShortNickName <= 31 bytes
    base = re.sub(r"\s*Series\b", "", val, flags=re.IGNORECASE).strip()
    candidate = f"{base} Duplex"
    if len(candidate.encode("utf-8")) <= 31:
        return candidate
    return candidate[:31]


def transform_ppd(
    source_ppd: str,
    model_suffix: str = " Manual Duplex",
    default_flip_mode: str = "auto",
) -> str:
    text = source_ppd.replace("\r\n", "\n").replace("\r", "\n")

    orig_output_order = "Reverse"
    m_out = re.search(r"^\*DefaultOutputOrder:\s*(\S+)", text, flags=re.MULTILINE)
    if m_out:
        orig_output_order = m_out.group(1)

    if default_flip_mode == "auto":
        default_flip_mode = "RearFaceUp" if orig_output_order.lower() == "reverse" else "FrontFaceDown"

    languages: list[str] = []
    m_langs = re.search(r'^\*cupsLanguages:\s*"([^"]*)"', text, flags=re.MULTILINE)
    if m_langs:
        languages = [x for x in m_langs.group(1).split() if x]
    for required in ("zh_CN", "zh_TW"):
        if required not in languages:
            languages.append(required)

    lines = text.splitlines()
    out_lines: list[str] = []

    skip_prefixes = (
        "*cupsFilter:",
        "*cupsFilter2:",
        "*cupsPreFilter:",
        "*APDialogExtension:",
        "*APAutoSetupTool:",
        "*cupsManualCopies:",
        "*DefaultOutputOrder:",
    )

    inserted_header = False
    for line in lines:
        if line.startswith(skip_prefixes):
            continue

        if line.startswith("*PCFileName:"):
            out_lines.append('*PCFileName: "MDUPLEX.PPD"')
            continue

        if line.startswith("*ModelName:"):
            m = re.match(r'^(\*ModelName:\s*)"(.*)"$', line)
            if m:
                val = sanitize_model_name(f"{m.group(2)}{model_suffix}")
                line = f'{m.group(1)}"{val}"'
        elif line.startswith("*NickName:"):
            m = re.match(r'^(\*NickName:\s*)"(.*)"$', line)
            if m:
                val = f"{m.group(2)} (Manual Duplex)"
                line = f'{m.group(1)}"{val}"'
        elif line.startswith("*ShortNickName:"):
            m = re.match(r'^(\*ShortNickName:\s*)"(.*)"$', line)
            if m:
                val = make_short_nickname(m.group(2))
                line = f'{m.group(1)}"{val}"'

        out_lines.append(line)

        if not inserted_header and line.startswith("*FormatVersion:"):
            out_lines.extend([
                "*cupsManualCopies: False",
                "*DefaultOutputOrder: Normal",
                '*cupsFilter: "application/vnd.cups-pdf 0 -"',
                f"*ManualDuplexOrigOutputOrder: {orig_output_order}",
            ])
            inserted_header = True

    if not inserted_header:
        out_lines.insert(0, '*cupsFilter: "application/vnd.cups-pdf 0 -"')
        out_lines.insert(0, "*DefaultOutputOrder: Normal")
        out_lines.insert(0, "*cupsManualCopies: False")

    joined = "\n".join(out_lines)
    joined = re.sub(
        r"\*OpenUI \*Duplex\b.*?\*CloseUI: \*Duplex\n?",
        "",
        joined,
        flags=re.DOTALL,
    )
    joined = re.sub(
        r"\*OpenUI \*MDFlipMode\b.*?\*CloseUI: \*MDFlipMode\n?",
        "",
        joined,
        flags=re.DOTALL,
    )

    duplex_section = build_duplex_block(languages, default_flip_mode)
    m_font = re.search(r"^\*DefaultFont:", joined, flags=re.MULTILINE)
    if m_font:
        idx = m_font.start()
        joined = joined[:idx] + duplex_section + "\n\n" + joined[idx:]
    else:
        joined = joined.rstrip() + "\n\n" + duplex_section + "\n"

    return joined


def main() -> int:
    parser = argparse.ArgumentParser(description="Create a Manual Duplex PPD from an existing CUPS PPD")
    parser.add_argument("--source", required=True, help="Path to source PPD file")
    parser.add_argument("--output", required=True, help="Path to output PPD file")
    parser.add_argument("--suffix", default=" Manual Duplex", help="Suffix for printer model name")
    parser.add_argument(
        "--flip-mode",
        choices=("auto", "RearFaceUp", "FrontFaceDown"),
        default="auto",
        help="Default paper path flip mode",
    )
    args = parser.parse_args()

    src_path = Path(args.source)
    if not src_path.is_file():
        print(f"Error: source PPD not found: {src_path}", file=sys.stderr)
        return 1

    raw = src_path.read_text(encoding="utf-8", errors="replace")
    result = transform_ppd(raw, model_suffix=args.suffix, default_flip_mode=args.flip_mode)

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(result, encoding="utf-8")
    os.chmod(out_path, 0o644)
    print(f"Generated PPD: {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
