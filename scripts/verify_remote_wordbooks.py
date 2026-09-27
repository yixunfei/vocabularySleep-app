#!/usr/bin/env python3
"""Read-only download verification; does not certify linguistic correctness."""

import argparse
from collections import Counter
import datetime as dt
import hashlib
import json
from pathlib import Path

from download_remote_wordbooks import safe_relative_path


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON object key: {key}")
        result[key] = value
    return result


def reject_nonfinite(value):
    raise ValueError(f"Non-standard JSON number: {value}")


def inspect_document(data):
    if isinstance(data, list):
        entries, entry_path, book, schema = data, "$", {}, "legacy-array"
    elif isinstance(data, dict) and isinstance(data.get("entries"), list):
        entries, entry_path = data["entries"], "$.entries"
        book, schema = data.get("book", {}), data.get("schema_version", "unspecified")
    else:
        raise ValueError("Unrecognized entry container; manual schema review required")
    if not isinstance(book, dict) or any(not isinstance(e, dict) for e in entries):
        raise ValueError("Book or entry has an unexpected type")
    lemma_languages, gloss_languages, fields = Counter(), Counter(), Counter()
    for entry in entries:
        fields.update(entry.keys())
        lemma = entry.get("lemma", {})
        if isinstance(lemma, dict) and lemma.get("language"):
            lemma_languages[str(lemma["language"])] += 1
        for gloss in entry.get("glosses", []) or []:
            if isinstance(gloss, dict) and gloss.get("lang"):
                gloss_languages[str(gloss["lang"])] += 1
    return {
        "schema": schema, "entry_path": entry_path, "entry_count": len(entries),
        "book": {k: book.get(k) for k in ("id", "name", "source_language",
                  "target_language", "direction", "entry_count")},
        "entry_fields": dict(fields), "lemma_languages": dict(lemma_languages),
        "gloss_languages": dict(gloss_languages),
        "content_review_status": "not_started",
    }


def inspect_file(root, item, prefix):
    relative = safe_relative_path(item["key"], prefix)
    path = (root / Path(*relative.parts)).resolve()
    if root not in path.parents:
        raise ValueError("Path escapes download root")
    raw = path.read_bytes()
    if len(raw) != item["size"]:
        raise ValueError(f"Size mismatch: {len(raw)} != {item['size']}")
    data = json.loads(raw.decode("utf-8-sig"), object_pairs_hook=unique_object,
                      parse_constant=reject_nonfinite)
    return {
        "key": item["key"], "relative_path": relative.as_posix(),
        "local_path": str(path), "bytes": len(raw),
        "sha256": hashlib.sha256(raw).hexdigest(),
        "remote_etag": item.get("etag"),
        "remote_last_modified": item.get("last_modified"),
        "download_verification": "size_and_strict_json_pass",
        **inspect_document(data),
    }


def verify(root, manifest, prefix):
    items = json.loads(manifest.read_text(encoding="utf-8-sig"))
    files, failures, directories = [], [], []
    for item in items:
        if item["key"].endswith("/") and item["size"] == 0:
            directories.append(item["key"])
            continue
        try:
            files.append(inspect_file(root, item, prefix))
        except (OSError, ValueError, TypeError) as error:
            failures.append({"key": item["key"], "error": str(error)})
    return {
        "verified_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "root": str(root), "manifest": str(manifest),
        "scope": "download sizes, local SHA-256, JSON syntax and entry containers only",
        "checksum_limit": "Local SHA-256 is a baseline, not a remote checksum comparison; ETag is opaque.",
        "remote_objects": len(items), "directory_markers": directories,
        "verified_files": len(files), "verified_bytes": sum(f["bytes"] for f in files),
        "entries": sum(f["entry_count"] for f in files),
        "failures": failures, "files": files,
    }


def inventory_markdown(report):
    lines = [
        "# 词库下载清单与会话分配", "",
        f"本地目录：`{report['root']}`；校验时间：{report['verified_at']}。", "",
        "仅完成下载校验和结构计数；所有词库的逐条内容清理均为「未开始」。",
        "语言列来自文件自身标签，不表示标签或语义已经核实。文件名不作为语言方向证据。",
        "一次会话只领取一个文件和一个不重叠索引区间；索引从 0 开始，区间右端不包含。",
        "原始文件位于下载根目录，交接材料位于 `_handoff/`，输出位于 `_work/<task_id>/`。",
        "不要同时编辑一个词库的完整 cleaned 文件；先生成各批次补丁和复核记录。", "",
        "| 编号 | 原始文件（相对根目录） | 条目数 | schema | 词面语言标签 | 释义语言标签 |",
        "|---|---|---:|---|---|---|",
    ]
    for index, item in enumerate(report["files"], 1):
        lemma = ", ".join(item["lemma_languages"]) or "待人工确认"
        gloss = ", ".join(item["gloss_languages"]) or "待人工确认"
        lines.append(f"| {index:02} | `{item['relative_path']}` | {item['entry_count']} | "
                     f"{item['schema']} | {lemma} | {gloss} |")
    lines.extend(["", "每个文件的 SHA-256、远程 key、字节数和字段分布见同目录 `download_integrity.json`。",
                  "远程目录标记不是词库文件；ETag 不是可用于此批文件校验的 MD5。",
                  "离线下载包不含仓库中已清理版本的自动替换；同名词库也必须按源哈希区分。", ""])
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("L:/wordbook2.0"))
    parser.add_argument("--prefix", default="wordbooks/")
    args = parser.parse_args()
    root = args.root.resolve()
    manifest = root / "_remote_wordbooks_manifest.json"
    report = verify(root, manifest, args.prefix)
    output = root / "_handoff"
    output.mkdir(exist_ok=True)
    (output / "download_integrity.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8", newline="\n")
    (output / "WORDBOOK_INVENTORY.md").write_text(
        inventory_markdown(report), encoding="utf-8", newline="\n")
    print(json.dumps({k: v for k, v in report.items() if k != "files"}, ensure_ascii=False))
    return 1 if report["failures"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
